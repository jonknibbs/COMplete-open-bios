//! The menu music: turns the scores in `assets/music/` (how to write one is in its README) into
//! assembly source for bios/music.s: for each tune its two waveforms, instrument envelopes, tempo
//! and each voice's list of notes, and one table of note periods for them all. The tunes are our
//! own, composed for this project.
//!
//! The scores are taken in the order of their file names; the first is the default (Settings >
//! Music value 00). Value 01 is "off", and 02 and up are the other tunes in order.
//!
//! The stream of a voice is a list of 3-byte events, ended by a 00 byte:
//! `dur` (sixteenths, 1-255), `note` (the BIOS's note number 10-55, 00 a rest) and `level`
//! (instrument in bits 5-7, the generator level of the note at full envelope in bits 0-4).
//!
//! A tune's envelope table has a row of 1 + ENV_LEN bytes for each instrument: how many times
//! the player halves a note's age in ticks to get its envelope step (1, 2 or 3: steps of 10, 20
//! or 40 ms), then the steps' loudness 0-16.

use std::collections::HashMap;
use std::f64::consts::TAU;
use std::path::Path;

/// Steps in an envelope; the last is held.
pub const ENV_LEN: usize = 24;
/// Instruments a score may define.
const MAX_INS: usize = 4;
/// The first and last note numbers the period table covers (spec 6, tone sequencer: 3A = A4).
const NOTE_MIN: u32 = 0x10;
const NOTE_MAX: u32 = 0x55;
/// The longest tune name: the Settings row has room for 7 characters (and a 00 makes 8).
const NAME_MAX: usize = 7;

struct Wave {
    steps: [i8; 32],
}

struct Instrument {
    level: f64,
    shift: u8,
    env: [u8; ENV_LEN],
}

struct Event {
    dur: u32,
    note: u32,
    level: u8,
    ins: usize,
}

/// One score, compiled.
pub struct Tune {
    pub name: String,
    tempo: u32,
    waves: [Vec<u8>; 2],
    env: Vec<u8>,
    streams: [Vec<u8>; 2],
}

/// A note name ("C#4", "Bb2") as the BIOS's note number.
fn note_number(name: &str) -> Result<u32, String> {
    let b = name.as_bytes();
    let pc = match b.first() {
        Some(b'C') => 0,
        Some(b'D') => 2,
        Some(b'E') => 4,
        Some(b'F') => 5,
        Some(b'G') => 7,
        Some(b'A') => 9,
        Some(b'B') => 11,
        _ => return Err(format!("`{name}` is not a note")),
    };
    let (acc, rest) = match b.get(1) {
        Some(b'#') => (1, &name[2..]),
        Some(b'b') => (-1, &name[2..]),
        _ => (0, &name[1..]),
    };
    let octave: i32 = rest.parse().map_err(|_| format!("`{name}`: no octave"))?;
    // MIDI-style number (A4 = 69) to the BIOS's (A4 = 3A).
    let n = 12 * (octave + 1) + pc + acc - 69 + 0x3A;
    if !(NOTE_MIN as i32..=NOTE_MAX as i32).contains(&n) {
        return Err(format!("`{name}` is out of range (notes D#1 to C#7)"));
    }
    Ok(n as u32)
}

/// The generator's time constant for a note number: round(156250 / f), f = 440 x 2^((n - 3A) / 12).
fn period(n: u32) -> u16 {
    let f = 440.0 * 2f64.powf((f64::from(n) - 58.0) / 12.0);
    (156_250.0 / f).round() as u16
}

fn wave(harmonics: &[f64]) -> Wave {
    let raw: Vec<f64> = (0..32)
        .map(|i| harmonics.iter().enumerate().map(|(h, a)| a * (TAU * (h + 1) as f64 * f64::from(i) / 32.0).sin()).sum())
        .collect();
    let peak = raw.iter().fold(0.0f64, |m, v| m.max(v.abs())).max(1e-9);
    let mut steps = [0i8; 32];
    for (s, v) in steps.iter_mut().zip(&raw) {
        *s = (v / peak * 7.0).round().clamp(-8.0, 7.0) as i8;
    }
    Wave { steps }
}

/// 16 wave RAM bytes: 32 signed 4-bit steps, the low nibble first.
fn wave_bytes(w: &Wave) -> Vec<u8> {
    w.steps.chunks(2).map(|p| (p[0] as u8 & 15) | ((p[1] as u8 & 15) << 4)).collect()
}

fn db(label: &str, bytes: &[u8], out: &mut String) {
    out.push_str(&format!("{label}:\n"));
    for row in bytes.chunks(16) {
        let v: Vec<String> = row.iter().map(|b| format!("${b:02X}")).collect();
        out.push_str(&format!("        .db {}\n", v.join(", ")));
    }
}

/// Compile one score; `file` names it in error messages.
pub fn parse(file: &str, text: &str) -> Result<Tune, String> {
    let mut name: Option<String> = None;
    let mut tempo = 40u32;
    let mut master = 100.0f64;
    let mut bar = 16u32;
    let mut waves: HashMap<String, Wave> = HashMap::new();
    let mut ins: Vec<Option<Instrument>> = (0..MAX_INS).map(|_| None).collect();
    // Per voice: its wave name and events.
    let mut voices: Vec<(String, Vec<Event>)> = Vec::new();
    let mut cur_ins = 0usize;
    let mut bar_no = 0u32;
    let mut cur_voice: Option<usize> = None;
    for (n, line) in text.lines().enumerate() {
        let at = |m: &str| format!("{file} line {}: {m}", n + 1);
        let line = cut_comment(line);
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        let w: Vec<&str> = line.split_whitespace().collect();
        let num = |s: &str| s.parse::<f64>().map_err(|_| at(&format!("`{s}` is not a number")));
        match w[0] {
            "name" => {
                let s = line[4..].trim();
                if s.is_empty() || s.len() > NAME_MAX || !s.bytes().all(|c| (0x20..0x7F).contains(&c)) {
                    return Err(at(&format!("a name is 1 to {NAME_MAX} plain characters")));
                }
                name = Some(s.to_owned());
            }
            "tempo" => tempo = num(w.get(1).ok_or_else(|| at("tempo needs a number"))?)? as u32,
            "master" => master = num(w.get(1).ok_or_else(|| at("master needs a number"))?)?,
            "bar" => bar = num(w.get(1).ok_or_else(|| at("bar needs a number"))?)? as u32,
            "wave" => {
                let wname = w.get(1).ok_or_else(|| at("wave needs a name"))?;
                let h: Result<Vec<f64>, String> = w[2..].iter().map(|s| num(s)).collect();
                waves.insert((*wname).to_owned(), wave(&h?));
            }
            "instrument" => {
                let k: usize = w.get(1).and_then(|s| s.parse().ok()).filter(|&k| k < MAX_INS).ok_or_else(|| at("instrument 0-3"))?;
                let li = w.iter().position(|s| *s == "level").ok_or_else(|| at("instrument needs `level L`"))?;
                let ei = w.iter().position(|s| *s == "env").ok_or_else(|| at("instrument needs `env ...`"))?;
                let level = num(w.get(li + 1).ok_or_else(|| at("level needs a number"))?)?;
                let shift = match w.iter().position(|s| *s == "step") {
                    None => 2,
                    Some(si) => match w.get(si + 1).copied() {
                        Some("10") => 1,
                        Some("20") => 2,
                        Some("40") => 3,
                        _ => return Err(at("step is 10, 20 or 40 (ms)")),
                    },
                };
                let mut env = [0u8; ENV_LEN];
                let vals: Result<Vec<f64>, String> = w[ei + 1..].iter().map(|s| num(s)).collect();
                let vals = vals?;
                if vals.is_empty() || vals.len() > ENV_LEN {
                    return Err(at(&format!("an envelope has 1 to {ENV_LEN} numbers (put `step` before `env`)")));
                }
                for (i, e) in env.iter_mut().enumerate() {
                    *e = vals[i.min(vals.len() - 1)].round().clamp(0.0, 16.0) as u8;
                }
                ins[k] = Some(Instrument { level, shift, env });
            }
            "voice" => {
                let v: usize = w.get(1).and_then(|s| s.parse().ok()).filter(|&v| v == voices.len() && v < 2).ok_or_else(|| at("voices are 0 then 1"))?;
                let wname = w.get(3).ok_or_else(|| at("voice V wave NAME"))?;
                voices.push(((*wname).to_owned(), Vec::new()));
                cur_voice = Some(v);
                cur_ins = 0;
                bar_no = 0;
            }
            k if k.starts_with('@') => {
                cur_ins = k[1..].parse().ok().filter(|&k| k < MAX_INS).ok_or_else(|| at(&format!("`{k}`: instrument 0-3")))?;
            }
            _ if line.starts_with('|') => {
                let v = cur_voice.ok_or_else(|| at("a bar before any `voice`"))?;
                bar_no += 1;
                let mut sum = 0;
                for tok in line[1..].split_whitespace() {
                    if let Some(k) = tok.strip_prefix('@') {
                        cur_ins = k.parse().ok().filter(|&k| k < MAX_INS).ok_or_else(|| at(&format!("`{tok}`: instrument 0-3")))?;
                        continue;
                    }
                    let parts: Vec<&str> = tok.split(':').collect();
                    if parts.len() < 2 || parts.len() > 3 {
                        return Err(at(&format!("`{tok}` is not NOTE:DUR[:VEL]")));
                    }
                    let dur: u32 = parts[1].parse().ok().filter(|&d| (1..=255).contains(&d)).ok_or_else(|| at(&format!("`{tok}`: the length is 1 to 255")))?;
                    let vel: f64 = match parts.get(2) {
                        Some(s) => s.parse().ok().filter(|v| (1.0..=9.0).contains(v)).ok_or_else(|| at(&format!("`{tok}`: the velocity is 1 to 9")))?,
                        None => 9.0,
                    };
                    sum += dur;
                    if parts[0] == "r" {
                        voices[v].1.push(Event { dur, note: 0, level: 0, ins: cur_ins });
                        continue;
                    }
                    let note = note_number(parts[0]).map_err(|e| at(&e))?;
                    let i = ins[cur_ins].as_ref().ok_or_else(|| at(&format!("instrument {cur_ins} is not defined")))?;
                    let level = (i.level * vel / 9.0 * master / 100.0).round().clamp(1.0, 31.0) as u8;
                    voices[v].1.push(Event { dur, note, level, ins: cur_ins });
                }
                if sum != bar {
                    return Err(at(&format!("bar {bar_no} of voice {v} has {sum} sixteenths, not {bar}")));
                }
            }
            other => return Err(at(&format!("`{other}` is not understood"))),
        }
    }
    let name = name.ok_or_else(|| format!("{file}: no `name` line (the Settings row shows it)"))?;
    if voices.len() != 2 {
        return Err(format!("{file}: two voices are needed"));
    }
    let total: Vec<u32> = voices.iter().map(|(_, e)| e.iter().map(|e| e.dur).sum()).collect();
    if total[0] == 0 || total[1] == 0 {
        return Err(format!("{file}: a voice has no notes (the player would loop on it forever)"));
    }
    if total[0] != total[1] {
        return Err(format!("{file}: voice 0 is {} sixteenths long and voice 1 {}: the loop would not be seamless", total[0], total[1]));
    }
    if !(1..=255).contains(&tempo) {
        return Err(format!("{file}: tempo is 1 to 255 ticks to a sixteenth"));
    }
    let wave_of = |v: usize| -> Result<Vec<u8>, String> {
        let wname = &voices[v].0;
        waves.get(wname).map(wave_bytes).ok_or_else(|| format!("{file}: no wave `{wname}`"))
    };
    let mut env = Vec::new();
    for i in &ins {
        match i {
            Some(i) => {
                env.push(i.shift);
                env.extend(i.env);
            }
            None => {
                env.push(2);
                env.extend([0u8; ENV_LEN]);
            }
        }
    }
    let stream = |v: usize| {
        let mut bytes = Vec::new();
        for e in &voices[v].1 {
            bytes.extend([e.dur as u8, e.note as u8, (e.ins as u8) << 5 | e.level]);
        }
        bytes.push(0);
        bytes
    };
    Ok(Tune { name, tempo, waves: [wave_of(0)?, wave_of(1)?], env, streams: [stream(0), stream(1)] })
}

/// Every score in `dir` (its `*.txt` files, in the order of their names).
pub fn load(dir: &Path) -> Result<Vec<Tune>, String> {
    let mut files: Vec<_> = std::fs::read_dir(dir)
        .map_err(|e| format!("{}: {e}", dir.display()))?
        .filter_map(Result::ok)
        .map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|x| x == "txt"))
        .collect();
    files.sort();
    if files.is_empty() {
        return Err(format!("{}: no scores (*.txt)", dir.display()));
    }
    // 00 and 02-FF are tunes (01 is off): the instrument byte leaves room for far more than that.
    if files.len() > 32 {
        return Err(format!("{}: at most 32 tunes", dir.display()));
    }
    files
        .iter()
        .map(|p| {
            let label = format!("assets/music/{}", p.file_name().unwrap_or_default().to_string_lossy());
            let text = std::fs::read_to_string(p).map_err(|e| format!("{label}: {e}"))?;
            parse(&label, &text)
        })
        .collect()
}

/// The tunes as assembly source for the music bank (`music-data.s`): constants first, then
/// `music_tunes` (a tune's header by Settings > Music value), `music_names` (the Settings row's
/// text by value, 8 bytes each), the headers and the data.
pub fn source(tunes: &[Tune]) -> String {
    let mut out = String::new();
    out.push_str("; Made by crates/obios/src/music.rs from assets/music/: do not edit.\n");
    out.push_str(&format!("MUSIC_TUNES = {}\nMUSIC_ENV_LEN = {ENV_LEN}\nMUSIC_NOTE_MIN = ${NOTE_MIN:02X}\n", tunes.len()));
    // By value: 00 the first tune, 01 off (the first tune's header, unused), 02 up the rest.
    let by_value: Vec<Option<usize>> = std::iter::once(Some(0)).chain(std::iter::once(None)).chain((1..tunes.len()).map(Some)).collect();
    let hdrs: Vec<String> = by_value.iter().map(|t| format!("music_t{}", t.unwrap_or(0))).collect();
    out.push_str(&format!("music_tunes:\n        .dw {}\n", hdrs.join(", ")));
    let names: Vec<String> = by_value.iter().map(|t| t.map_or("music_off".to_owned(), |t| format!("music_n{t}"))).collect();
    out.push_str(&format!("music_names:\n        .dw {}\n", names.join(", ")));
    let name_db = |s: &str| {
        let mut b = s.as_bytes().to_vec();
        b.resize(8, 0);
        b.iter().map(|c| format!("${c:02X}")).collect::<Vec<_>>().join(", ")
    };
    out.push_str(&format!("music_off:\n        .db {}       ; \"off\"\n", name_db("off")));
    for (t, tune) in tunes.iter().enumerate() {
        out.push_str(&format!("music_n{t}:\n        .db {}       ; \"{}\"\n", name_db(&tune.name), tune.name));
    }
    // The header: +0 stream 0, +2 stream 1, +4 envelopes, +6 wave 0, +8 wave 1 (words), +10 tempo.
    for t in 0..tunes.len() {
        out.push_str(&format!(
            "music_t{t}:\n        .dw music_t{t}_s0, music_t{t}_s1, music_t{t}_env, music_t{t}_w0, music_t{t}_w1\n        .db {}\n",
            tunes[t].tempo
        ));
    }
    // The power-on waveform (sound.rs `tables`, offset 0A0), for putting back when the music stops.
    db("music_poweron", &crate::sound::tables()[0xA0..0xB0], &mut out);
    out.push_str("music_periods:\n");
    for chunk in (NOTE_MIN..=NOTE_MAX).collect::<Vec<_>>().chunks(8) {
        let v: Vec<String> = chunk.iter().map(|&n| format!("${:04X}", period(n))).collect();
        out.push_str(&format!("        .dw {}\n", v.join(", ")));
    }
    for (t, tune) in tunes.iter().enumerate() {
        out.push_str(&format!("; {}\n", tune.name));
        db(&format!("music_t{t}_w0"), &tune.waves[0], &mut out);
        db(&format!("music_t{t}_w1"), &tune.waves[1], &mut out);
        db(&format!("music_t{t}_env"), &tune.env, &mut out);
        db(&format!("music_t{t}_s0"), &tune.streams[0], &mut out);
        db(&format!("music_t{t}_s1"), &tune.streams[1], &mut out);
    }
    out
}

/// A tune as the binary a game includes (`obios music FILE -o OUT.bin`) for the mixer (services
/// 8A-8D; docs/extensions.md), the format `bios/mixer.s` plays. It is position independent: every
/// pointer is an offset from the first byte, so it can sit anywhere in a cart, across banks.
///
/// Header (11 bytes): `+0` and `+2` the voices' note lists, `+4` the envelopes, `+6` and `+8` the
/// voices' waveforms (words, offsets), `+10` the tempo (system ticks to a sixteenth). Then the
/// waveforms (16 bytes each), the envelope rows (instruments 0-3, 1 + 24 bytes each) and the two
/// note lists, in the menu music's form (3-byte events ended by 00).
pub fn binary(t: &Tune) -> Result<Vec<u8>, String> {
    let mut out = vec![0u8; 11];
    let mut at = Vec::new();
    for part in [&t.waves[0], &t.waves[1], &t.env, &t.streams[0], &t.streams[1]] {
        at.push(out.len());
        out.extend(part.iter());
    }
    if out.len() > 0x7FFF {
        return Err(format!("the tune is {} bytes: the mixer plays tunes up to 32,767", out.len()));
    }
    // Header order: stream 0, stream 1, envelopes, wave 0, wave 1.
    for (i, k) in [3usize, 4, 2, 0, 1].into_iter().enumerate() {
        out[i * 2..i * 2 + 2].copy_from_slice(&(at[k] as u16).to_be_bytes());
    }
    out[10] = t.tempo as u8;
    Ok(out)
}

/// The note periods for the mixer's bank (`mixer-periods.s`): `mixer_periods` for notes
/// `MIXER_NOTE_MIN` up, the same table as the menu music's.
pub fn periods_source() -> String {
    let mut out = String::new();
    out.push_str("; Made by crates/obios/src/music.rs: do not edit.\n");
    out.push_str(&format!("MIXER_NOTE_MIN = ${NOTE_MIN:02X}\nMIXER_ENV_LEN = {ENV_LEN}\nmixer_periods:\n"));
    for chunk in (NOTE_MIN..=NOTE_MAX).collect::<Vec<_>>().chunks(8) {
        let v: Vec<String> = chunk.iter().map(|&n| format!("${:04X}", period(n))).collect();
        out.push_str(&format!("        .dw {}\n", v.join(", ")));
    }
    out
}

/// The line without its comment: a `#` starts one unless a note letter A-G comes straight
/// before it (a sharp, `C#5`).
fn cut_comment(line: &str) -> String {
    let b = line.as_bytes();
    for i in 0..b.len() {
        if b[i] == b'#' && !(i > 0 && matches!(b[i - 1], b'A'..=b'G') && b.get(i + 1).is_some_and(|c| c.is_ascii_digit())) {
            return line[..i].to_owned();
        }
    }
    line.to_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn notes_and_periods() {
        assert_eq!(note_number("A4").unwrap(), 0x3A);
        assert_eq!(note_number("C4").unwrap(), 0x31);
        assert_eq!(note_number("Bb2").unwrap(), 0x3A - 12 - 11);
        assert_eq!(period(0x3A), 355);
        assert!(note_number("C8").is_err());
        assert_eq!(cut_comment("| C#5:2 # not this"), "| C#5:2 ");
    }

    #[test]
    fn the_scores_build_and_loop() {
        let tunes = load(&crate::build::root().join("assets").join("music")).unwrap();
        assert!(tunes.len() >= 2);
        let src = source(&tunes);
        assert!(src.contains(&format!("MUSIC_TUNES = {}\n", tunes.len())));
        for t in 0..tunes.len() {
            assert!(src.contains(&format!("music_t{t}_s0:")) && src.contains(&format!("music_t{t}_s1:")));
        }
        // Value 01 is off: its name, and the first tune's header.
        assert!(src.contains("music_names:\n        .dw music_n0, music_off,"));
        assert!(src.contains("music_tunes:\n        .dw music_t0, music_t0,"));
    }

    #[test]
    fn the_binary_is_position_independent() {
        let text = "name T\ntempo 30\nbar 16\nwave w 1\ninstrument 0 k level 8 env 16 8\nvoice 0 wave w\n| C4:16\nvoice 1 wave w\n| A4:8 r:8\n";
        let t = parse("t", text).unwrap();
        let b = binary(&t).unwrap();
        let w = |i: usize| usize::from(u16::from_be_bytes([b[i], b[i + 1]]));
        assert_eq!(b[10], 30);
        assert_eq!(w(6), 11);
        assert_eq!(w(8), 27);
        assert_eq!(w(4), 43);
        assert_eq!(w(0), 43 + 100);
        assert_eq!(&b[w(0)..w(0) + 4], &[16, 0x31, 0x08 | 0x00, 0]);
        assert_eq!(b.len(), w(2) + 7);
        assert_eq!(*b.last().unwrap(), 0);
    }

    #[test]
    fn a_voice_without_bars_is_refused() {
        let text = "name T\nbar 16\nwave w 1\ninstrument 0 k level 8 env 16\nvoice 0 wave w\nvoice 1 wave w\n";
        assert!(parse("t", text).err().unwrap().contains("no notes"));
    }

    #[test]
    fn an_uneven_voice_is_refused() {
        let text = "name T\nbar 16\nwave w 1\ninstrument 0 k level 8 env 16\nvoice 0 wave w\n| C4:16\nvoice 1 wave w\n| C4:8 C4:4\n";
        assert!(parse("t", text).err().unwrap().contains("12 sixteenths, not 16"));
    }

    #[test]
    fn names_and_steps() {
        let base = "bar 16\nwave w 1\ninstrument 0 k level 8 step 40 env 16\nvoice 0 wave w\n| C4:16\nvoice 1 wave w\n| C4:16\n";
        assert!(parse("t", base).err().unwrap().contains("no `name`"));
        assert!(parse("t", &format!("name Eightchr\n{base}")).err().unwrap().contains("1 to 7"));
        let t = parse("t", &format!("name Seven77\n{base}")).unwrap();
        assert_eq!(t.env[0], 3);
        assert!(parse("t", &base.replace("step 40", "step 30").replace("bar", "name T\nbar")).err().unwrap().contains("step is"));
    }
}
