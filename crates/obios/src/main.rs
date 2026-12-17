//! obios: builds the open BIOS and checks it against the console's BIOS, as a black box.
//!
//!   obios build                 write out/bios/open-internal.bin, open-kernel.bin, bios.sym
//!   obios record [PROBE...]     run probes under the console's BIOS (its dumps, found as the
//!                               emulator finds them), write conformance/PROBE.toml
//!   obios conform [--cycles PCT] [PROBE...]
//!                               run probes under the open BIOS and compare with
//!                               conformance/PROBE.toml; exit 1 on a difference. --cycles also
//!                               prints the cases whose cycles are off by more than PCT percent
//!   obios show PROBE            run a probe under the open BIOS and print the results
//!   obios check [PROBE...]      run the open BIOS's own ext-* probes against the
//!                               expectations written in them; exit 1 on a difference
//!   obios cold [CASE...]        power on with extended RAM prepared and keys pressed (cold.rs;
//!                               tests/cold.toml); exit 1 on a difference
//!   obios music FILE -o OUT.bin  compile a score (assets/music/README.md) into the binary a game
//!                               includes for the mixer, services 8A-8D (music.rs `binary`)
//!   obios framediff REF OTHER   where two frame dumps part (framediff.rs; tools/noise-floor.sh)
//!   obios saves get|put FILE --port DEV
//!                               Saved games over the link, the PC's end (saves.rs)
//!   obios saves test            the same against the open BIOS in the emulator, and two
//!                               consoles together; exit 1 on a failure
//!
//! With no PROBE, every probes/*.toml but probe.s's own. Probes run in parallel, one thread per
//! core (OBIOS_JOBS=N for N), from one boot of the BIOS (kept in target/obios-boot.state for the
//! open BIOS); their output is in the same order as before.

mod art;
mod build;
mod cold;
mod font;
mod framediff;
mod music;
mod port;
mod probe;
mod saves;
mod sound;

use std::path::PathBuf;
use std::process::ExitCode;

use gc_core::Bios;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let result = match args.first().map(String::as_str) {
        Some("build") => cmd_build().map(|()| true),
        Some("record") => cmd_record(&args[1..]).map(|()| true),
        Some("conform") => cmd_conform(&args[1..]),
        Some("show") => cmd_show(&args[1..]).map(|()| true),
        Some("check") => cmd_check(&args[1..]),
        Some("cold") => cold::cmd_cold(&args[1..]),
        Some("cycles") => cmd_cycles(&args[1..]),
        Some("port") => port::cmd_port(&args[1..]),
        Some("music") => cmd_music(&args[1..]).map(|()| true),
        Some("framediff") => framediff::cmd_framediff(&args[1..]),
        Some("saves") => saves::cmd_saves(&args[1..]),
        _ => Err("usage: obios build | record [PROBE...] | conform [--cycles PCT] [PROBE...] | check [PROBE...] | cold [CASE...] | cycles [--over PCT] [PROBE...] | port [--write] [SCENARIO...] | music FILE -o OUT.bin | show PROBE | framediff REF OTHER [--from N] [--shift D] [--exact] [--skip K] | saves get|put FILE --port DEV | saves test".into()),
    };
    match result {
        Ok(true) => ExitCode::SUCCESS,
        Ok(false) => ExitCode::FAILURE,
        Err(e) => {
            eprintln!("obios: {e}");
            ExitCode::from(2)
        }
    }
}

pub fn out_dir() -> PathBuf {
    build::root().join("out").join("bios")
}

fn cmd_build() -> Result<(), String> {
    let img = build::bios()?;
    let dir = out_dir();
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let w = |name: &str, data: &[u8]| std::fs::write(dir.join(name), data).map_err(|e| format!("{name}: {e}"));
    w("open-internal.bin", &img.internal)?;
    w("open-kernel.bin", &img.kernel)?;
    let mut sym = String::new();
    for (name, s) in img.symbols.iter().filter(|(_, s)| s.label) {
        let bank = s.bank.map_or("--".to_owned(), |b| format!("{b:02X}"));
        sym.push_str(&format!("{bank}:{:04X} {name}\n", s.value));
    }
    w("bios.sym", sym.as_bytes())?;
    let used = img.kernel.iter().filter(|&&b| b != 0xFF).count();
    println!("built {} (kernel: about {used} bytes used)", dir.display());
    Ok(())
}

/// `obios music FILE -o OUT.bin`: a score into the mixer's tune binary.
fn cmd_music(args: &[String]) -> Result<(), String> {
    let usage = "usage: obios music FILE -o OUT.bin";
    let (file, out) = match args {
        [file, flag, out] if flag == "-o" => (file, out),
        _ => return Err(usage.into()),
    };
    let text = std::fs::read_to_string(file).map_err(|e| format!("{file}: {e}"))?;
    let bin = music::binary(&music::parse(file, &text)?)?;
    std::fs::write(out, &bin).map_err(|e| format!("{out}: {e}"))?;
    println!("wrote {out} ({} bytes)", bin.len());
    Ok(())
}

fn open_bios() -> Result<Bios, String> {
    let img = build::bios()?;
    Bios::from_bytes(&img.internal, &img.kernel).map_err(|e| format!("{e:?}"))
}

fn console_bios() -> Result<Bios, String> {
    let dir = std::env::var_os("GC_ROM_DIR")
        .map(PathBuf::from)
        .or_else(gc_core::bios::default_rom_dir)
        .or_else(|| Some(build::root().join("..").join("Game.com Recomp").join("Roms")))
        .filter(|d| d.is_dir())
        .ok_or("no ROM folder: set GC_ROM_DIR")?;
    Bios::find_in_dir(&dir).map_err(|e| format!("the console's BIOS in {}: {e:?}", dir.display()))
}

/// Probes of the open BIOS's own services (85 and up) are named `ext-*`: `obios check` runs
/// them against the expectations they carry; `record` and `conform` leave them out.
fn is_ext(name: &str) -> bool {
    name.starts_with("ext-")
}

fn probe_names(args: &[String]) -> Result<Vec<String>, String> {
    Ok(all_probes(args)?.into_iter().filter(|n| !args.is_empty() || !is_ext(n)).collect())
}

fn all_probes(args: &[String]) -> Result<Vec<String>, String> {
    if !args.is_empty() {
        return Ok(args.to_vec());
    }
    let dir = build::root().join("probes");
    let mut v: Vec<String> = std::fs::read_dir(&dir)
        .map_err(|e| e.to_string())?
        .filter_map(|e| e.ok())
        .filter_map(|e| {
            let p = e.path();
            (p.extension()? == "toml").then(|| p.file_stem().map(|s| s.to_string_lossy().into_owned()))?
        })
        .collect();
    v.sort();
    Ok(v)
}

fn load_def(name: &str) -> Result<probe::Def, String> {
    let path = build::root().join("probes").join(format!("{name}.toml"));
    let text = std::fs::read_to_string(&path).map_err(|e| format!("{}: {e}", path.display()))?;
    toml::from_str(&text).map_err(|e| format!("probes/{name}.toml: {e}"))
}

fn results_path(name: &str) -> PathBuf {
    build::root().join("conformance").join(format!("{name}.toml"))
}

/// Run `f` on each item on a thread per core (`OBIOS_JOBS` sets how many), and return the
/// results in the items' order, so output stays in the same order as a run on one thread.
fn par_map<T: Sync, R: Send>(items: &[T], f: impl Fn(&T) -> R + Sync) -> Vec<R> {
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::Mutex;
    let jobs = std::env::var("OBIOS_JOBS")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or_else(|| std::thread::available_parallelism().map_or(1, |n| n.get()))
        .clamp(1, items.len().max(1));
    let next = AtomicUsize::new(0);
    let out: Mutex<Vec<Option<R>>> = Mutex::new((0..items.len()).map(|_| None).collect());
    std::thread::scope(|s| {
        for _ in 0..jobs {
            s.spawn(|| loop {
                let i = next.fetch_add(1, Ordering::Relaxed);
                let Some(item) = items.get(i) else { break };
                let r = f(item);
                out.lock().unwrap()[i] = Some(r);
            });
        }
    });
    out.into_inner().unwrap().into_iter().map(|r| r.expect("every item ran")).collect()
}

/// The open BIOS, the probe cart and the state the probes start from, built once per run. The
/// booted state is kept in `target/obios-boot.state` between runs (probe::cached_boot_state).
struct Open {
    bios: Bios,
    cart: build::Probe,
    state: Vec<u8>,
}

fn open_setup() -> Result<Open, String> {
    let (bios, cart) = (open_bios()?, build::probe_cart()?);
    let dir = build::root().join("target");
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let state = probe::cached_boot_state(&bios, &cart, &dir.join("obios-boot.state"))?;
    Ok(Open { bios, cart, state })
}

/// One probe run under the open BIOS, with its recorded results (None: not recorded yet).
struct Ran {
    name: String,
    def: probe::Def,
    want: Option<probe::Results>,
    /// None when the probe was not run (`recorded` and no results).
    got: Option<probe::Results>,
}

/// Run `names` under the open BIOS in parallel. `recorded`: also read conformance/NAME.toml.
fn run_open(names: &[String], recorded: bool) -> Result<Vec<Ran>, String> {
    let o = open_setup()?;
    par_map(names, |name| {
        let def = load_def(name)?;
        let want = match (recorded, std::fs::read_to_string(results_path(name))) {
            (true, Ok(text)) => Some(toml::from_str(&text).map_err(|e| format!("conformance/{name}.toml: {e}"))?),
            // Not recorded yet: not run, so a probe still being written can't stop the others.
            (true, Err(_)) => return Ok(Ran { name: name.clone(), def, want: None, got: None }),
            _ => None,
        };
        let got = Some(probe::run(name, &def, &o.bios, &o.cart, &o.state)?);
        Ok(Ran { name: name.clone(), def, want, got })
    })
    .into_iter()
    .collect()
}

fn cmd_record(args: &[String]) -> Result<(), String> {
    let cart = build::probe_cart()?;
    let bios = console_bios()?;
    // Booted once per run and kept in memory only: no state of the console's BIOS is written.
    let state = probe::boot_state(&bios, &cart)?;
    let names = probe_names(args)?;
    let runs: Vec<(probe::Def, probe::Results)> = par_map(&names, |name| {
        let def = load_def(name)?;
        let res = probe::run(name, &def, &bios, &cart, &state)?;
        Ok((def, res))
    })
    .into_iter()
    .collect::<Result<_, String>>()?;
    for (name, (def, res)) in names.iter().zip(runs) {
        let text = format!(
            "# Service {:02X} under the console's BIOS, run as a black box by `obios record {name}`.\n\
             # Do not edit; record again.\n{}",
            def.service,
            toml::to_string(&res).map_err(|e| e.to_string())?
        );
        std::fs::write(results_path(name), text).map_err(|e| e.to_string())?;
        let back = res.cases.iter().filter(|c| c.returned).count();
        println!("recorded {name}: {} cases, {back} returned", res.cases.len());
    }
    Ok(())
}

/// `conform [--cycles PCT] [PROBE...]`: with `--cycles`, the same run also prints the cycle
/// report `cycles --over PCT` would (after the pass/fail summary); it does not change the exit
/// status.
fn cmd_conform(args: &[String]) -> Result<bool, String> {
    let (over, names) = split_over(args, "--cycles")?;
    let mut ok = true;
    let (mut pass, mut fail) = (0, 0);
    let runs = run_open(&probe_names(&names)?, true)?;
    for r in &runs {
        let name = &r.name;
        let (Some(want), Some(got)) = (&r.want, &r.got) else {
            println!("FAIL {name}: no recorded results (obios record {name})");
            ok = false;
            fail += 1;
            continue;
        };
        let diffs = probe::diff(&r.def, want, got);
        if diffs.is_empty() {
            println!("ok   {name} ({} cases)", want.cases.len());
            pass += 1;
        } else {
            ok = false;
            fail += 1;
            println!("FAIL {name}");
            for d in diffs {
                println!("     {d}");
            }
        }
    }
    println!("{pass} passed, {fail} failed");
    if over.is_some() {
        cycle_report(&runs, over);
    }
    Ok(ok)
}

/// `args` without `flag PCT`, and PCT.
fn split_over(args: &[String], flag: &str) -> Result<(Option<f64>, Vec<String>), String> {
    let mut over = None;
    let mut names = Vec::new();
    let mut it = args.iter();
    while let Some(a) = it.next() {
        if a == flag {
            let v = it.next().ok_or(format!("{flag} needs a percentage"))?;
            over = Some(v.parse().map_err(|_| format!("{flag} {v}: not a number"))?);
        } else {
            names.push(a.clone());
        }
    }
    Ok((over, names))
}

/// Plan phase 5: every recorded case's call length under the console's BIOS (from
/// `conformance/`) and under ours, with the difference. Prints the cases off by more than
/// `--over` percent (default 0: every case), then the worst per probe. Exit 1 if a case is off
/// by more than `--over` when it is given.
fn cmd_cycles(args: &[String]) -> Result<bool, String> {
    let (over, names) = split_over(args, "--over")?;
    let runs = run_open(&probe_names(&names)?, true)?;
    Ok(cycle_report(&runs, over))
}

/// Print the cycle rows (all, or those off by more than `over` percent) and the count; true if
/// none is off.
fn cycle_report(runs: &[Ran], over: Option<f64>) -> bool {
    let (mut n, mut off) = (0, 0);
    for r in runs {
        let name = &r.name;
        let (Some(want), Some(got)) = (&r.want, &r.got) else {
            println!("{name:<12} no recorded results");
            continue;
        };
        let budget = r.def.cycles_within.map_or("  -".to_owned(), |p| format!("{p:3.0}"));
        for w in &want.cases {
            let Some(g) = got.cases.iter().find(|g| g.name == w.name) else {
                println!("{name:<12} case {} recorded but no longer in the probe", w.name);
                continue;
            };
            let (a, b) = (w.cycles as f64, g.cycles as f64);
            let pct = if a == 0.0 { 0.0 } else { 100.0 * (b - a) / a };
            n += 1;
            let flag = over.is_some_and(|o| pct.abs() > o);
            if flag {
                off += 1;
            }
            if over.is_none() || flag {
                println!("{name:<12} {budget}%  {:>9} {:>9}  {pct:+6.1}%  {}", w.cycles, g.cycles, w.name);
            }
        }
        for g in got.cases.iter().filter(|g| !want.cases.iter().any(|w| w.name == g.name)) {
            println!("{name:<12} case {} not recorded", g.name);
        }
    }
    match over {
        Some(o) => println!("{off} of {n} cases off by more than {o}% (console, ours)"),
        None => println!("{n} cases (budget, console, ours, difference)"),
    }
    over.is_none() || off == 0
}

fn cmd_show(args: &[String]) -> Result<(), String> {
    let [name] = args else { return Err("usage: obios show PROBE".into()) };
    let r = run_open(std::slice::from_ref(name), false)?.remove(0);
    let got = r.got.expect("run_open runs every probe when not `recorded`");
    print!("{}", toml::to_string(&got).map_err(|e| e.to_string())?);
    Ok(())
}

fn cmd_check(args: &[String]) -> Result<bool, String> {
    if let Some(n) = args.iter().find(|n| !is_ext(n)) {
        return Err(format!("{n}: `check` runs only the open BIOS's own probes (ext-*)"));
    }
    let names: Vec<String> = all_probes(args)?.into_iter().filter(|n| is_ext(n)).collect();
    let (mut pass, mut fail) = (0, 0);
    for r in run_open(&names, false)? {
        let got = r.got.expect("run_open runs every probe when not `recorded`");
        let diffs = probe::check(&r.def, &got);
        if diffs.is_empty() {
            println!("ok   {} ({} cases)", r.name, r.def.cases.len());
            pass += 1;
        } else {
            println!("FAIL {}", r.name);
            for d in diffs {
                println!("     {d}");
            }
            fail += 1;
        }
    }
    println!("{pass} passed, {fail} failed");
    Ok(fail == 0)
}
