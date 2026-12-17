//! `obios saves`: the PC end of Saved games over the link (bios/savelink.s; docs/guide.md,
//! "Saves over the link"), and an end-to-end test of it in the emulator.
//!
//!   obios saves get FILE --port DEV    wait for a console to send (Saved games, C), write its
//!                                      records to FILE
//!   obios saves put FILE --port DEV    send FILE's records to a console waiting for them
//!                                      (Saved games, D)
//!   obios saves test                   the open BIOS (out/bios) in the emulator, against this
//!                                      end and against a second console; exit 1 on a failure
//!
//! A backup file is the records as they sit in battery RAM, 64 bytes each, the console's
//! newest first: a `get` of all of them, then a `put`, gives the same records in the same
//! order. DEV is a serial port (`COM3`, `/dev/ttyUSB0`); this end sets it to 5,208 baud, 8 bits,
//! no parity, one stop bit, raw.

use std::io::{Read, Write};
use std::path::Path;
use std::time::{Duration, Instant};

use gc_core::{Bios, System, button};

pub const RECORD: usize = 64;
pub const RECORDS: usize = 10;
const RECORDS_AT: u16 = 0xFC60;
const ACK: u8 = 0x06;
const NAK: u8 = 0x15;
const EOT: u8 = 0x04;
/// How long either end waits for the other to start.
const START_MS: u64 = 60_000;
/// How long the sender waits for an answer before sending again (the console's own wait).
const ANSWER_MS: u64 = 2_000;
const TRIES: u32 = 3;
/// A packet's bytes come back to back: a gap this long ends a broken one.
const GAP_MS: u64 = 500;

/// One end of the protocol, driven by the bytes that come in and the time.
pub trait End {
    /// Takes the bytes that came in by `now` (ms), returns the bytes to send.
    fn step(&mut self, input: &[u8], now: u64) -> Vec<u8>;
    /// `Some(Ok)` when done, `Some(Err)` when it failed, `None` while it runs.
    fn outcome(&self) -> Option<Result<(), String>>;
}

fn sum(k: u8, data: &[u8]) -> u8 {
    data.iter().fold(k, |s, &b| s.wrapping_add(b))
}

/// The packet for record `k`.
pub fn packet(k: u8, data: &[u8]) -> Vec<u8> {
    let mut p = vec![b'R', k];
    p.extend_from_slice(data);
    p.push(sum(k, data));
    p
}

// ---------------------------------------------------------------- sending

enum SendState {
    Hello,
    Record(usize),
    Eot,
    Done,
    Failed(String),
}

/// Sends records (the console's order, newest first), oldest first as the protocol has it.
pub struct Sender {
    records: Vec<Vec<u8>>,
    state: SendState,
    next_at: u64,
    started: Option<u64>,
    tries: u32,
    /// For the test, a bad line: the first try of each of these records goes with a wrong sum.
    pub spoil: Vec<usize>,
    /// For the test: the first ACK to each of these is lost (HELLO_K, a record number, EOT_K).
    pub deaf: Vec<u8>,
    /// Bytes in that don't make a whole answer yet.
    inbuf: Vec<u8>,
}

/// What an answer answers, after its ACK or NAK: a record's number, or the hello or the end.
pub const HELLO_K: u8 = 0xFF;
pub const EOT_K: u8 = 0xFE;

impl Sender {
    pub fn new(records: Vec<Vec<u8>>) -> Self {
        Sender {
            records,
            state: SendState::Hello,
            next_at: 0,
            started: None,
            tries: 0,
            spoil: Vec::new(),
            deaf: Vec::new(),
            inbuf: Vec::new(),
        }
    }

    fn send_record(&mut self, k: usize, now: u64) -> Vec<u8> {
        self.tries += 1;
        self.next_at = now + ANSWER_MS;
        let data = &self.records[self.records.len() - 1 - k];
        let mut p = packet(k as u8, data);
        if self.tries == 1 && self.spoil.contains(&k) {
            *p.last_mut().unwrap() ^= 0xFF;
        }
        p
    }

    fn send_eot(&mut self, now: u64) -> Vec<u8> {
        self.tries += 1;
        self.next_at = now + ANSWER_MS;
        vec![EOT]
    }

    /// The answer to `k` in what has come in: ACK if it is acknowledged (unless the test loses
    /// it), else NAK if any NAK came. An ACK to anything else is late and skipped.
    fn answer(&mut self, input: &[u8], k: u8) -> Option<u8> {
        self.inbuf.extend_from_slice(input);
        let mut got = None;
        let mut i = 0;
        while i < self.inbuf.len() {
            let b = self.inbuf[i];
            if b != ACK && b != NAK {
                i += 1;
                continue;
            }
            let Some(&tag) = self.inbuf.get(i + 1) else { break };
            i += 2;
            if b == NAK && got.is_none() {
                got = Some(NAK);
            } else if b == ACK && tag == k {
                if let Some(d) = self.deaf.iter().position(|&d| d == k) {
                    self.deaf.remove(d);
                } else {
                    got = Some(ACK);
                }
            }
        }
        self.inbuf.drain(..i);
        got
    }
}

impl End for Sender {
    fn step(&mut self, input: &[u8], now: u64) -> Vec<u8> {
        let started = *self.started.get_or_insert(now);
        let n = self.records.len();
        match self.state {
            SendState::Hello => {
                if self.answer(input, HELLO_K) == Some(ACK) {
                    self.state = SendState::Record(0);
                    self.tries = 0;
                    return self.send_record(0, now);
                }
                if now - started > START_MS {
                    self.state = SendState::Failed("no answer on the link".into());
                } else if now >= self.next_at {
                    self.next_at = now + 500;
                    return vec![b'S', b'V', b'1', n as u8];
                }
            }
            SendState::Record(k) => {
                let answer = self.answer(input, k as u8);
                if answer == Some(ACK) {
                    self.tries = 0;
                    if k + 1 == n {
                        self.state = SendState::Eot;
                        return self.send_eot(now);
                    }
                    self.state = SendState::Record(k + 1);
                    return self.send_record(k + 1, now);
                }
                if answer == Some(NAK) || now >= self.next_at {
                    if self.tries >= TRIES {
                        self.state = SendState::Failed(format!("the link dropped at record {}", k + 1));
                    } else {
                        return self.send_record(k, now);
                    }
                }
            }
            SendState::Eot => {
                let answer = self.answer(input, EOT_K);
                if answer == Some(ACK) {
                    self.state = SendState::Done;
                } else if answer == Some(NAK) || now >= self.next_at {
                    if self.tries >= TRIES {
                        // Every record was acknowledged: the other end has them all, and may
                        // have gone on before our end came (as the console's sender sees it).
                        self.state = SendState::Done;
                    } else {
                        return self.send_eot(now);
                    }
                }
            }
            SendState::Done | SendState::Failed(_) => {}
        }
        Vec::new()
    }

    fn outcome(&self) -> Option<Result<(), String>> {
        match &self.state {
            SendState::Done => Some(Ok(())),
            SendState::Failed(e) => Some(Err(e.clone())),
            _ => None,
        }
    }
}

// ---------------------------------------------------------------- receiving

/// After the hello, how long the receiver waits with nothing coming before it stops.
const QUIET_MS: u64 = 10_000;

/// Takes records in. `records` ends in the console's order, newest first.
#[derive(Default)]
pub struct Receiver {
    pub records: Vec<Vec<u8>>,
    n: Option<usize>,
    buf: Vec<u8>,
    last_byte: u64,
    started: Option<u64>,
    done: bool,
    failed: Option<String>,
    /// For the test: the first ACK to each of these is not sent (HELLO_K, a record number, EOT_K).
    pub drop_ack: Vec<u8>,
    /// For the test: the first good copy of each of these records is answered with NAK.
    pub nak_first: Vec<usize>,
}

impl Receiver {
    fn ack(&mut self, out: &mut Vec<u8>, k: u8) {
        match self.drop_ack.iter().position(|&d| d == k) {
            Some(i) => {
                self.drop_ack.remove(i);
            }
            None => out.extend([ACK, k]),
        }
    }

    fn nak(&self, out: &mut Vec<u8>) {
        out.extend([NAK, self.records.len() as u8]);
    }

    fn finish(&mut self) {
        self.records.reverse();
        self.done = true;
    }
}

impl End for Receiver {
    fn step(&mut self, input: &[u8], now: u64) -> Vec<u8> {
        let started = *self.started.get_or_insert(now);
        let mut out = Vec::new();
        if self.done || self.failed.is_some() {
            return out;
        }
        if !input.is_empty() {
            self.last_byte = now;
        } else if let Some(n) = self.n {
            if !self.buf.is_empty() && now - self.last_byte > GAP_MS {
                self.buf.clear(); // a broken packet
                self.nak(&mut out);
            } else if now - self.last_byte > QUIET_MS {
                if self.records.len() == n {
                    self.finish(); // all in and no EOT: kept all the same, as the console does
                } else {
                    self.failed = Some(format!("the link dropped after {} of {n} records", self.records.len()));
                }
                return out;
            }
        }
        for &b in input {
            let Some(n) = self.n else {
                // The hello: 'S' 'V' '1' n. Only the last four bytes matter.
                if self.buf.len() == 4 {
                    self.buf.remove(0);
                }
                self.buf.push(b);
                let l = self.buf.len();
                if l >= 4 && self.buf[l - 4..l - 1] == *b"SV1" && (1..=RECORDS as u8).contains(&b) {
                    self.n = Some(b as usize);
                    self.buf.clear();
                    self.ack(&mut out, HELLO_K);
                }
                continue;
            };
            let got = self.records.len();
            if self.buf.is_empty() {
                if got == n && b == EOT {
                    self.ack(&mut out, EOT_K);
                    self.finish();
                    return out;
                }
                if b == b'S' && got == 0 {
                    self.buf.push(b); // the hello again?
                    continue;
                }
                if b != b'R' {
                    continue; // noise
                }
            }
            if self.buf.first() == Some(&b'S') {
                // The hello again, before any record: our ACK was lost, or the sender started
                // again (maybe with another n). Answer again, and take its n.
                self.buf.push(b);
                if self.buf.len() == 4 {
                    self.buf.clear();
                    if (1..=RECORDS as u8).contains(&b) {
                        self.n = Some(b as usize);
                        out.extend([ACK, HELLO_K]);
                    }
                } else if !b"SV1".starts_with(&self.buf) {
                    // Not a hello after all: this byte may start the real thing.
                    self.buf.clear();
                    if b == b'S' || b == b'R' {
                        self.buf.push(b);
                    }
                }
                continue;
            }
            self.buf.push(b);
            if self.buf.len() == 2 + RECORD + 1 {
                let k = self.buf[1] as usize;
                let data = self.buf[2..2 + RECORD].to_vec();
                let good = sum(k as u8, &data) == self.buf[2 + RECORD];
                self.buf.clear();
                if !good {
                    self.nak(&mut out);
                } else if k == got && got < n {
                    if let Some(i) = self.nak_first.iter().position(|&x| x == k) {
                        self.nak_first.remove(i);
                        self.nak(&mut out);
                        continue;
                    }
                    self.records.push(data);
                    self.ack(&mut out, k as u8);
                } else if got > 0 && k + 1 == got {
                    out.extend([ACK, k as u8]); // again: its ACK was lost
                } else {
                    self.nak(&mut out);
                }
            }
        }
        if self.n.is_none() && now - started > START_MS {
            self.failed = Some("no console sent anything".into());
        }
        out
    }

    fn outcome(&self) -> Option<Result<(), String>> {
        if self.done {
            Some(Ok(()))
        } else {
            self.failed.clone().map(Err)
        }
    }
}

// ---------------------------------------------------------------- files and the port

pub fn read_file(path: &Path) -> Result<Vec<Vec<u8>>, String> {
    let bytes = std::fs::read(path).map_err(|e| format!("{}: {e}", path.display()))?;
    if bytes.is_empty() || bytes.len() % RECORD != 0 || bytes.len() / RECORD > RECORDS {
        return Err(format!("{}: not a backup (1 to 10 records of 64 bytes)", path.display()));
    }
    let records: Vec<Vec<u8>> = bytes.chunks(RECORD).map(<[u8]>::to_vec).collect();
    if records.iter().any(|r| r[0] == 0 && r[1] == 0) {
        return Err(format!("{}: a record with game id 0000 (free)", path.display()));
    }
    Ok(records)
}

/// The link's rate (3C's rate index 0).
const BAUD: u32 = 5_208;

/// Run `end` over the serial port `port` until it finishes. The port is opened raw (no echo,
/// no line editing, no flow control) at BAUD, 8 data bits, no parity, one stop bit.
fn run_port(port: &str, end: &mut dyn End) -> Result<(), String> {
    let mut dev = serialport::new(port, BAUD)
        .data_bits(serialport::DataBits::Eight)
        .parity(serialport::Parity::None)
        .stop_bits(serialport::StopBits::One)
        .flow_control(serialport::FlowControl::None)
        .timeout(Duration::from_millis(10))
        .open()
        .map_err(|e| format!("{port}: {e}"))?;
    let t0 = Instant::now();
    let mut b = [0u8; 256];
    loop {
        let input = match dev.read(&mut b) {
            Ok(n) => b[..n].to_vec(),
            Err(e) if matches!(e.kind(), std::io::ErrorKind::TimedOut | std::io::ErrorKind::Interrupted) => Vec::new(),
            Err(e) => return Err(format!("{port}: {e}")),
        };
        let out = end.step(&input, t0.elapsed().as_millis() as u64);
        if !out.is_empty() {
            dev.write_all(&out).and_then(|()| dev.flush()).map_err(|e| format!("{port}: {e}"))?;
        }
        if let Some(r) = end.outcome() {
            std::thread::sleep(Duration::from_millis(100)); // let the last ACK go out
            return r;
        }
    }
}

pub fn cmd_saves(args: &[String]) -> Result<bool, String> {
    let usage = "usage: obios saves get FILE --port DEV | put FILE --port DEV | test";
    let port = || -> Result<String, String> {
        match args.iter().position(|a| a == "--port") {
            Some(i) => args.get(i + 1).cloned().ok_or_else(|| usage.to_owned()),
            None => Err(usage.into()),
        }
    };
    match (args.first().map(String::as_str), args.get(1)) {
        (Some("get"), Some(file)) => {
            let mut r = Receiver::default();
            println!("waiting for a console: Saved games, C");
            run_port(&port()?, &mut r)?;
            let bytes: Vec<u8> = r.records.concat();
            std::fs::write(file, bytes).map_err(|e| format!("{file}: {e}"))?;
            println!("wrote {} record(s) to {file}", r.records.len());
            Ok(true)
        }
        (Some("put"), Some(file)) => {
            let records = read_file(Path::new(file))?;
            let n = records.len();
            let mut s = Sender::new(records);
            println!("sending {n} record(s): on the console, Saved games, D");
            run_port(&port()?, &mut s)?;
            println!("sent {n} record(s)");
            Ok(true)
        }
        (Some("test"), _) => test(),
        _ => Err(usage.into()),
    }
}

// ---------------------------------------------------------------- the end-to-end test

fn open_bios() -> Result<Bios, String> {
    let dir = crate::out_dir();
    let read = |n: &str| std::fs::read(dir.join(n)).map_err(|e| format!("out/bios/{n}: {e} (run obios build)"));
    Bios::from_bytes(&read("open-internal.bin")?, &read("open-kernel.bin")?).map_err(|e| format!("{e:?}"))
}

/// A record: game id, `+2` = 00, a name, then `fill` to the end.
fn rec(id: u16, name: &str, fill: u8) -> Vec<u8> {
    let mut r = vec![(id >> 8) as u8, id as u8, 0];
    r.extend_from_slice(name.as_bytes());
    r.push(0);
    r.resize(RECORD, fill);
    r
}

fn put_records(sys: &mut System, records: &[Vec<u8>]) {
    for i in 0..RECORDS {
        let free = {
            let mut f = vec![0, 0];
            f.resize(RECORD, 0xFF);
            f
        };
        let r = records.get(i).unwrap_or(&free);
        for (j, &b) in r.iter().enumerate() {
            sys.poke(RECORDS_AT + (i * RECORD + j) as u16, b);
        }
    }
}

fn get_records(sys: &System) -> Vec<Vec<u8>> {
    (0..RECORDS)
        .map(|i| (0..RECORD).map(|j| sys.peek(RECORDS_AT + (i * RECORD + j) as u16)).collect())
        .collect()
}

fn ids(records: &[Vec<u8>]) -> Vec<u16> {
    records.iter().map(|r| u16::from_be_bytes([r[0], r[1]])).collect()
}

/// A console in the test, with its presses (frames counted from SETUP).
struct Console {
    sys: System,
    presses: Vec<(u64, u16)>,
}

/// The menu is up by then (the start-up intro takes about 3.9 s); records go in here.
const SETUP: u64 = 240;
const FRAME_MS: f64 = 1000.0 / 59.732_155;

impl Console {
    fn new(records: &[Vec<u8>], presses: &[(u64, u16)]) -> Result<Self, String> {
        let mut sys = System::new(open_bios()?);
        while sys.frame() < SETUP {
            sys.run_frame();
        }
        put_records(&mut sys, records);
        Ok(Console { sys, presses: presses.iter().map(|&(f, b)| (SETUP + f, b)).collect() })
    }

    fn frame(&mut self) {
        let f = self.sys.frame();
        self.sys.input_mut().buttons =
            self.presses.iter().filter(|&&(at, _)| (at..at + 6).contains(&f)).fold(0, |b, &(_, k)| b | k);
        self.sys.run_frame();
    }

    fn now(&self) -> u64 {
        ((self.sys.frame() - SETUP) as f64 * FRAME_MS) as u64
    }

    /// Its screen to out/saves-test-NAME.png if the case failed, or always with SAVES_DEBUG
    /// set (which also prints the bytes on the link).
    fn shot(&self, name: &str, failed: bool) {
        if !failed && std::env::var_os("SAVES_DEBUG").is_none() {
            return;
        }
        let path = crate::build::root().join("out").join(format!("saves-test-{name}.png"));
        let rgba = self.sys.framebuffer_rgba_with_bios_colour(false);
        let png = gc_host::png::encode_rgba(gc_core::SCREEN_WIDTH, gc_core::SCREEN_HEIGHT, &rgba);
        let _ = std::fs::write(&path, png);
        println!("  its screen: {}", path.display());
    }
}

/// Run a console against a PC end for `frames` frames after SETUP, or until both are done.
fn against_pc(c: &mut Console, end: &mut dyn End, frames: u64) {
    while c.sys.frame() < SETUP + frames {
        c.frame();
        let sent = c.sys.link_mut().take_sent();
        let out = end.step(&sent, c.now());
        if std::env::var_os("SAVES_DEBUG").is_some() && (!sent.is_empty() || !out.is_empty()) {
            eprintln!("{:5} con {:02X?} pc {:02X?}", c.now(), sent, out);
        }
        c.sys.link_mut().send_to_console(&out);
        if end.outcome().is_some() && c.sys.frame() > SETUP + 900 {
            // a little longer, for the console's own ending
            for _ in 0..30 {
                c.frame();
            }
            break;
        }
    }
}

fn check(fails: &mut Vec<String>, name: &str, ok: bool, what: String) {
    if !ok {
        fails.push(format!("{name}: {what}"));
    }
}

fn test() -> Result<bool, String> {
    let a = rec(0x0917, "LIGHTS OUT", 0x11);
    let b = rec(0x1234, "TEST GAME", 0x22);
    let c3 = rec(0x0A0B, "THIRD", 0x33);
    // The cases share nothing: each boots its own console(s), so they run at once.
    let results: Vec<Result<Vec<String>, String>> = std::thread::scope(|sc| {
        let mut cases = Vec::new();

        // 1. The console sends all three (B: Saved games, C, A: all) to the PC.
        cases.push(sc.spawn(|| -> Result<Vec<String>, String> {
            let mut fails: Vec<String> = Vec::new();
            let mut con = Console::new(&[a.clone(), b.clone(), c3.clone()], &[(60, button::B), (160, button::C), (200, button::A)])?;
            let mut pc = Receiver::default();
            against_pc(&mut con, &mut pc, 1800);
            let name = "send all to a PC";
            check(&mut fails, name, pc.outcome() == Some(Ok(())), format!("the PC end: {:?}", pc.outcome()));
            check(&mut fails, name, pc.records == [a.clone(), b.clone(), c3.clone()], format!("got ids {:04X?}", ids(&pc.records)));
            check(&mut fails, name, get_records(&con.sys)[..3] == [a.clone(), b.clone(), c3.clone()], "the console's records changed".into());
            con.shot("send-all", !fails.is_empty());
            Ok(fails)
        }));

        // 2. The console sends the selected one (Down, C, C).
        cases.push(sc.spawn(|| -> Result<Vec<String>, String> {
            let mut fails: Vec<String> = Vec::new();
            let n = 0;
            let mut con = Console::new(
                &[a.clone(), b.clone(), c3.clone()],
                &[(60, button::B), (160, button::DOWN), (200, button::C), (240, button::C)],
            )?;
            let mut pc = Receiver::default();
            against_pc(&mut con, &mut pc, 1500);
            let name = "send one to a PC";
            check(&mut fails, name, pc.outcome() == Some(Ok(())), format!("the PC end: {:?}", pc.outcome()));
            check(&mut fails, name, pc.records == [b.clone()], format!("got ids {:04X?}", ids(&pc.records)));
            con.shot("send-one", fails.len() > n);
            Ok(fails)
        }));

        // 3. The PC sends two to a console with all ten used (D): a new game and a newer record
        // of one it has. The first try of record 0 arrives spoilt: the console asks again.
        cases.push(sc.spawn(|| -> Result<Vec<String>, String> {
            let mut fails: Vec<String> = Vec::new();
            let n = 0;
            let full: Vec<Vec<u8>> = (0..10).map(|i| rec(0x5000 + i, "OLD", 0x40 + i as u8)).collect();
            let newer = rec(0x5004, "NEWER", 0x99);
            let fresh = rec(0x7777, "FRESH", 0x77);
            let mut con = Console::new(&full, &[(60, button::B), (160, button::D)])?;
            let mut pc = Sender::new(vec![fresh.clone(), newer.clone()]); // newest first
            pc.spoil = vec![0];
            against_pc(&mut con, &mut pc, 1800);
            let name = "get from a PC";
            check(&mut fails, name, pc.outcome() == Some(Ok(())), format!("the PC end: {:?}", pc.outcome()));
            let got = get_records(&con.sys);
            let mut want = vec![fresh.clone(), newer.clone()];
            want.extend(full.iter().filter(|r| r[1] != 0x04).take(8).cloned()); // 5009 drops out
            check(&mut fails, name, got == want, format!("records {:04X?}, want {:04X?}", ids(&got), ids(&want)));
            con.shot("get", fails.len() > n);
            Ok(fails)
        }));

        // 4. Console to console: one sends all (C, A), the other takes them in (D) and keeps its own
        // behind them; a game both have keeps the sender's record.
        cases.push(sc.spawn(|| -> Result<Vec<String>, String> {
            let mut fails: Vec<String> = Vec::new();
            let n = 0;
            let theirs = rec(0x0917, "MINE", 0x55);
            let other = rec(0x4444, "OTHER", 0x44);
            let mut tx = Console::new(&[a.clone(), b.clone()], &[(60, button::B), (200, button::C), (240, button::A)])?;
            let mut rx = Console::new(&[other.clone(), theirs.clone()], &[(60, button::B), (160, button::D)])?;
            while tx.sys.frame() < SETUP + 1500 {
                tx.frame();
                rx.frame();
                let ab = tx.sys.link_mut().take_sent();
                let ba = rx.sys.link_mut().take_sent();
                rx.sys.link_mut().send_to_console(&ab);
                tx.sys.link_mut().send_to_console(&ba);
            }
            let name = "console to console";
            let got = get_records(&rx.sys);
            check(
                &mut fails,
                name,
                got[..3] == [a.clone(), b.clone(), other.clone()] && got[3][..2] == [0, 0],
                format!("records {:04X?}", ids(&got)),
            );
            check(&mut fails, name, get_records(&tx.sys)[..2] == [a.clone(), b.clone()], "the sender's records changed".into());
            tx.shot("c2c-sender", fails.len() > n);
            rx.shot("c2c-receiver", fails.len() > n);
            Ok(fails)
        }));

        // 5. Nothing at the other end: B cancels the wait, back on Saved games, link off.
        cases.push(sc.spawn(|| -> Result<Vec<String>, String> {
            let mut fails: Vec<String> = Vec::new();
            let n = 0;
            let mut con = Console::new(&[a.clone()], &[(60, button::B), (160, button::D), (400, button::B)])?;
            for _ in 0..600 {
                con.frame();
            }
            let name = "cancel";
            let urtc = con.sys.peek(0x2E);
            check(&mut fails, name, urtc == 0, format!("URTC {urtc:02X} after the cancel"));
            check(&mut fails, name, get_records(&con.sys)[0] == a, "the records changed".into());
            con.shot("cancel", fails.len() > n);
            Ok(fails)
        }));

        // 6. Lost bytes, console to PC: the PC's ACK to the hello, to record 1 and to the end are
        // lost, and it answers the first good copy of record 0 with NAK. The console sends the
        // hello, record 0 and record 1 again, and calls it done when the end goes unanswered.
        cases.push(sc.spawn(|| -> Result<Vec<String>, String> {
            let mut fails: Vec<String> = Vec::new();
            let n = 0;
            let mut con = Console::new(&[a.clone(), b.clone(), c3.clone()], &[(60, button::B), (160, button::C), (200, button::A)])?;
            let mut pc = Receiver { drop_ack: vec![HELLO_K, 1, EOT_K], nak_first: vec![0], ..Receiver::default() };
            against_pc(&mut con, &mut pc, 2400);
            let name = "lost bytes, console to PC";
            check(&mut fails, name, pc.outcome() == Some(Ok(())), format!("the PC end: {:?}", pc.outcome()));
            check(&mut fails, name, pc.records == [a.clone(), b.clone(), c3.clone()], format!("got ids {:04X?}", ids(&pc.records)));
            check(&mut fails, name, pc.drop_ack.is_empty() && pc.nak_first.is_empty(), "not every loss happened".into());
            con.shot("lost-c2pc", fails.len() > n);
            Ok(fails)
        }));

        // 7. Lost bytes, PC to console: the console's ACKs to the hello, to record 0 and to the end
        // never reach the PC. The console answers the hello again, acknowledges record 0's second
        // copy without keeping it twice, and the PC calls it done when the end goes unanswered.
        cases.push(sc.spawn(|| -> Result<Vec<String>, String> {
            let mut fails: Vec<String> = Vec::new();
            let n = 0;
            let mut con = Console::new(&[c3.clone()], &[(60, button::B), (160, button::D)])?;
            let mut pc = Sender::new(vec![a.clone(), b.clone()]);
            pc.deaf = vec![HELLO_K, 0, EOT_K];
            against_pc(&mut con, &mut pc, 2400);
            let name = "lost bytes, PC to console";
            check(&mut fails, name, pc.outcome() == Some(Ok(())), format!("the PC end: {:?}", pc.outcome()));
            let got = get_records(&con.sys);
            check(
                &mut fails,
                name,
                got[..3] == [a.clone(), b.clone(), c3.clone()] && got[3][..2] == [0, 0],
                format!("records {:04X?}", ids(&got)),
            );
            check(&mut fails, name, pc.deaf.is_empty(), "not every loss happened".into());
            con.shot("lost-pc2c", fails.len() > n);
            Ok(fails)
        }));

        // 8. A sender that starts again with another n before any record (B, then send one instead
        // of all): the console takes the new hello's n. Then the same for the PC's end, alone.
        cases.push(sc.spawn(|| -> Result<Vec<String>, String> {
            let mut fails: Vec<String> = Vec::new();
            let n = 0;
            let mut con = Console::new(&[c3.clone()], &[(60, button::B), (160, button::D)])?;
            let mut old_hello = true;
            let mut pc = Sender::new(vec![a.clone()]);
            while con.sys.frame() < SETUP + 1500 {
                con.frame();
                let sent = con.sys.link_mut().take_sent();
                if old_hello {
                    // the first attempt: a hello for 3, answered, then nothing (the sender's B)
                    if con.sys.frame() == SETUP + 200 {
                        con.sys.link_mut().send_to_console(b"SV1\x03");
                    }
                    if sent.windows(2).any(|w| w == [ACK, HELLO_K]) {
                        old_hello = false;
                    }
                    continue;
                }
                let out = pc.step(&sent, con.now());
                con.sys.link_mut().send_to_console(&out);
            }
            let name = "a sender starting again";
            check(&mut fails, name, !old_hello, "the first hello wasn't answered".into());
            check(&mut fails, name, pc.outcome() == Some(Ok(())), format!("the PC end: {:?}", pc.outcome()));
            let got = get_records(&con.sys);
            check(&mut fails, name, got[..2] == [a.clone(), c3.clone()] && got[2][..2] == [0, 0], format!("records {:04X?}", ids(&got)));
            con.shot("restart", fails.len() > n);

            let mut r = Receiver::default();
            let mut feed = |bytes: &[u8], t: u64| r.step(bytes, t);
            let mut answers = feed(b"SV1\x03", 0);
            answers.extend(feed(b"S", 600)); // a stray byte, then the new hello
            answers.extend(feed(b"SV1\x01", 700));
            answers.extend(feed(&packet(0, &b), 800));
            answers.extend(feed(&[EOT], 900));
            check(
                &mut fails,
                "the PC end, a sender starting again",
                r.outcome() == Some(Ok(())) && r.records == [b.clone()] && answers == [ACK, HELLO_K, ACK, HELLO_K, ACK, 0, ACK, EOT_K],
                format!("{:?}, {} records, answers {answers:02X?}", r.outcome(), r.records.len()),
            );
            Ok(fails)
        }));

        cases.into_iter().map(|c| c.join().unwrap_or_else(|_| Err("a case panicked".into()))).collect()
    });
    let ran = results.len();
    let mut failed = 0;
    for r in results {
        let fails = r?;
        if !fails.is_empty() {
            failed += 1;
        }
        for f in &fails {
            println!("FAIL {f}");
        }
    }
    println!("{} passed, {failed} failed", ran - failed);
    Ok(failed == 0)
}
