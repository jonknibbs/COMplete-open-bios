//! `online`: the open BIOS's score service, and an end-to-end test of High scores against it.
//!
//!   online test [--sheet FILE] [--frames N]
//!       Boots the open BIOS (out/bios, built by `obios build`) with no cart, puts two save
//!       records and some initials in battery RAM, opens High scores and goes online through
//!       the emulator's Hayes modem, with this crate's service at the far end. Checks the lines
//!       the service received, in order, what it stored and that the call ended on hook. What
//!       the console shows is not checked: --sheet writes it for a look, and a failing run
//!       always writes its last frame to out/online-test-fail.png. Exit 1 on a failure.
//!
//! The service itself is `service.rs`; a real server can speak the same protocol over a modem.

mod service;

use std::path::{Path, PathBuf};
use std::process::ExitCode;

use gc_core::{Bios, System, button};
use gc_host::link::modem::{Line, Modem};
use gc_host::link::{LinkPeer, LinkPort};

use service::{Row, Service};

/// The modem with the score service behind it.
#[derive(Default)]
struct ScorePeer {
    modem: Modem,
    service: Service,
}

impl LinkPeer for ScorePeer {
    fn frame(&mut self, uart: &mut gc_core::uart::Uart) {
        let sent = uart.take_sent();
        self.modem.frame(&sent, uart, &mut self.service);
    }

    fn unplug(&mut self) {
        self.modem.unplug(&mut self.service);
    }
}

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

fn open_bios() -> Result<Bios, String> {
    let dir = root().join("out/bios");
    let read = |n: &str| std::fs::read(dir.join(n)).map_err(|e| format!("out/bios/{n}: {e} (run obios build)"));
    Bios::from_bytes(&read("open-internal.bin")?, &read("open-kernel.bin")?).map_err(|e| format!("{e:?}"))
}

/// A save record as carts write them (spec 1.7): id, `+2` = 00 (listed), name, 01, score, 00.
fn record(sys: &mut System, at: u16, id: u16, name: &str, score: &str) {
    let mut bytes = vec![(id >> 8) as u8, id as u8, 0];
    bytes.extend_from_slice(name.as_bytes());
    bytes.push(1);
    bytes.extend_from_slice(score.as_bytes());
    bytes.push(0);
    bytes.resize(64, 0);
    for (i, b) in bytes.into_iter().enumerate() {
        sys.poke(at + i as u16, b);
    }
}

/// A scripted press: from `frame`, hold `buttons` for `frames`.
struct Press {
    frame: u64,
    buttons: u16,
    frames: u64,
}

/// The last scripted frame plus the hang-up's own time (BYE, 1 s, +++, 1.25 s, ATH).
const SCRIPT_END: u64 = 240 + 1300 + 200;

fn write_png(path: &Path, shots: &[Vec<u8>]) -> Result<(), String> {
    let tiles: Vec<&[u8]> = shots.iter().map(Vec::as_slice).collect();
    let (w, h, rgba) =
        gc_host::png::contact_sheet(gc_core::SCREEN_WIDTH, gc_core::SCREEN_HEIGHT, 6, &tiles, [0xFF, 0x00, 0xFF]);
    let png = gc_host::png::encode_rgba(w, h, &rgba);
    std::fs::write(path, png).map_err(|e| format!("{}: {e}", path.display()))?;
    println!("wrote {}", path.display());
    Ok(())
}

fn test(sheet: Option<PathBuf>, frames: u64) -> Result<(), String> {
    if frames < SCRIPT_END {
        return Err(format!("--frames {frames} ends before the script does ({SCRIPT_END})"));
    }
    let mut sys = System::new(open_bios()?);
    let mut peer = ScorePeer::default();
    // Already on the service: a better Lights Out score than ours, and one for Mines.
    for (id, ini, score, name) in [("0917", "ZED", "  99,999", "LIGHTS OUT"), ("0917", "AMY", "     500", "LIGHTS OUT")] {
        peer.service.scores.put(id, Row { initials: ini.into(), score: score.into(), name: name.into() });
    }
    let mut port = LinkPort::default();
    // Start-up, then the records go in (the shell sets battery RAM up at power-on).
    const SETUP: u64 = 240;
    let script = [
        Press { frame: SETUP + 30, buttons: button::MENU, frames: 6 },   // the apps screen
        Press { frame: SETUP + 130, buttons: button::A, frames: 6 },     // open High scores (the first app)
        Press { frame: SETUP + 220, buttons: button::A, frames: 6 },     // go online
        Press { frame: SETUP + 900, buttons: button::DOWN, frames: 6 },  // the next game's list
        Press { frame: SETUP + 1300, buttons: button::B, frames: 6 },    // hang up
    ];
    let mut shots = Vec::new();
    while sys.frame() < frames {
        let f = sys.frame();
        if f == SETUP {
            record(&mut sys, 0xFC60, 0x0917, "LIGHTS OUT", "   1200");
            record(&mut sys, 0xFCA0, 0x1234, "TEST GAME", "42");
            for (i, &b) in b"JON".iter().enumerate() {
                sys.poke(0xFEE4 + i as u16, b);
            }
            // Mines' first place: initials, 0 hundreds, 42 seconds, no date (docs/apps.md).
            for (i, &b) in b"ABC\x00\x2A\x00\x00".iter().enumerate() {
                sys.poke(0xFEE7 + i as u16, b);
            }
        }
        sys.input_mut().buttons = script
            .iter()
            .filter(|p| (p.frame..p.frame + p.frames).contains(&f))
            .fold(0, |b, p| b | p.buttons);
        sys.run_frame();
        port.frame_completed(&mut sys, &mut peer);
        if sheet.is_some() && f % 60 == 0 {
            shots.push(sys.framebuffer_rgba_with_bios_colour(false));
        }
    }
    shots.push(sys.framebuffer_rgba_with_bios_colour(false));

    println!("service received:");
    for l in &peer.service.log {
        println!("  {l}");
    }
    println!("modem: {}", peer.modem.line().describe());
    if let Some(path) = &sheet {
        write_png(path, &shots)?;
    }

    let log = &peer.service.log;
    let mut fails = Vec::new();
    // In this order (other lines may come between): hello, every score, both lists, goodbye.
    let want = [
        "SCORES 1",
        "PUT|0917|JON|   1200|LIGHTS OUT",
        "PUT|1234|JON|42|TEST GAME",
        "PUT|MINES|ABC|042|Mines",
        "GET|0917",
        "GET|1234",
        "BYE",
    ];
    let mut at = 0;
    for w in want {
        match log[at..].iter().position(|l| l == w) {
            Some(i) => at += i + 1,
            None if log.iter().any(|l| l == w) => fails.push(format!("`{w}` came out of order")),
            None => fails.push(format!("the service never got `{w}`")),
        }
    }
    if *peer.modem.line() != Line::OnHook {
        fails.push(format!("the call didn't end on hook: {}", peer.modem.line().describe()));
    }
    let has = |id: &str, ini: &str, score: &str| {
        peer.service.scores.get(id).iter().any(|r| r.initials == ini && r.score == score)
    };
    for (id, ini, score) in [("0917", "JON", "   1200"), ("1234", "JON", "42"), ("MINES", "ABC", "042")] {
        if !has(id, ini, score) {
            fails.push(format!("the service didn't store {id} {ini} `{score}`"));
        }
    }
    let first: Vec<&str> = peer.service.scores.get("0917").iter().map(|r| r.initials.as_str()).collect();
    if first != ["ZED", "JON", "AMY"] {
        fails.push(format!("the Lights Out list ranks {first:?}, not ZED, JON, AMY"));
    }
    if !fails.is_empty() {
        let path = root().join("out/online-test-fail.png");
        let _ = std::fs::create_dir_all(root().join("out"));
        write_png(&path, &shots[shots.len() - 1..])?;
    }
    if fails.is_empty() {
        println!("ok");
        Ok(())
    } else {
        Err(fails.join("\n"))
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut sheet = None;
    let mut frames = 2000;
    let mut it = args.iter();
    let cmd = it.next().map(String::as_str);
    while let Some(a) = it.next() {
        match a.as_str() {
            "--sheet" => match it.next() {
                Some(f) => sheet = Some(PathBuf::from(f)),
                None => {
                    eprintln!("--sheet needs a file");
                    return ExitCode::from(2);
                }
            },
            "--frames" => match it.next().and_then(|n| n.parse().ok()) {
                Some(n) => frames = n,
                None => {
                    eprintln!("--frames needs a number");
                    return ExitCode::from(2);
                }
            },
            _ => {
                eprintln!("unknown argument {a}");
                return ExitCode::from(2);
            }
        }
    }
    let result = match cmd {
        Some("test") => test(sheet, frames),
        _ => Err("usage: online test [--sheet FILE] [--frames N]".into()),
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("{e}");
            ExitCode::FAILURE
        }
    }
}
