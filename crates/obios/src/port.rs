//! `obios port [--write] [NAME...]`: the emulator's cart scenarios as scenarios either BIOS can
//! pass, in `tests/scenarios/carts` (plan phase 6).
//!
//! The emulator's scenarios start from fixtures whose cached states were built under the
//! console's BIOS, and pin frame hashes that include the BIOS's own screens, so they cannot pass
//! under ours as they are. A ported scenario boots from power-on instead: the fixture chain is
//! flattened into one script (each fixture's input moved by the frames before it), and only the
//! checks either BIOS can pass are kept (`ram`, `not_blank`, `moving`, `link_sent`; never `hash`
//! or `rgba_hash`). A check left with nothing to assert is dropped; a scenario left with no checks
//! is reported and not written.
//!
//! Left out: the console BIOS's own screens (`bios-*`), colour-pack scenarios, the studio demo,
//! patch definitions and save states from the emulator repo. With no names, scenarios already in
//! `tests/scenarios/carts` are kept as they are. Without `--write` it prints what it would write.

use std::path::{Path, PathBuf};

use toml::Value;

use crate::build;

const KEEP_CHECK: [&str; 4] = ["ram", "not_blank", "moving", "link_sent"];
const TIMED: [&str; 4] = ["press", "tap", "type", "link_send"];
const LISTS: [&str; 3] = ["patches", "no_patches", "cheats"];
const SCALARS: [&str; 5] = ["cart", "cart2", "overclock", "dma_timing", "mame_irq"];

fn emu_tests() -> PathBuf {
    build::root().join("..").join("Game.com Recomp").join("emulator").join("tests")
}

fn out_dir() -> PathBuf {
    build::root().join("tests").join("scenarios").join("carts")
}

fn load(path: &Path) -> Result<toml::Table, String> {
    let text = std::fs::read_to_string(path).map_err(|e| format!("{}: {e}", path.display()))?;
    toml::from_str(&text).map_err(|e| format!("{}: {e}", path.display()))
}

fn strs(t: &toml::Table, k: &str) -> Vec<String> {
    t.get(k).and_then(Value::as_array).map_or(vec![], |a| a.iter().filter_map(|v| v.as_str().map(str::to_owned)).collect())
}

fn shift(entries: Vec<String>, by: i64) -> Result<Vec<String>, String> {
    entries
        .into_iter()
        .map(|e| {
            let (f, rest) = e.split_once(':').ok_or_else(|| format!("{e}: no frame"))?;
            let f: i64 = f.trim().parse().map_err(|_| format!("{e}: bad frame"))?;
            Ok(format!("{}:{rest}", f + by))
        })
        .collect()
}

/// A TOML string: literal where it can be, so the typist's `\n` and `\b` stay as written.
fn q(s: &str) -> String {
    if !s.contains('\'') && !s.contains('\n') {
        format!("'{s}'")
    } else {
        Value::String(s.to_owned()).to_string()
    }
}

fn skip_reason(name: &str, sc: &toml::Table) -> Option<&'static str> {
    if name.starts_with("bios-") {
        Some("the console BIOS's own screens")
    } else if sc.contains_key("colour_pack") {
        Some("a colour pack")
    } else if sc.get("open_bios").and_then(Value::as_bool) == Some(true) {
        Some("the studio demo")
    } else if sc.contains_key("patch_defs") {
        Some("patch definitions from the emulator repo")
    } else if sc.contains_key("load_state") {
        Some("a save state")
    } else {
        None
    }
}

/// One scenario ported, or why not.
fn port(name: &str) -> Result<Result<String, &'static str>, String> {
    let emu = emu_tests();
    let sc = load(&emu.join("scenarios").join(format!("{name}.toml")))?;
    if let Some(why) = skip_reason(name, &sc) {
        return Ok(Err(why));
    }
    let mut chain = vec![];
    let mut fx = sc.get("fixture").and_then(Value::as_str).map(str::to_owned);
    while let Some(n) = fx {
        let f = load(&emu.join("fixtures").join(format!("{n}.toml")))?;
        if f.contains_key("load_state") {
            return Ok(Err("a fixture that loads a save state"));
        }
        fx = f.get("fixture").and_then(Value::as_str).map(str::to_owned);
        chain.push((n, f));
    }
    chain.reverse();
    let mut timed: Vec<Vec<String>> = vec![vec![]; TIMED.len()];
    let mut lists: Vec<Vec<String>> = vec![vec![]; LISTS.len()];
    let mut scalars: Vec<Option<Value>> = vec![None; SCALARS.len()];
    let mut at = 0i64;
    let mut take = |t: &toml::Table, at: i64| -> Result<(), String> {
        for (i, k) in TIMED.iter().enumerate() {
            timed[i].extend(shift(strs(t, k), at)?);
        }
        for (i, k) in LISTS.iter().enumerate() {
            for v in strs(t, k) {
                if !lists[i].contains(&v) {
                    lists[i].push(v);
                }
            }
        }
        for (i, k) in SCALARS.iter().enumerate() {
            if let Some(v) = t.get(*k) {
                scalars[i] = Some(v.clone());
            }
        }
        Ok(())
    };
    for (n, f) in &chain {
        take(f, at)?;
        at += f.get("frames").and_then(Value::as_integer).ok_or_else(|| format!("fixture {n}: no frames"))?;
    }
    take(&sc, at)?;

    let mut checks = vec![];
    for c in sc.get("check").and_then(Value::as_array).into_iter().flatten() {
        let Some(c) = c.as_table() else { continue };
        let kept: Vec<(&str, &Value)> = KEEP_CHECK.iter().filter_map(|k| c.get(*k).map(|v| (*k, v))).collect();
        if !kept.is_empty() {
            let frame = c.get("frame").and_then(Value::as_integer).ok_or("a check with no frame")?;
            checks.push((frame + at, kept));
        }
    }
    if checks.is_empty() {
        return Ok(Err("no check either BIOS can pass (hashes only)"));
    }

    let desc = sc.get("description").and_then(Value::as_str).unwrap_or(name).trim_end();
    let via = if chain.is_empty() {
        String::new()
    } else {
        format!(" Boots from power-on through {}.", chain.iter().map(|(n, _)| n.as_str()).collect::<Vec<_>>().join(", "))
    };
    let mut l = vec![format!(
        "description = {}",
        q(&format!("{desc}{via} Ported from the emulator's scenario {name} (obios port); runs under either BIOS (no hashes)."))
    )];
    for (i, k) in SCALARS.iter().enumerate() {
        if let Some(v) = &scalars[i] {
            l.push(format!("{k} = {}", v.as_str().map_or_else(|| v.to_string(), q)));
        }
    }
    for (i, k) in LISTS.iter().enumerate() {
        if !lists[i].is_empty() {
            l.push(format!("{k} = [{}]", lists[i].iter().map(|s| q(s)).collect::<Vec<_>>().join(", ")));
        }
    }
    if sc.get("modem").and_then(Value::as_bool) == Some(true) {
        l.push("modem = true".into());
    }
    if sc.get("slow").and_then(Value::as_bool) == Some(true) || !chain.is_empty() {
        l.push("slow = true".into());
    }
    if let Some(f) = sc.get("frames").and_then(Value::as_integer) {
        l.push(format!("frames = {}", f + at));
    }
    for (i, k) in TIMED.iter().enumerate() {
        if !timed[i].is_empty() {
            l.push(format!("{k} = [{}]", timed[i].iter().map(|s| q(s)).collect::<Vec<_>>().join(", ")));
        }
    }
    for (frame, kept) in checks {
        l.push(String::new());
        l.push("[[check]]".into());
        l.push(format!("frame = {frame}"));
        for (k, v) in kept {
            let s = match v {
                Value::String(s) => q(s),
                Value::Array(a) => format!("[{}]", a.iter().map(|x| x.as_str().map_or_else(|| x.to_string(), q)).collect::<Vec<_>>().join(", ")),
                other => other.to_string(),
            };
            l.push(format!("{k} = {s}"));
        }
    }
    let text = l.join("\n") + "\n";
    toml::from_str::<toml::Table>(&text).map_err(|e| format!("{name}: ported text does not parse: {e}"))?;
    Ok(Ok(text))
}

pub fn cmd_port(args: &[String]) -> Result<bool, String> {
    let write = args.iter().any(|a| a == "--write");
    let mut names: Vec<String> = args.iter().filter(|a| *a != "--write").cloned().collect();
    let named = !names.is_empty();
    if !named {
        let dir = emu_tests().join("scenarios");
        names = std::fs::read_dir(&dir)
            .map_err(|e| format!("{}: {e}", dir.display()))?
            .filter_map(|e| e.ok())
            .filter_map(|e| e.file_name().to_str().and_then(|n| n.strip_suffix(".toml")).map(str::to_owned))
            .collect();
        names.sort();
    }
    let out = out_dir();
    for name in names {
        let dest = out.join(format!("{name}.toml"));
        if !named && dest.exists() {
            println!("keep  {name} (already here)");
            continue;
        }
        match port(&name)? {
            Err(why) => println!("skip  {name}: {why}"),
            Ok(text) if write => {
                std::fs::write(&dest, text).map_err(|e| format!("{}: {e}", dest.display()))?;
                println!("wrote {name}");
            }
            Ok(text) => println!("--- {name}\n{text}"),
        }
    }
    Ok(true)
}
