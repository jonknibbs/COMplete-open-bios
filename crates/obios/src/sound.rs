//! The open BIOS's sound data, all made here: the 4-bit ADPCM tables and an encoder for the
//! format of docs/bios-spec.md (section 6, "Sample data format"), the tone sequencer's note
//! table and instrument envelopes, the power-on waveform, and the BIOS's own samples,
//! synthesised from formulas. Nothing is taken from the Tiger BIOS or a cart.

/// Sample rate of the BIOS player (spec: about 8,013 samples a second).
const RATE: f64 = 8013.0;

/// step[s][m] (spec table).
const STEP: [[u8; 8]; 8] = [
    [0, 1, 2, 4, 6, 8, 12, 16],
    [1, 3, 5, 9, 13, 17, 25, 33],
    [2, 5, 8, 14, 20, 26, 38, 50],
    [3, 7, 11, 19, 27, 35, 41, 67],
    [4, 9, 14, 24, 34, 44, 64, 84],
    [5, 11, 17, 29, 41, 53, 77, 111],
    [6, 13, 20, 34, 48, 62, 90, 118],
    [7, 15, 23, 39, 55, 71, 103, 125],
];

/// The encoder's model of the player's state: 0-7 the table's states, 9 the first start-up
/// step (55), 8 the second (38), then state 0. `decode_table` builds the player's table from it.
fn step(s: u8, m: u8) -> (u8, u8) {
    match s {
        9 => (0x55, 8),
        8 => (0x38, 0),
        _ => {
            let d = STEP[s as usize][m as usize];
            let n = match m {
                0 | 1 => s.saturating_sub(1),
                2 | 3 => s,
                4 | 5 => s + 2,
                6 => s + 3,
                _ => s + 4,
            };
            (d, n.min(7))
        }
    }
}

/// The ADPCM decode table carts read at 02:36D4 (spec section 6, "The decode table carts read
/// directly"), generated from the spec's rule: 128 two-byte entries (step, next state byte). Entry
/// 8s + m (s, m = 0-7) is (step[s][m], 8 x next[s][m]) from the spec's step and next-state tables;
/// entries 64-127 copy 0-63, except 77 = (38, 80) and 7F = (55, F7), the player's two start-up
/// steps (state bytes 7F, F7, then 80, which reads as state 0).
pub fn decode_table() -> Vec<u8> {
    let mut t = vec![0u8; 256];
    for s in 0..8u8 {
        for m in 0..8u8 {
            let (d, n) = step(s, m);
            let i = usize::from(s * 8 + m);
            t[2 * i] = d;
            t[2 * i + 1] = n * 8;
        }
    }
    t.copy_within(0..128, 128);
    t[2 * 0x77] = 0x38;
    t[2 * 0x77 + 1] = 0x80;
    t[2 * 0x7F] = 0x55;
    t[2 * 0x7F + 1] = 0xF7;
    t
}

/// One code through the decoder: (level, state) to (level, state).
fn decode(v: u8, s: u8, code: u8) -> (u8, u8) {
    let (d, n) = step(s, code >> 1);
    let v = if code & 1 == 0 { v.saturating_add(d) } else { v.saturating_sub(d) };
    (v, n)
}

/// Encode levels (0-255, silence 128) to codes from the decoder state (v, s), choosing each
/// code by a two-code lookahead.
fn encode_codes(target: &[u8], v: u8, s: u8) -> Vec<u8> {
    let (mut v, mut s) = (v, s);
    let mut codes = Vec::with_capacity(target.len());
    for i in 0..target.len() {
        let t0 = i32::from(target[i]);
        let t1 = i32::from(*target.get(i + 1).unwrap_or(&target[i]));
        let mut best = (i64::MAX, 0u8);
        for c1 in 0..16u8 {
            let (v1, s1) = decode(v, s, c1);
            let e1 = (i32::from(v1) - t0).pow(2) as i64;
            let e2 = (0..16u8)
                .map(|c2| (i32::from(decode(v1, s1, c2).0) - t1).pow(2) as i64)
                .min()
                .unwrap_or(0);
            let e = e1 * 2 + e2;
            if e < best.0 {
                best = (e, c1);
            }
        }
        codes.push(best.1);
        (v, s) = decode(v, s, best.1);
    }
    codes
}

/// One code through a player that walks the decode table (`decode_table`) as the spec gives
/// it: state byte `sb`, entry at 2 x (`sb` OR m) mod 256. (level, state byte) to the same.
fn walk(table: &[u8], v: u8, sb: u8, code: u8) -> (u8, u8) {
    let i = usize::from((sb | (code >> 1)) << 1);
    let d = table[i];
    let v = if code & 1 == 0 { v.saturating_add(d) } else { v.saturating_sub(d) };
    (v, table[i + 1])
}

/// Codes in front of every sample, so that it decodes the same under both start-ups (spec 6,
/// "The decode table carts read directly"): the BIOS player's (`34` start, state byte `7F`)
/// and a cart's own player's (state byte = the low byte of L, as `33` leaves it; Duke Nukem
/// 3D and Lights Out play our click, blip and chime that way). Both start at level 80.
const LEAD: usize = 4;

/// How far from 80 the level may be when both start-ups have met (`lead_in`). The BIOS's own
/// start-up steps (55, then 38) leave it at least 1D away whatever the codes.
const LEAD_NEAR: u8 = 0x28;

/// The `LEAD` codes that bring both start-ups to the same level and state for a sample whose
/// L has low byte `l`, ending as near 80 as they can, never clamping on the way, and within
/// `LEAD_NEAR` of it; with the level and the decoder state reached. None if no `LEAD` codes
/// do it (`encode` then lengthens the sample).
fn lead_in(l: u8) -> Option<(Vec<u8>, u8, u8)> {
    lead_in_n(l, LEAD, 0xFF)
}

/// `lead_in` with `k` codes, the level kept within `swing` of 80 on the way.
fn lead_in_n(l: u8, k: usize, swing: u8) -> Option<(Vec<u8>, u8, u8)> {
    let t = decode_table();
    let mut best: Option<(u32, Vec<u8>, u8, u8)> = None;
    'next: for n in 0..1u32 << (4 * k) {
        let codes: Vec<u8> = (0..k).map(|i| ((n >> (4 * i)) & 15) as u8).collect();
        let (mut a, mut b) = ((0x80u8, 0x7Fu8), (0x80u8, l));
        let mut cost = 0u32;
        for &c in &codes {
            a = walk(&t, a.0, a.1, c);
            b = walk(&t, b.0, b.1, c);
            if matches!(a.0, 0 | 0xFF) || matches!(b.0, 0 | 0xFF) {
                continue 'next;
            }
            if a.0.abs_diff(0x80) > swing || b.0.abs_diff(0x80) > swing {
                continue 'next;
            }
            cost += u32::from(a.0.abs_diff(0x80)) + u32::from(b.0.abs_diff(0x80));
        }
        // Met: the same level and the same clean state (bit 7 of the state byte is not read).
        let (sa, sb) = (a.1 & 0x7F, b.1 & 0x7F);
        if a.0 != b.0 || sa != sb || sa > 0x38 || sa & 7 != 0 || a.0.abs_diff(0x80) > LEAD_NEAR {
            continue;
        }
        cost += 4 * u32::from(a.0.abs_diff(0x80));
        if best.as_ref().map_or(true, |b| cost < b.0) {
            best = Some((cost, codes, a.0, sa >> 3));
        }
    }
    best.map(|(_, c, v, s)| (c, v, s))
}

/// A sample in the spec's format: the 3-byte header (L = 3 + data bytes), the data, then the
/// 3 bytes the player also plays (spec: "How much is played"), encoded as silence. The data
/// starts with `LEAD` codes that make it decode the same under the BIOS's start-up and a
/// cart player's (`lead_in`); a byte of silence goes on the end when no lead-in exists for
/// that L.
pub fn encode(pcm: &[f64]) -> Vec<u8> {
    let level = |x: f64| (128.0 + x.clamp(-1.0, 1.0) * 110.0).round() as u8;
    let mut target: Vec<u8> = pcm.iter().map(|&x| level(x)).collect();
    if target.len() % 2 == 1 {
        target.push(0x80);
    }
    loop {
        let data_len = (LEAD + target.len()) / 2;
        let len = 3 + data_len;
        if let Some((lead, v, s)) = lead_in(len as u8) {
            let mut t = target.clone();
            t.extend([0x80u8; 6]);
            return assemble(len, lead, &t, v, s);
        }
        target.extend([0x80u8; 2]);
    }
}

/// `encode` to exactly L = `len`: the sound cut or padded with silence (80) to fit, behind the
/// shortest lead-in (4 to 6 codes) that exists for that L. Its level may swing as far as the
/// sound itself (the click is a burst: a cart's own player starts it with a sharper edge).
/// The last `FADE` levels blend from the sound to `end`, and the 6 codes after them hold `end`:
/// the level the player stops at.
pub fn encode_len(pcm: &[f64], len: usize, end: u8) -> Vec<u8> {
    let level = |x: f64| (128.0 + x.clamp(-1.0, 1.0) * 110.0).round() as u8;
    for k in LEAD..=LEAD + 2 {
        if let Some((lead, v, s)) = lead_in_n(len as u8, k, 0x7E) {
            let mut t: Vec<u8> = pcm.iter().map(|&x| level(x)).collect();
            let n = 2 * (len - 3) - k;
            t.resize(n, 0x80);
            let m = FADE.min(n);
            for i in 0..m {
                let f = (i + 1) as f64 / m as f64;
                let j = n - m + i;
                t[j] = (f64::from(t[j]) * (1.0 - f) + f64::from(end) * f).round() as u8;
            }
            t.extend([end; 6]);
            return assemble(len, lead, &t, v, s);
        }
    }
    panic!("no lead-in of up to {} codes for L = {len}", LEAD + 2);
}

/// The header, the lead-in, then the target levels encoded from the state it reaches.
fn assemble(len: usize, lead: Vec<u8>, target: &[u8], v: u8, s: u8) -> Vec<u8> {
    let mut codes = lead;
    codes.extend(encode_codes(target, v, s));
    let mut out = vec![(len >> 16) as u8, (len >> 8) as u8, len as u8];
    out.extend(codes.chunks(2).map(|p| p[0] | (p[1] << 4)));
    out
}

/// Deterministic noise in -1..1.
struct Noise(u32);
impl Noise {
    fn next(&mut self) -> f64 {
        self.0 = self.0.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        f64::from(self.0 >> 8) / f64::from(1u32 << 23) - 1.0
    }
}

fn synth(seconds: f64, mut f: impl FnMut(f64, usize) -> f64) -> Vec<f64> {
    let n = (seconds * RATE) as usize;
    (0..n).map(|i| f(i as f64 / RATE, i)).collect()
}

/// The click (`4E`, kernel 1F:1DC6): a short noise burst on a 1.8 kHz ping, then quiet to 77 ms
/// in all (4E waits for it, so its length sets 4E's cost: the console's is about 447,000 cycles).
/// L is 319 (N = 638 codes), the click's length in spec 2.5: 638 - 118 is a multiple of 40, so
/// two early ticks follow its end (2.5 rule 5), and carts' timers started after 4E see that phase.
pub fn click() -> Vec<u8> {
    let mut noise = Noise(0x5EED);
    let pcm: Vec<f64> = synth(0.077, |t, _| {
        let env = (-t / 0.004).exp();
        env * (0.55 * (std::f64::consts::TAU * 1800.0 * t).sin() + 0.35 * noise.next())
    });
    encode_len(&pcm, CLICK_L, CLICK_END)
}

/// The click's L (spec 2.5, the launch: *N* = 638, *L* = 319).
const CLICK_L: usize = 319;

/// The level the click ends at. The stop ramps the DAC down from it at 32 cycles a step (spec
/// 6, 34 mode 0; probe 34 from 26, 40, 80 and FF), and the two early ticks after the click come
/// once the ramp is done: spec 2.5's launch table has them at about +1,572 and +1,758 after the
/// restart.
const CLICK_END: u8 = 0x25;

/// Codes over which a fixed-length sample glides to its end level (`encode_len`).
const FADE: usize = 160;

/// A short rising blip (kernel 16:1023): 60 ms, a sweep from 700 to 1400 Hz.
pub fn blip() -> Vec<u8> {
    let pcm = synth(0.06, |t, _| {
        let f0 = 700.0;
        let phase = std::f64::consts::TAU * (f0 * t + 0.5 * (700.0 / 0.06) * t * t);
        let env = (t / 0.002).min(1.0) * (-t / 0.025).exp();
        0.8 * env * phase.sin()
    });
    encode(&pcm)
}

/// A two-note chime (kernel 16:16D4): 200 ms, 988 Hz then 1319 Hz, each fading.
pub fn chime() -> Vec<u8> {
    let pcm = synth(0.2, |t, _| {
        let (f, t0) = if t < 0.09 { (988.0, 0.0) } else { (1319.0, 0.09) };
        let u = t - t0;
        let env = (u / 0.002).min(1.0) * (-u / 0.04).exp();
        let w = std::f64::consts::TAU * f * u;
        0.75 * env * (w.sin() + 0.25 * (2.0 * w).sin())
    });
    encode(&pcm)
}

/// The start-up voice (kernel bank 12, `bios/intro.s`): `assets/voice.pcm`, 8-bit signed mono at
/// the player's rate, made from text by `tools/voice.sh` (Flite through ffmpeg, then our own
/// robot effect). Encoded as the other samples are.
pub fn voice(pcm: &[u8]) -> Vec<u8> {
    let pcm: Vec<f64> = pcm.iter().map(|&b| f64::from(b as i8) / 128.0).collect();
    encode(&pcm)
}

/// The tables the BIOS reads in kernel bank 1F (at 8000 through MMU4); bios/sound.s names the
/// offsets:
///
/// - `000`-`09F` unused (the ADPCM decode table is in kernel bank 2: see `decode_table`);
/// - `0A0` the power-on waveform, 16 bytes (32 four-bit steps, low nibble first);
/// - `100` the note table: 256 big-endian words, the SGnT value of each note byte;
/// - `400`, `500`, `600` the envelopes of instruments 1, 2 and 3, 256 bytes each.
pub fn tables() -> Vec<u8> {
    // 0000-009F unused (the ADPCM table is in kernel bank 2: `decode_table`).
    let mut t = vec![0u8; 0x700];
    // A full-scale single cycle, rounder than a sine at the top (our own shape).
    for i in 0..32 {
        let x = (std::f64::consts::TAU * i as f64 / 32.0).sin();
        let y = x.signum() * x.abs().powf(0.8);
        let v = (7.5 + 7.5 * y).round().clamp(0.0, 15.0) as u8;
        t[0xA0 + i / 2] |= if i % 2 == 0 { v } else { v << 4 };
    }
    // Note table: computed from the spec's formula (section 6, "Tone sequencer": round(156250/f),
    // equal temperament from A440, with note 30 = 631, which carts observe). Because the values are
    // forced by that behaviour, they match the console's table byte for byte by necessity, not
    // by copying.
    for n in 0..256usize {
        let tc: u16 = if (0x10..=0x55).contains(&n) {
            if n == 0x30 {
                631
            } else {
                let f = 440.0 * 2f64.powf((n as f64 - 58.0) / 12.0);
                (156_250.0 / f).round() as u16
            }
        } else {
            0xFFFF
        };
        t[0x100 + 2 * n] = (tc >> 8) as u8;
        t[0x101 + 2 * n] = tc as u8;
    }
    // Envelope bytes: e = 2 * (byte - 80), 00 ends. Instrument 1: a medium start, a jump to
    // near full, then a smooth decay to 0 over 85 bytes. Instrument 2: empty. Instrument 3:
    // a steady 7/8 for 86 bytes.
    let byte = |e: f64| 0x80 + (e / 2.0).round().clamp(0.0, 127.0) as u8;
    t[0x400] = byte(128.0);
    for k in 1..86usize {
        let x = 1.0 - (k - 1) as f64 / 85.0;
        let b = byte(254.0 * x * x);
        t[0x400 + k] = if b == 0x80 { 0 } else { b };
    }
    for k in 0..86usize {
        t[0x600 + k] = byte(224.0);
    }
    t
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn steps_follow_the_rule() {
        let b = [0u16, 1, 2, 4, 6, 8, 12, 16];
        for s in 0..8u16 {
            for m in 0..8 {
                let rule = (s + 1) * b[m] + s;
                let want = match (s, m) {
                    (3, 6) => 41,
                    (5, 7) => 111,
                    (7, 7) => 125,
                    _ => rule,
                };
                assert_eq!(u16::from(STEP[s as usize][m]), want, "step[{s}][{m}]");
            }
        }
    }

    #[test]
    fn startup_and_notes() {
        assert_eq!(decode(0x80, 9, 0), (0xD5, 8));
        assert_eq!(decode(0xD5, 8, 0), (0xFF, 0));
        let t = tables();
        let note = |n: usize| u16::from_be_bytes([t[0x100 + 2 * n], t[0x101 + 2 * n]]);
        assert_eq!(note(0x3A), 355);
        assert_eq!(note(0x30), 631);
        assert_eq!(note(0x0F), 0xFFFF);
    }

    #[test]
    fn decode_table_matches_the_decoder() {
        // The player's walk through the table (state byte S, entry at 2 x (S | m) mod 256)
        // gives the same levels as `decode`, start-up steps included, from S = 7F (34 start)
        // and from any low byte of L (carts' players start from 33's r1).
        let t = decode_table();
        let walk = |mut s8: u8, codes: &[u8]| {
            let mut v = 0x80u8;
            codes.iter().map(|&c| {
                let i = usize::from(((s8 | (c >> 1)) << 1) & 0xFF);
                let d = t[i];
                s8 = t[i + 1];
                v = if c & 1 == 0 { v.saturating_add(d) } else { v.saturating_sub(d) };
                (v, s8)
            }).collect::<Vec<_>>()
        };
        let codes: Vec<u8> = (0..200u32).map(|i| ((i * 7 + i / 3) % 16) as u8).collect();
        let (mut v, mut st) = (0x80u8, 9u8);
        for (i, &(tv, ts)) in walk(0x7F, &codes).iter().enumerate() {
            (v, st) = decode(v, st, codes[i]);
            assert_eq!(tv, v, "code {i}");
            if st < 8 {
                assert_eq!(ts & 0x7F, st * 8, "code {i}");
            }
        }
        for l in 0..=255u8 {
            if matches!((l | (codes[0] >> 1)) & 0x7F, 0x77 | 0x7F) {
                continue; // the start-up entries, which the spec allows there
            }
            let (mut v, mut st) = (0x80u8, (l >> 3) & 7);
            for (i, &(tv, ts)) in walk(l, &codes).iter().enumerate() {
                (v, st) = decode(v, st, codes[i] | if i == 0 { (l & 7) << 1 } else { 0 });
                assert_eq!((tv, ts), (v, st * 8), "L low byte {l:02X}, code {i}");
            }
        }
    }

    #[test]
    fn encoder_tracks_its_input() {
        let pcm = synth(0.05, |t, _| 0.6 * (std::f64::consts::TAU * 500.0 * t).sin());
        let s = encode(&pcm);
        let code = |i: usize| if i % 2 == 0 { s[3 + i / 2] & 15 } else { s[3 + i / 2] >> 4 };
        let (mut v, mut st) = (0x80u8, 9u8);
        for i in 0..LEAD {
            (v, st) = decode(v, st, code(i));
        }
        let mut err = 0.0;
        for (i, &x) in pcm.iter().enumerate() {
            (v, st) = decode(v, st, code(LEAD + i));
            if i >= 8 {
                err += (f64::from(v) - (128.0 + x * 110.0)).powi(2);
            }
        }
        let rms = (err / (pcm.len() - 8) as f64).sqrt();
        assert!(rms < 12.0, "rms error {rms}");
    }

    #[test]
    fn samples_start_the_same_under_both_start_ups() {
        // Decode each of our samples as the BIOS player does (state byte 7F) and as a cart's
        // own player does (state byte = L's low byte): after the lead-in the levels agree, and
        // both end at the same level (silence, or the click's stop-ramp level), so neither
        // start-up leaves a DC offset under the sound.
        let t = decode_table();
        for (name, s) in [("click", click()), ("blip", blip()), ("chime", chime())] {
            let l = (usize::from(s[0]) << 16) | (usize::from(s[1]) << 8) | usize::from(s[2]);
            let codes: Vec<u8> = s[3..].iter().flat_map(|&b| [b & 15, b >> 4]).collect();
            assert_eq!(codes.len(), 2 * l);
            let play = |sb: u8| {
                let (mut v, mut sb) = (0x80u8, sb);
                codes.iter().map(|&c| { (v, sb) = walk(&t, v, sb, c); v }).collect::<Vec<_>>()
            };
            let (bios, cart) = (play(0x7F), play(s[2]));
            // After the lead-in (4 codes, or up to 6 for a sample of a fixed length).
            let k = (0..bios.len()).find(|&i| bios[i..] == cart[i..]).unwrap() + 1;
            assert!(k <= LEAD + 2, "{name}: L low byte {:02X}, start-ups meet at {k}", s[2]);
            let swing = if name == "click" { 0x7E } else { 0x60 }; // encode_len: up to the sound's
            for (i, &v) in bios[..k].iter().chain(&cart[..k]).enumerate() {
                assert!(v.abs_diff(0x80) <= swing, "{name}: lead-in level {i} = {v:02X}");
            }
            let end = *bios.last().unwrap();
            let want = if name == "click" { CLICK_END } else { 0x80 }; // the click: its stop ramp
            assert!(end.abs_diff(want) <= 4, "{name}: ends at {end:02X}");
        }
    }

    #[test]
    fn lead_in_exists_for_every_l() {
        // Not needed for every L (encode adds silence until one exists), but no more than a
        // 8 bytes of it may ever be needed; 78-7F always have one (the start-up entries).
        let ok: Vec<bool> = (0..=255u8).map(|l| lead_in(l).is_some()).collect();
        assert!(ok[0x78..0x80].iter().all(|&o| o) && ok[0xF8..].iter().all(|&o| o));
        for l in 0..256 {
            assert!((0..9).any(|k| ok[(l + k) % 256]), "no lead-in from L low byte {l:02X} on");
        }
    }

    #[test]
    fn click_is_the_spec_length() {
        let s = click();
        let len = (usize::from(s[0]) << 16) | (usize::from(s[1]) << 8) | usize::from(s[2]);
        assert_eq!(len, CLICK_L);
    }

    #[test]
    fn samples_fit_their_space() {
        let len = |s: &[u8]| (usize::from(s[0]) << 16) | (usize::from(s[1]) << 8) | usize::from(s[2]);
        for (s, max) in [(click(), 567), (blip(), 1713), (chime(), 3232)] {
            assert!(len(&s) <= max);
            assert_eq!(s.len(), len(&s) + 3);
        }
    }
}
