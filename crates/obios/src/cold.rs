//! Cold-start tests (`obios cold`): power on the open BIOS with extended RAM prepared, press
//! keys at chosen frames, and check `E000-FFFF` and a few registers when the probe cart gets
//! its power-on init, at later frames, and at chosen calls into the cart (`at_message`). `tests/cold.toml` defines them. The probe cart is
//! the cart: its entry (`4020`) is the power-on init's first call (spec 1.7, 2.3).

use std::collections::BTreeMap;

use gc_core::bus::BankSource;
use gc_core::{Bios, Cart, StopReason, System, button};
use serde::Deserialize;

use crate::build::{self, Probe};

const ENTRY: u16 = 0x4020;
const EXT: usize = 0xE000;

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct File {
    #[serde(rename = "case")]
    cases: Vec<Case>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct Case {
    name: String,
    /// Every byte of `E000-FFFF` before power-on.
    #[serde(default)]
    fill: u8,
    /// Bytes written over the fill: address (hex) to bytes.
    #[serde(default)]
    ram: BTreeMap<String, Vec<u8>>,
    /// A chain of `count` entries from `E000`, each `F0`, `n`, then `n + 1` bytes of `11`.
    #[serde(default)]
    chain: Option<Chain>,
    #[serde(default)]
    keys: Vec<Key>,
    #[serde(default)]
    poke: Vec<Poke>,
    /// The power-on init must come at or after / before this frame (it must come at all, by
    /// `frames`).
    #[serde(default)]
    init_not_before: Option<u64>,
    #[serde(default)]
    init_not_after: Option<u64>,
    /// Cycles from reset to the init: `[min, max]`.
    #[serde(default)]
    init_cycles: Option<[u64; 2]>,
    /// Cycles from reset to the power-on tick restart's path (`boot_irq.now`, far2.s: the
    /// count's end, menu.s `boot_tick`; spec 2.5): `[min, max]`. Needs `frames` past 445.
    #[serde(default)]
    restart_cycles: Option<[u64; 2]>,
    /// How many frames to run.
    #[serde(default = "default_frames")]
    frames: u64,
    #[serde(default)]
    at_init: Option<Expect>,
    /// Checked when the cart's entry is called with `message` in r2 for the `nth` time (the
    /// power-on init is the first 3, a launch init the second, the start message the first 0).
    #[serde(default)]
    at_message: Vec<Expect>,
    #[serde(default)]
    after: Vec<Expect>,
}

fn default_frames() -> u64 {
    200
}

/// Bytes written into CPU RAM at the start of a frame (what a cart left behind, say).
#[derive(Debug, Deserialize)]
struct Poke {
    frame: u64,
    /// Address (hex, as the CPU sees it).
    addr: String,
    bytes: Vec<u8>,
}

#[derive(Debug, Deserialize)]
struct Chain {
    n: u8,
    count: u32,
}

#[derive(Debug, Deserialize)]
struct Key {
    frame: u64,
    /// `a`, `b`, `c`, `d`, `menu`, `pause`, `power`, `sound`, or `touch`.
    button: String,
    #[serde(default = "five")]
    hold: u64,
}

fn five() -> u64 {
    5
}

fn first() -> u32 {
    1
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct Expect {
    /// For `after`: the frame (counted as `System::frame`) it is checked at.
    #[serde(default)]
    frame: u64,
    /// For `at_message` only, and needed there: the message (r2 at the cart's entry) and which
    /// call with it, from 1.
    #[serde(default)]
    message: Option<u8>,
    #[serde(default = "first")]
    nth: u32,
    /// Bytes: address (hex) to bytes.
    #[serde(default)]
    ram: BTreeMap<String, Vec<u8>>,
    /// Ranges (`"F400-FBFF"`) whose every byte is this value.
    #[serde(default)]
    same: BTreeMap<String, u8>,
    /// Addresses (hex, as the CPU sees them) to `[mask, value]`: `peek & mask == value`.
    #[serde(default)]
    peek: BTreeMap<String, [u8; 2]>,
}

fn hex(s: &str) -> Result<u16, String> {
    u16::from_str_radix(s, 16).map_err(|_| format!("bad address `{s}`"))
}

fn pressed(name: &str) -> Result<u16, String> {
    Ok(match name {
        "a" => button::A,
        "b" => button::B,
        "c" => button::C,
        "d" => button::D,
        "menu" => button::MENU,
        "pause" => button::PAUSE,
        "power" => button::POWER,
        "sound" => button::SOUND,
        "touch" => 0,
        _ => return Err(format!("unknown button `{name}`")),
    })
}

fn in_cart(sys: &System) -> bool {
    matches!(sys.bus().banks()[1].source, BankSource::Cart(0))
}

fn check(sys: &System, e: &Expect, what: &str, out: &mut Vec<String>) -> Result<(), String> {
    let ext = sys.bus().ext_ram();
    for (a, want) in &e.ram {
        let a = usize::from(hex(a)?);
        let got = a
            .checked_sub(EXT)
            .and_then(|o| ext.get(o..o + want.len()))
            .ok_or(format!("`{a:04X}` and {} bytes are not inside E000-FFFF", want.len()))?;
        if got != &want[..] {
            out.push(format!("{what}: {a:04X}: want {want:02X?}, got {got:02X?}"));
        }
    }
    for (r, v) in &e.same {
        let (lo, hi) = r.split_once('-').ok_or(format!("bad range `{r}`"))?;
        let (lo, hi) = (usize::from(hex(lo)?), usize::from(hex(hi)?));
        if lo > hi || lo < EXT {
            return Err(format!("range `{r}` is reversed or below E000"));
        }
        if let Some(i) = (lo..=hi).find(|&i| ext[i - EXT] != *v) {
            out.push(format!("{what}: {r} should be all {v:02X}: {i:04X} is {:02X}", ext[i - EXT]));
        }
    }
    for (a, [mask, v]) in &e.peek {
        let a = hex(a)?;
        let got = sys.peek(a);
        if got & mask != *v {
            out.push(format!("{what}: {a:04X} & {mask:02X}: want {v:02X}, got {:02X}", got & mask));
        }
    }
    Ok(())
}

fn run_case(bios: &Bios, cart: &Probe, restart: u16, c: &Case) -> Result<Vec<String>, String> {
    let mut out = Vec::new();
    if let Some(e) = c.after.iter().find(|e| e.frame >= c.frames) {
        return Err(format!("{}: an `after` at frame {} is never reached (`frames` = {})", c.name, e.frame, c.frames));
    }
    if c.at_message.iter().any(|e| e.message.is_none() || e.frame != 0 || e.nth == 0) {
        return Err(format!("{}: an `at_message` needs `message`, an `nth` from 1, and no `frame`", c.name));
    }
    if c.after.iter().any(|e| e.message.is_some() || e.nth != 1) {
        return Err(format!("{}: `message` and `nth` belong in `at_message`, not `after`", c.name));
    }
    let mut sys = System::new(bios.clone());
    sys.insert_cart(0, Cart::from_bytes(&cart.rom).map_err(|e| format!("{e:?}"))?);
    {
        let mut ext = vec![c.fill; 0x2000];
        if let Some(ch) = &c.chain {
            if u64::from(ch.count) * (u64::from(ch.n) + 3) > 0x2000 {
                return Err(format!("{}: the chain does not fit in E000-FFFF", c.name));
            }
            let mut p = 0;
            for _ in 0..ch.count {
                ext[p] = 0xF0;
                ext[p + 1] = ch.n;
                ext[p + 2..p + 3 + usize::from(ch.n)].fill(0x11);
                p += usize::from(ch.n) + 3;
            }
        }
        for (a, bytes) in &c.ram {
            let a = usize::from(hex(a)?);
            ext.get_mut(a.checked_sub(EXT).ok_or(format!("{}: `{a:04X}` is below E000", c.name))?..)
                .and_then(|t| t.get_mut(..bytes.len()))
                .ok_or(format!("{}: `{a:04X}` runs past FFFF", c.name))?
                .copy_from_slice(bytes);
        }
        for (i, &b) in ext.iter().enumerate() {
            sys.poke((EXT + i) as u16, b);
        }
    }
    sys.set_breakpoints(vec![ENTRY, restart]);
    let mut restarted: Option<u64> = None;
    let mut init: Option<(u64, u64)> = None;
    // Each call into the cart's entry: (message, frame); and how many with each message so far.
    let mut calls: Vec<(u8, u64)> = Vec::new();
    let mut reached = vec![false; c.at_message.len()];
    while sys.frame() < c.frames {
        let f = sys.frame();
        for p in c.poke.iter().filter(|p| p.frame == f) {
            let a = hex(&p.addr)?;
            for (i, &b) in p.bytes.iter().enumerate() {
                sys.poke(a.wrapping_add(i as u16), b);
            }
        }
        let mut buttons = 0;
        sys.input_mut().stylus = None;
        for k in &c.keys {
            if (k.frame..k.frame + k.hold).contains(&f) {
                if k.button == "touch" {
                    sys.input_mut().set_stylus_pixel(30, 40);
                }
                buttons |= pressed(&k.button)?;
            }
        }
        sys.input_mut().buttons = buttons;
        if let StopReason::Breakpoint(pc) = sys.run_frame() {
            if pc == restart && restarted.is_none() {
                restarted = Some(sys.cycles());
            }
            if pc == ENTRY && in_cart(&sys) {
                if init.is_none() {
                    init = Some((sys.frame(), sys.cycles()));
                    if let Some(e) = &c.at_init {
                        check(&sys, e, "at the init", &mut out)?;
                    }
                }
                let m = sys.cpu().r(2);
                calls.push((m, sys.frame()));
                let nth = calls.iter().filter(|(k, _)| *k == m).count() as u32;
                for (i, e) in c.at_message.iter().enumerate() {
                    if e.message == Some(m) && e.nth == nth {
                        reached[i] = true;
                        check(&sys, e, &format!("at message {m:02X} (call {nth}, frame {})", sys.frame()), &mut out)?;
                    }
                }
            }
            sys.step();
        }
        if std::env::var("COLD_ASCII").ok().and_then(|v| v.parse::<u64>().ok()) == Some(sys.frame()) {
            // A look at the screen while a test is written: two pixels a character (pen 0 blank to 4 dark), two rows a line.
            sys.render();
            let fb = sys.framebuffer();
            for y in (0..160).step_by(2) {
                let line: String = (0..200).step_by(2).map(|x| [' ', '.', 'o', 'O', '#'][usize::from(fb[y * 200 + x].min(4))]).collect();
                println!("{line}");
            }
        }
        for e in c.after.iter().filter(|e| e.frame == sys.frame()) {
            check(&sys, e, &format!("at frame {}", e.frame), &mut out)?;
        }
    }
    if let Some([lo, hi]) = c.restart_cycles {
        match restarted {
            Some(r) if (lo..=hi).contains(&r) => {}
            Some(r) => out.push(format!("the tick restart came at cycle {r}, outside {lo}-{hi}")),
            None => out.push("the tick restart never came".into()),
        }
    }
    if let Some(r) = restarted {
        println!("     {}: tick restart at cycle {r}", c.name);
    }
    for (e, _) in c.at_message.iter().zip(&reached).filter(|(_, r)| !**r) {
        out.push(format!("call {} with message {:02X} never came", e.nth, e.message.unwrap_or(0)));
    }
    if !c.at_message.is_empty() {
        let list: Vec<String> = calls.iter().map(|(m, f)| format!("{m:02X}@{f}")).collect();
        println!("     {}: messages {}", c.name, list.join(" "));
    }
    match init {
        None => out.push("the power-on init never came".into()),
        Some((frame, cycles)) => {
            if c.init_not_before.is_some_and(|m| frame < m) {
                out.push(format!("the init came at frame {frame}, before {}", c.init_not_before.unwrap()));
            }
            if c.init_not_after.is_some_and(|m| frame > m) {
                out.push(format!("the init came at frame {frame}, after {}", c.init_not_after.unwrap()));
            }
            if let Some([lo, hi]) = c.init_cycles
                && !(lo..=hi).contains(&cycles)
            {
                out.push(format!("the init came at cycle {cycles}, outside {lo}-{hi}"));
            }
            println!("     {}: init at frame {frame}, cycle {cycles}", c.name);
        }
    }
    Ok(out)
}

pub fn cmd_cold(args: &[String]) -> Result<bool, String> {
    let path = build::root().join("tests").join("cold.toml");
    let text = std::fs::read_to_string(&path).map_err(|e| format!("tests/cold.toml: {e}"))?;
    let file: File = toml::from_str(&text).map_err(|e| format!("tests/cold.toml: {e}"))?;
    let img = build::bios()?;
    let bios = Bios::from_bytes(&img.internal, &img.kernel).map_err(|e| format!("{e:?}"))?;
    let cart = build::probe_cart()?;
    let restart = img
        .symbols
        .iter()
        .find(|(n, s)| n == "boot_irq.now" && s.label)
        .map(|(_, s)| s.value as u16)
        .ok_or("no `boot_irq.now` symbol")?;
    if let Some(n) = args.iter().find(|n| !file.cases.iter().any(|c| &c.name == *n)) {
        return Err(format!("no case named `{n}`"));
    }
    let (mut pass, mut fail) = (0, 0);
    for c in file.cases.iter().filter(|c| args.is_empty() || args.contains(&c.name)) {
        let diffs = run_case(&bios, &cart, restart, c)?;
        if diffs.is_empty() {
            println!("ok   {}", c.name);
            pass += 1;
        } else {
            println!("FAIL {}", c.name);
            for d in diffs {
                println!("     {d}");
            }
            fail += 1;
        }
    }
    println!("{pass} passed, {fail} failed");
    Ok(fail == 0)
}
