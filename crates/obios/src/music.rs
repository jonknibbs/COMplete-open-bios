//! The menu music: turns the score `assets/music.txt` (how to write one is in its header) into
//! assembly source for bios/music.s: the two waveforms, the instrument envelopes, the period of
//! each note and each voice's list of notes. The tune is our own, composed for this project.
//!
//! The stream of a voice is a list of 3-byte events, ended by a 00 byte:
//! `dur` (sixteenths, 1-255), `note` (the BIOS's note number 10-55, 00 a rest) and `level`
//! (instrument in bits 5-7, the generator level of the note at full envelope in bits 0-4).

use std::collections::HashMap;
use std::f64::consts::TAU;

/// Steps in an envelope (20 ms each); the last is held.
pub const ENV_LEN: usize = 24;
/// Instruments a score may define.
const MAX_INS: usize = 4;
/// The first and last note numbers the period table covers (spec 6, tone sequencer: 3A = A4).
const NOTE_MIN: u32 = 0x10;
const NOTE_MAX: u32 = 0x55;

struct Wave {
    steps: [i8; 32],
}

struct Instrument {
    level: f64,
    env: [u8; ENV_LEN],
}

struct Event {
    dur: u32,
    note: u32,
    level: u8,
    ins: usize,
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

/// The score as assembly source (`music-data.s`).
pub fn source(text: &str) -> Result<String, String> {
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
        let at = |m: &str| format!("assets/music.txt line {}: {m}", n + 1);
        let line = cut_comment(line);
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        let w: Vec<&str> = line.split_whitespace().collect();
        let num = |s: &str| s.parse::<f64>().map_err(|_| at(&format!("`{s}` is not a number")));
        match w[0] {
            "tempo" => tempo = num(w.get(1).ok_or_else(|| at("tempo needs a number"))?)? as u32,
            "master" => master = num(w.get(1).ok_or_else(|| at("master needs a number"))?)?,
            "bar" => bar = num(w.get(1).ok_or_else(|| at("bar needs a number"))?)? as u32,
            "wave" => {
                let name = w.get(1).ok_or_else(|| at("wave needs a name"))?;
                let h: Result<Vec<f64>, String> = w[2..].iter().map(|s| num(s)).collect();
                waves.insert((*name).to_owned(), wave(&h?));
            }
            "instrument" => {
                let k: usize = w.get(1).and_then(|s| s.parse().ok()).filter(|&k| k < MAX_INS).ok_or_else(|| at("instrument 0-3"))?;
                let li = w.iter().position(|s| *s == "level").ok_or_else(|| at("instrument needs `level L`"))?;
                let ei = w.iter().position(|s| *s == "env").ok_or_else(|| at("instrument needs `env ...`"))?;
                let level = num(w.get(li + 1).ok_or_else(|| at("level needs a number"))?)?;
                let mut env = [0u8; ENV_LEN];
                let vals: Result<Vec<f64>, String> = w[ei + 1..].iter().map(|s| num(s)).collect();
                let vals = vals?;
                if vals.is_empty() || vals.len() > ENV_LEN {
                    return Err(at(&format!("an envelope has 1 to {ENV_LEN} numbers")));
                }
                for (i, e) in env.iter_mut().enumerate() {
                    *e = vals[i.min(vals.len() - 1)].round().clamp(0.0, 16.0) as u8;
                }
                ins[k] = Some(Instrument { level, env });
            }
            "voice" => {
                let v: usize = w.get(1).and_then(|s| s.parse().ok()).filter(|&v| v == voices.len() && v < 2).ok_or_else(|| at("voices are 0 then 1"))?;
                let name = w.get(3).ok_or_else(|| at("voice V wave NAME"))?;
                voices.push(((*name).to_owned(), Vec::new()));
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
    if voices.len() != 2 {
        return Err("assets/music.txt: two voices are needed".into());
    }
    let total: Vec<u32> = voices.iter().map(|(_, e)| e.iter().map(|e| e.dur).sum()).collect();
    if total[0] == 0 || total[1] == 0 {
        return Err("assets/music.txt: a voice has no notes (the player would loop on it forever)".into());
    }
    if total[0] != total[1] {
        return Err(format!("assets/music.txt: voice 0 is {} sixteenths long and voice 1 {}: the loop would not be seamless", total[0], total[1]));
    }
    if !(1..=255).contains(&tempo) {
        return Err("assets/music.txt: tempo is 1 to 255 ticks to a sixteenth".into());
    }

    let mut out = String::new();
    out.push_str("; Made by crates/obios/src/music.rs from assets/music.txt: do not edit.\n");
    out.push_str(&format!("MUSIC_TPS = {tempo}\nMUSIC_ENV_LEN = {ENV_LEN}\nMUSIC_NOTE_MIN = ${NOTE_MIN:02X}\n"));
    for (v, (name, _)) in voices.iter().enumerate() {
        let w = waves.get(name).ok_or_else(|| format!("assets/music.txt: no wave `{name}`"))?;
        db(&format!("music_wave{v}"), &wave_bytes(w), &mut out);
    }
    // The power-on waveform (sound.rs `tables`, offset 0A0), for putting back when the music stops.
    db("music_poweron", &crate::sound::tables()[0xA0..0xB0], &mut out);
    let mut env = Vec::new();
    for i in &ins {
        env.extend(i.as_ref().map_or([0u8; ENV_LEN], |i| i.env));
    }
    db("music_env", &env, &mut out);
    out.push_str("music_periods:\n");
    for chunk in (NOTE_MIN..=NOTE_MAX).collect::<Vec<_>>().chunks(8) {
        let v: Vec<String> = chunk.iter().map(|&n| format!("${:04X}", period(n))).collect();
        out.push_str(&format!("        .dw {}\n", v.join(", ")));
    }
    out.push_str("music_streams:\n        .dw music_stream0, music_stream1\n");
    for (v, (_, events)) in voices.iter().enumerate() {
        let mut bytes = Vec::new();
        for e in events {
            bytes.extend([e.dur as u8, e.note as u8, (e.ins as u8) << 5 | e.level]);
        }
        bytes.push(0);
        db(&format!("music_stream{v}"), &bytes, &mut out);
    }
    Ok(out)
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
    fn the_score_builds_and_loops() {
        let text = std::fs::read_to_string(crate::build::root().join("assets").join("music.txt")).unwrap();
        let src = source(&text).unwrap();
        assert!(src.contains("music_stream0:") && src.contains("music_stream1:"));
        // Both voices come to the same length (checked by `source`), and the table is whole.
        let tempo = text.lines().find_map(|l| l.trim().strip_prefix("tempo ")).unwrap().trim();
        assert!(src.contains(&format!("MUSIC_TPS = {tempo}\n")));
    }

    #[test]
    fn a_voice_without_bars_is_refused() {
        let text = "bar 16\nwave w 1\ninstrument 0 k level 8 env 16\nvoice 0 wave w\nvoice 1 wave w\n";
        assert!(source(text).unwrap_err().contains("no notes"));
    }

    #[test]
    fn an_uneven_voice_is_refused() {
        let text = "bar 16\nwave w 1\ninstrument 0 k level 8 env 16\nvoice 0 wave w\n| C4:16\nvoice 1 wave w\n| C4:8 C4:4\n";
        assert!(source(text).unwrap_err().contains("12 sixteenths, not 16"));
    }
}
