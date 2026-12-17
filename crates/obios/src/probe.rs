//! Conformance probes: run one service with a list of argument sets under a BIOS, as a black
//! box, and record what a cart can see afterwards. `probes/<name>.toml` defines a probe;
//! `conformance/<name>.toml` holds its results under the console's BIOS, cleaned: registers,
//! flags, the hardware registers it changed, the cart-visible RAM it changed, and a hash and
//! bounds of the VRAM it changed (never the VRAM bytes, which could be the console's art).

use std::collections::BTreeMap;

use gc_core::bus::BankSource;
use gc_core::{Bios, Cart, StopReason, System};
use serde::{Deserialize, Serialize};

use crate::build::Probe;

/// A probe definition, `probes/<name>.toml`.
#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Def {
    pub service: u8,
    /// What the probe covers (for people; not used).
    #[serde(default)]
    #[allow(dead_code)]
    pub note: String,
    /// Kernel RAM ranges (`"0130-014F"`) a cart can see, compared like cart RAM.
    #[serde(default)]
    pub watch: Vec<String>,
    /// Register-file ranges (`"38-40"`: offsets in the CPU's register RAM, as `PS0` selects a
    /// bank) a cart can see, such as the sample player's bank `38` (spec 6, Sound). Cleared
    /// before each case and recorded with the RAM under `R` and the offset (`"R038"`); a case's
    /// `ram` writes them the same way.
    #[serde(default)]
    pub watch_regfile: Vec<String>,
    /// Hardware registers (hex ranges, `"40-4D"`) whose values after the case (and its
    /// `frames_after`) are kept in the results as `io_after`, for `expect_io`.
    #[serde(default)]
    pub watch_io: Vec<String>,
    /// `exact` (default): the VRAM must end up the same. `shape`: the same bytes changed, any
    /// values (text in another font). `ignore`.
    #[serde(default)]
    pub vram: Option<String>,
    /// Registers (`r0`-`r15`) whose value after the call the spec leaves undefined.
    #[serde(default)]
    pub ignore_regs: Vec<String>,
    /// Hardware registers (hex, `"3C"`) not compared.
    #[serde(default)]
    pub ignore_io: Vec<String>,
    /// Don't compare carry (the spec leaves it undefined).
    #[serde(default)]
    pub ignore_carry: bool,
    /// Compare the zero flag (most services leave it undefined, so it is off by default).
    #[serde(default)]
    pub compare_zero: bool,
    /// Compare the call's cycle count within this many percent (default: not compared).
    #[serde(default)]
    pub cycles_within: Option<f64>,
    #[serde(rename = "case")]
    pub cases: Vec<CaseDef>,
}

/// A setup call: a service and its registers, as a case gives them.
#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SetupCall {
    pub service: u8,
    #[serde(default)]
    pub regs: BTreeMap<String, u16>,
    /// RAM to write just before this call, as a case's `ram`.
    #[serde(default)]
    pub ram: BTreeMap<String, Vec<u8>>,
    /// Give up after this many frames (default 300).
    #[serde(default)]
    pub timeout_frames: Option<u32>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CaseDef {
    pub name: String,
    /// `r0`-`r15` and `rr0`-`rr14`.
    #[serde(default)]
    pub regs: BTreeMap<String, u16>,
    /// RAM to write before the call: address (hex) to a list of bytes.
    #[serde(default)]
    pub ram: BTreeMap<String, Vec<u8>>,
    /// Buttons held during the call (gc_core::button bits).
    #[serde(default)]
    pub buttons: u16,
    /// Service calls made first, in order, each through the gate as the case's own call is, to
    /// set up state another service leaves (a sample playing: `33`, then `34`). They run after
    /// the memory is cleared and before the case's `ram` is written.
    #[serde(default)]
    pub setup: Vec<SetupCall>,
    /// Frames to run before the call (after the writes), with the buttons held.
    #[serde(default)]
    pub frames_before: u32,
    /// Machine cycles to run after `frames_before`, while the probe waits, before the call: moves
    /// the call's start against the tick (in steps of the probe's wait loop).
    #[serde(default)]
    pub cycles_before: u64,
    /// Frames to run after the call returns before the hardware registers and memory are read
    /// (registers, flags, SP, PS0, MMU and cycles are still taken at the return): for
    /// services whose work runs later in interrupts, such as `84`.
    #[serde(default)]
    pub frames_after: u32,
    /// Give up after this many frames (default 300).
    #[serde(default)]
    pub timeout_frames: Option<u32>,
    /// For the open BIOS's own services (`obios check`): registers (`r0`-`r15`, `rr0`-`rr14`)
    /// expected after the call.
    #[serde(default)]
    pub expect: BTreeMap<String, u16>,
    /// Expected carry after the call.
    #[serde(default)]
    pub expect_carry: Option<bool>,
    /// Expected changes to watched RAM, as `obios show` lists them: address (hex) to bytes.
    /// When given, no other watched RAM may change.
    #[serde(default)]
    pub expect_ram: Option<BTreeMap<String, Vec<u8>>>,
    /// For the open BIOS's own services: values the `watch_io` registers hold after the case,
    /// address (hex) to byte.
    #[serde(default)]
    pub expect_io: Option<BTreeMap<String, u8>>,
    /// Expected SP, PS0 and MMU1-4 after the call, written as `obios show` prints them. When
    /// left out, the values every console service that keeps them gives the probe cart
    /// (`RETURN_SP`, `RETURN_PS0`, `RETURN_MMU`).
    #[serde(default)]
    pub expect_sp: Option<String>,
    #[serde(default)]
    pub expect_ps0: Option<String>,
    #[serde(default)]
    pub expect_mmu: Option<String>,
    /// For the open BIOS's own services: the changed VRAM area per page, as `obios show` prints
    /// it (`"page 0: x0,y0-x1,y1"`), and the CRC of each page's changed bytes (`"CRC0 CRC1"`).
    /// With neither, VRAM is not looked at. The CRC of a 1D draw of the same rectangle gives the
    /// expected value for a clipped sprite (probes/ext-8e.toml).
    #[serde(default)]
    pub expect_vram_area: Option<Vec<String>>,
    #[serde(default)]
    pub expect_vram_crc: Option<String>,
}

/// What the probe cart sees after a service that keeps SP, PS0 and the banks: the values in
/// nearly every result under the console's BIOS (`conformance/`).
const RETURN_SP: &str = "03FD";
const RETURN_PS0: &str = "00";
const RETURN_MMU: &str = "02 20 00 03";

/// Check the open BIOS's results against the expectations written in the probe itself.
pub fn check(def: &Def, got: &Results) -> Vec<String> {
    let mut out = Vec::new();
    for c in &def.cases {
        let Some(g) = got.cases.iter().find(|g| g.name == c.name) else {
            out.push(format!("{}: not run", c.name));
            continue;
        };
        if !g.returned {
            out.push(format!("{}: did not return", c.name));
            continue;
        }
        // Every register keeps its value going in (the A0-AF fill or the case's), except the
        // outputs `expect` lists (docs/extensions.md: every other register is kept).
        let mut want: [u8; 16] = std::array::from_fn(|n| 0xA0 + n as u8);
        let mut bad = false;
        for (r, &v) in c.regs.iter().chain(&c.expect) {
            if let Err(e) = set_reg(&mut want, r, v) {
                out.push(format!("{}: {e}", c.name));
                bad = true;
            }
        }
        if bad {
            continue;
        }
        let regs: Vec<&str> = g.regs.split(' ').collect();
        for (i, &w) in want.iter().enumerate() {
            if def.ignore_regs.iter().any(|r| r == &format!("r{i}")) {
                continue; // undefined after the call (`ignore_regs`), as `conform` treats it
            }
            let w = format!("{w:02X}");
            if regs.get(i) != Some(&w.as_str()) {
                out.push(format!("{}: r{i}: expected {w}, got {:?}", c.name, regs.get(i)));
            }
        }
        if let Some(carry) = c.expect_carry {
            if carry != g.carry {
                out.push(format!("{}: carry: expected {carry}, got {}", c.name, g.carry));
            }
        }
        let state = [
            ("SP", c.expect_sp.as_deref().unwrap_or(RETURN_SP), &g.sp),
            ("PS0", c.expect_ps0.as_deref().unwrap_or(RETURN_PS0), &g.ps0),
            ("MMU1-4", c.expect_mmu.as_deref().unwrap_or(RETURN_MMU), &g.mmu),
        ];
        for (field, want, got) in state {
            if !want.eq_ignore_ascii_case(got) {
                out.push(format!("{}: {field}: expected {want}, got {got}", c.name));
            }
        }
        if let Some(area) = &c.expect_vram_area {
            if area != &g.vram_area {
                out.push(format!("{}: vram area: expected {area:?}, got {:?}", c.name, g.vram_area));
            }
        }
        if let Some(crc) = &c.expect_vram_crc {
            if !crc.eq_ignore_ascii_case(&g.vram_crc) {
                out.push(format!("{}: vram crc: expected {crc}, got {}", c.name, g.vram_crc));
            }
        }
        if let Some(io) = &c.expect_io {
            for (a, &v) in io {
                let key = a.to_uppercase();
                if g.io_after.get(&key).map(String::as_str) != Some(format!("{v:02X}").as_str()) {
                    out.push(format!("{}: io {key}: expected {v:02X}, got {:?}", c.name, g.io_after.get(&key)));
                }
            }
        }
        if let Some(ram) = &c.expect_ram {
            let want: BTreeMap<String, String> = ram.iter().map(|(a, b)| (a.to_uppercase(), hex(b))).collect();
            if want != g.ram {
                out.push(format!("{}: ram: expected {want:?}, got {:?}", c.name, g.ram));
            }
        }
    }
    out
}

/// What a cart sees after one call.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Outcome {
    pub name: String,
    /// The call returned to the probe.
    pub returned: bool,
    /// Machine cycles from the call to its return.
    pub cycles: u64,
    /// r0-r15 after the call.
    pub regs: String,
    pub carry: bool,
    pub zero: bool,
    pub ps0: String,
    pub sp: String,
    /// MMU1-MMU4.
    pub mmu: String,
    /// Hardware registers that changed: register (hex) to value.
    #[serde(default)]
    pub io: BTreeMap<String, String>,
    /// The `watch_io` registers after the case: register (hex) to value.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub io_after: BTreeMap<String, String>,
    /// Cart-visible RAM that changed: address (hex) to the bytes from there.
    #[serde(default)]
    pub ram: BTreeMap<String, String>,
    /// VRAM: bytes changed, the changed area per page as `x0,y0-x1,y1` in pixels, and a CRC
    /// of each page's changed bytes (offset and new value).
    pub vram_changed: u32,
    #[serde(default)]
    pub vram_area: Vec<String>,
    pub vram_crc: String,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct Results {
    pub probe: String,
    pub service: String,
    #[serde(rename = "case")]
    pub cases: Vec<Outcome>,
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02X}")).collect::<Vec<_>>().join(" ")
}

fn parse_range(s: &str) -> Result<(u16, u16), String> {
    let (a, b) = s.split_once('-').unwrap_or((s, s));
    let p = |x: &str| u16::from_str_radix(x.trim(), 16).map_err(|_| format!("bad address `{x}`"));
    let (a, b) = (p(a)?, p(b)?);
    if a > b {
        return Err(format!("range `{s}` runs backwards"));
    }
    Ok((a, b))
}

/// Io registers that move on their own (requests, ports read as inputs, UART status, the
/// timers' counts, the watchdog), or that the probe records elsewhere (SP, PS0, PS1, MMU).
const VOLATILE_IO: &[u16] = &[0x12, 0x13, 0x14, 0x15, 0x16, 0x1C, 0x1D, 0x1E, 0x1F, 0x25, 0x26, 0x27, 0x28, 0x2C, 0x2D, 0x51, 0x53, 0x5E];

/// Boot `bios` with the probe cart and run to the probe's wait loop.
pub fn boot(bios: Bios, probe: &Probe) -> Result<System, String> {
    let mut sys = System::new(bios);
    sys.insert_cart(0, Cart::from_bytes(&probe.rom).map_err(|e| format!("{e:?}"))?);
    sys.set_breakpoints(vec![probe.wait]);
    // Under the console's BIOS the cart is started from the menu: tap its icon until the
    // probe runs. The open BIOS starts it at once.
    for frame in 0..3000u32 {
        if (700..730).contains(&frame) || (1400..1430).contains(&frame) {
            sys.input_mut().set_stylus_pixel(30, 40);
        } else {
            sys.input_mut().stylus = None;
        }
        if let StopReason::Breakpoint(_) = sys.run_frame() {
            if in_cart(&sys) {
                sys.input_mut().stylus = None;
                return Ok(sys);
            }
            sys.step();
        }
    }
    Err("the probe cart never started".into())
}

fn in_cart(sys: &System) -> bool {
    matches!(sys.bus().banks()[1].source, BankSource::Cart(0))
}

/// Run until the PC reaches `at` in the probe's code, or the frame limit.
fn run_to(sys: &mut System, at: u16, frames: u32) -> bool {
    sys.set_breakpoints(vec![at]);
    let end = sys.frame() + u64::from(frames);
    while sys.frame() < end {
        match sys.run_frame() {
            StopReason::Breakpoint(pc) if pc == at && in_cart(sys) => return true,
            StopReason::Breakpoint(_) => {
                sys.step();
            }
            _ => {}
        }
    }
    false
}

/// Write a case's or a setup call's `ram`: addresses in hex, or `R` and a register-file offset.
fn write_ram(sys: &mut System, ram: &BTreeMap<String, Vec<u8>>, rf_size: u16) -> Result<(), String> {
    for (addr, bytes) in ram {
        if let Some(off) = addr.strip_prefix(['R', 'r']) {
            let a = u16::from_str_radix(off, 16).map_err(|_| format!("bad offset `{addr}`"))?;
            if usize::from(a) + bytes.len() > usize::from(rf_size) {
                return Err(format!("`{addr}` runs past the register file"));
            }
            for (i, &b) in bytes.iter().enumerate() {
                set_regfile(sys, a + i as u16, b);
            }
            continue;
        }
        let a = u16::from_str_radix(addr, 16).map_err(|_| format!("bad address `{addr}`"))?;
        for (i, &b) in bytes.iter().enumerate() {
            sys.poke(a.wrapping_add(i as u16), b);
        }
    }
    Ok(())
}

/// Write a call's registers (those not given hold A0-AF, so a clobbered one shows) and its
/// service number where the probe cart reads them.
fn load_call(sys: &mut System, service: u8, given: &BTreeMap<String, u16>) -> Result<(), String> {
    let mut regs: [u8; 16] = std::array::from_fn(|n| 0xA0 + n as u8);
    for (r, &v) in given {
        set_reg(&mut regs, r, v)?;
    }
    for (i, &b) in regs.iter().enumerate() {
        sys.poke(0xE010 + i as u16, b);
    }
    sys.poke(0xE002, service);
    Ok(())
}

fn set_reg(regs: &mut [u8; 16], name: &str, v: u16) -> Result<(), String> {
    let bad = || format!("bad register `{name}`");
    if let Some(n) = name.strip_prefix("rr") {
        let n: usize = n.parse().map_err(|_| bad())?;
        if n > 14 || n % 2 == 1 {
            return Err(bad());
        }
        regs[n] = (v >> 8) as u8;
        regs[n + 1] = v as u8;
    } else if let Some(n) = name.strip_prefix('r') {
        let n: usize = n.parse().map_err(|_| bad())?;
        if n > 15 || v > 0xFF {
            return Err(bad());
        }
        regs[n] = v as u8;
    } else {
        return Err(bad());
    }
    Ok(())
}

/// Cart-visible memory, as one flat list of (address, byte).
fn visible(sys: &System, watch: &[(u16, u16)]) -> Vec<(u16, u8)> {
    let mut v = Vec::new();
    for &(a, b) in watch {
        for addr in a..=b {
            v.push((addr, sys.peek(addr)));
        }
    }
    // The cart's RAM (E000-F7FF, but the probe's own block), and the save records with
    // their scratch (FC20-FEDF). The rest of battery RAM is the BIOS's own; a probe names any part of it
    // that carts see in `watch`.
    let ext = sys.bus().ext_ram();
    for (i, &b) in ext.iter().enumerate() {
        let addr = 0xE000 + i as u16;
        if (0xE100..0xF800).contains(&addr) || (0xFC20..0xFEE0).contains(&addr) {
            v.push((addr, b));
        }
    }
    v
}

/// Write register-file byte `off` as the CPU would: select its bank in PS0, write the
/// register, and put PS0 back.
fn set_regfile(sys: &mut System, off: u16, v: u8) {
    let ps0 = sys.peek(0x1E);
    let base = if off >= 0xF8 { 0xF8 } else { off & 0xF8 };
    sys.poke(0x1E, base as u8);
    sys.poke(off - base, v);
    sys.poke(0x1E, ps0);
}

/// The register-file bytes the probe watches, as (offset, byte).
fn visible_regfile(sys: &System, watch: &[(u16, u16)]) -> Vec<(u16, u8)> {
    let file = &sys.cpu().reg_ram;
    let mut v = Vec::new();
    for &(a, b) in watch {
        for i in a..=b {
            v.push((i, file.get(usize::from(i)).copied().unwrap_or(0)));
        }
    }
    v
}

fn runs(changes: &[(u16, u8)]) -> BTreeMap<String, String> {
    runs_named(changes, "")
}

fn runs_named(changes: &[(u16, u8)], prefix: &str) -> BTreeMap<String, String> {
    let mut out = BTreeMap::new();
    let mut i = 0;
    while i < changes.len() {
        let start = changes[i].0;
        let mut bytes = vec![changes[i].1];
        while i + 1 < changes.len() && Some(changes[i + 1].0) == changes[i].0.checked_add(1) {
            i += 1;
            bytes.push(changes[i].1);
        }
        let key = if prefix.is_empty() { format!("{start:04X}") } else { format!("{prefix}{start:03X}") };
        out.insert(key, hex(&bytes));
        i += 1;
    }
    out
}

/// Boot `bios` with the probe cart and save the state every case of every probe starts from.
/// Booting is most of a probe's time (the BIOS's launch runs about as long as the console's),
/// so a run of many probes boots once and starts each probe from this state.
pub fn boot_state(bios: &Bios, probe: &Probe) -> Result<Vec<u8>, String> {
    Ok(boot(bios.clone(), probe)?.save_state())
}

/// A machine with `bios` and the probe cart, in the state `boot_state` saved. Fails if the
/// state was saved with another BIOS or probe cart (gc-core checks both).
fn start(bios: &Bios, probe: &Probe, state: &[u8]) -> Result<System, String> {
    let mut sys = System::new(bios.clone());
    sys.insert_cart(0, Cart::from_bytes(&probe.rom).map_err(|e| format!("{e:?}"))?);
    sys.load_state(state).map_err(|e| format!("{e:?}"))?;
    Ok(sys)
}

/// `boot_state`, kept between runs in `path`. The file is used only if gc-core accepts it for
/// this BIOS and probe cart and it was written by this build of obios (a new emulator could boot
/// differently); otherwise the BIOS is booted and the file written again.
pub fn cached_boot_state(bios: &Bios, probe: &Probe, path: &std::path::Path) -> Result<Vec<u8>, String> {
    let stamp = std::env::current_exe()
        .and_then(std::fs::metadata)
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map_or(0, |d| d.as_nanos() as u64)
        .to_le_bytes();
    if let Ok(file) = std::fs::read(path)
        && let Some(state) = file.strip_prefix(&stamp[..])
        && stamp != [0; 8]
        && start(bios, probe, state).is_ok()
    {
        return Ok(state.to_vec());
    }
    let state = boot_state(bios, probe)?;
    // Written whole and renamed, so a run alongside never reads half a file.
    let tmp = path.with_extension(format!("tmp{}", std::process::id()));
    let mut file = stamp.to_vec();
    file.extend_from_slice(&state);
    if std::fs::write(&tmp, &file).is_err() || std::fs::rename(&tmp, path).is_err() {
        let _ = std::fs::remove_file(&tmp);
    }
    Ok(state)
}

/// Run a probe's cases under `bios`, each from `state` (`boot_state`).
pub fn run(name: &str, def: &Def, bios: &Bios, probe: &Probe, state: &[u8]) -> Result<Results, String> {
    let watch = def.watch.iter().map(|s| parse_range(s)).collect::<Result<Vec<_>, _>>()?;
    let watch_io = def.watch_io.iter().map(|s| parse_range(s)).collect::<Result<Vec<_>, _>>()?;
    let watch_rf = def.watch_regfile.iter().map(|s| parse_range(s)).collect::<Result<Vec<_>, _>>()?;
    let rf_size = gc_core::cpu::REGISTER_RAM_SIZE as u16;
    if watch_rf.iter().any(|&(_, b)| b >= rf_size) {
        return Err(format!("watch_regfile: the register file ends at {:03X}", rf_size - 1));
    }
    let mut sys = start(bios, probe, state)?;
    let mut cases = Vec::new();
    for case in &def.cases {
        sys.load_state(state).map_err(|e| format!("{e:?}"))?;
        sys.set_breakpoints(vec![]);
        // The same memory under either BIOS: the cart's RAM 00, the save records FF and
        // VRAM 00, then the case's own bytes.
        for a in 0xE100..0xF800u16 {
            sys.poke(a, 0);
        }
        for a in 0xFC20..0xFC60u16 {
            sys.poke(a, 0);
        }
        for a in 0xFC60..0xFEE0u16 {
            sys.poke(a, 0xFF);
        }
        for a in 0xA000..0xE000u16 {
            sys.poke(a, 0);
        }
        // The DMA registers, the tone generators' wave RAM (each BIOS's boot leaves its own
        // there) and the kernel RAM the probe watches start the same too.
        for a in 0x34..0x3Eu16 {
            sys.poke(a, if a == 0x3B { 0xE4 } else { 0 });
        }
        for a in 0x60..0x80u16 {
            sys.poke(a, 0);
        }
        for &(a, b) in &watch {
            for addr in a..=b {
                sys.poke(addr, 0);
            }
        }
        for &(a, b) in &watch_rf {
            for i in a..=b {
                set_regfile(&mut sys, i, 0);
            }
        }
        for (n, call) in case.setup.iter().enumerate() {
            write_ram(&mut sys, &call.ram, rf_size)?;
            load_call(&mut sys, call.service, &call.regs)?;
            sys.poke(0xE000, 1);
            if !run_to(&mut sys, probe.post, call.timeout_frames.unwrap_or(300)) {
                return Err(format!("{}: setup call {n} (service {:02X}) never returned", case.name, call.service));
            }
            sys.set_breakpoints(vec![]);
        }
        load_call(&mut sys, def.service, &case.regs)?;
        write_ram(&mut sys, &case.ram, rf_size)?;
        sys.input_mut().buttons = case.buttons;
        for _ in 0..case.frames_before {
            sys.run_frame();
        }
        // A few frames at most: longer waits belong in frames_before, which has a frame count.
        if case.cycles_before > 1_000_000 {
            return Err(format!("{}: cycles_before is over 1,000,000 (use frames_before)", case.name));
        }
        let until = sys.cycles() + case.cycles_before;
        while sys.cycles() < until {
            sys.step();
        }
        sys.poke(0xE000, 1);
        if !run_to(&mut sys, probe.pre, 10) {
            return Err(format!("{}: the probe never reached the call", case.name));
        }
        let before_mem = visible(&sys, &watch);
        let before_rf = visible_regfile(&sys, &watch_rf);
        let before_io: Vec<u8> = (0x10..0x80).map(|a| sys.peek(a)).collect();
        let before_vram = sys.bus().vram().to_vec();
        let start = sys.cycles();
        let returned = run_to(&mut sys, probe.post, case.timeout_frames.unwrap_or(300));
        let cycles = sys.cycles() - start;
        sys.input_mut().buttons = 0;
        let cpu = sys.cpu();
        let regs: Vec<u8> = (0..16).map(|n| cpu.r(n)).collect();
        let ps1 = sys.peek(0x1F);
        let (ps0, sp) = (sys.peek(0x1E), [sys.peek(0x1C), sys.peek(0x1D)]);
        let mmu = [sys.peek(0x25), sys.peek(0x26), sys.peek(0x27), sys.peek(0x28)];
        sys.set_breakpoints(vec![]);
        for _ in 0..case.frames_after {
            sys.run_frame();
        }
        let mut io = BTreeMap::new();
        for (i, a) in (0x10u16..0x80).enumerate() {
            let v = sys.peek(a);
            let ignored = VOLATILE_IO.contains(&a)
                || def.ignore_io.iter().any(|s| u16::from_str_radix(s, 16).ok() == Some(a));
            if v != before_io[i] && !ignored {
                io.insert(format!("{a:02X}"), format!("{v:02X}"));
            }
        }
        let mut io_after = BTreeMap::new();
        for &(a, b) in &watch_io {
            for addr in a..=b {
                io_after.insert(format!("{addr:02X}"), format!("{:02X}", sys.peek(addr)));
            }
        }
        let after_mem = visible(&sys, &watch);
        let changes: Vec<(u16, u8)> =
            before_mem.iter().zip(&after_mem).filter(|(a, b)| a.1 != b.1).map(|(_, b)| *b).collect();
        let after_rf = visible_regfile(&sys, &watch_rf);
        let changes_rf: Vec<(u16, u8)> =
            before_rf.iter().zip(&after_rf).filter(|(a, b)| a.1 != b.1).map(|(_, b)| *b).collect();
        let mut ram = runs(&changes);
        ram.extend(runs_named(&changes_rf, "R"));
        let vram = sys.bus().vram();
        let mut changed = 0;
        let mut area = Vec::new();
        let mut crcs = Vec::new();
        let mut changes_bytes = Vec::new();
        for page in 0..2 {
            let base = page * 0x2000;
            let (mut x0, mut y0, mut x1, mut y1) = (u32::MAX, u32::MAX, 0, 0);
            for i in 0..0x2000 {
                if vram[base + i] != before_vram[base + i] {
                    changed += 1;
                    changes_bytes.extend_from_slice(&[(i >> 8) as u8, i as u8, vram[base + i]]);
                    let (x, y) = ((i / 40) as u32, (i % 40) as u32 * 4);
                    (x0, y0, x1, y1) = (x0.min(x), y0.min(y), x1.max(x), y1.max(y + 3));
                }
            }
            if x0 != u32::MAX {
                area.push(format!("page {page}: {x0},{y0}-{x1},{y1}"));
            }
            crcs.push(format!("{:08X}", gc_core::crc32::crc32(&changes_bytes)));
            changes_bytes.clear();
        }
        cases.push(Outcome {
            name: case.name.clone(),
            returned,
            cycles,
            // Registers the probe ignores are stored as `--`: they may hold the console's
            // internal addresses, which the results must not record.
            regs: regs
                .iter()
                .enumerate()
                .map(|(i, b)| {
                    if def.ignore_regs.iter().any(|r| r == &format!("r{i}")) {
                        "--".to_string()
                    } else {
                        format!("{b:02X}")
                    }
                })
                .collect::<Vec<_>>()
                .join(" "),
            carry: ps1 & 0x80 != 0,
            zero: ps1 & 0x40 != 0,
            ps0: format!("{ps0:02X}"),
            sp: format!("{:02X}{:02X}", sp[0], sp[1]),
            mmu: hex(&mmu),
            io,
            io_after,
            ram,
            vram_changed: changed,
            vram_area: area,
            vram_crc: crcs.join(" "),
        });
    }
    Ok(Results { probe: name.into(), service: format!("{:02X}", def.service), cases })
}

/// The differences between the console's results and ours, one line each.
pub fn diff(def: &Def, want: &Results, got: &Results) -> Vec<String> {
    let mut out = Vec::new();
    let mut ignored = Vec::new();
    for r in &def.ignore_regs {
        match r.strip_prefix('r').and_then(|n| n.parse::<usize>().ok()) {
            Some(n) if n < 16 => ignored.push(n),
            _ => out.push(format!("probe: ignore_regs: `{r}` is not a byte register r0-r15")),
        }
    }
    for a in &def.ignore_io {
        if u16::from_str_radix(a, 16).is_err() {
            out.push(format!("probe: ignore_io: `{a}` is not a hex address"));
        }
    }
    for g in &got.cases {
        if !want.cases.iter().any(|w| w.name == g.name) {
            out.push(format!("{}: no console result (record the probe again)", g.name));
        }
    }
    let vram = def.vram.as_deref().unwrap_or("exact");
    for w in &want.cases {
        let Some(g) = got.cases.iter().find(|g| g.name == w.name) else {
            out.push(format!("{}: not run", w.name));
            continue;
        };
        let mut d = |field: &str, a: &dyn std::fmt::Debug, b: &dyn std::fmt::Debug| {
            out.push(format!("{}: {field}: console {a:?}, open {b:?}", w.name));
        };
        if w.returned != g.returned {
            d("returned", &w.returned, &g.returned);
        }
        let wr: Vec<&str> = w.regs.split(' ').collect();
        let gr: Vec<&str> = g.regs.split(' ').collect();
        for i in 0..16 {
            if !ignored.contains(&i) && wr.get(i) != gr.get(i) {
                d(&format!("r{i}"), &wr.get(i), &gr.get(i));
            }
        }
        if w.carry != g.carry && !def.ignore_carry {
            d("carry", &w.carry, &g.carry);
        }
        if w.zero != g.zero && def.compare_zero {
            d("zero", &w.zero, &g.zero);
        }
        if w.ps0 != g.ps0 {
            d("PS0", &w.ps0, &g.ps0);
        }
        if w.sp != g.sp {
            d("SP", &w.sp, &g.sp);
        }
        if w.mmu != g.mmu {
            d("MMU1-4", &w.mmu, &g.mmu);
        }
        if w.io != g.io {
            d("io", &w.io, &g.io);
        }
        if w.ram != g.ram {
            d("ram", &w.ram, &g.ram);
        }
        match vram {
            "ignore" => {}
            "shape" => {
                if w.vram_area != g.vram_area {
                    d("vram area", &w.vram_area, &g.vram_area);
                }
            }
            _ => {
                if w.vram_crc != g.vram_crc || w.vram_area != g.vram_area {
                    d("vram", &(&w.vram_area, &w.vram_crc), &(&g.vram_area, &g.vram_crc));
                }
            }
        }
        if let Some(pct) = def.cycles_within {
            let (a, b) = (w.cycles as f64, g.cycles as f64);
            if (a - b).abs() > a * pct / 100.0 {
                d("cycles", &w.cycles, &g.cycles);
            }
        }
    }
    out
}
