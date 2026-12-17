//! Assembling the open BIOS (`bios/main.s`) and the probe cart (`probes/probe.s`).

use std::path::{Path, PathBuf};

pub const INTERNAL_SIZE: usize = 0x1000;
pub const KERNEL_SIZE: usize = 0x4_0000;

/// The repo's root: the folder holding `bios/` (two levels up from this crate).
pub fn root() -> PathBuf {
    let here = Path::new(env!("CARGO_MANIFEST_DIR"));
    here.parent().and_then(Path::parent).unwrap_or(here).to_path_buf()
}

/// The two BIOS images and the symbols.
pub struct Images {
    pub internal: Vec<u8>,
    pub kernel: Vec<u8>,
    pub symbols: Vec<(String, gc_asm::Symbol)>,
}

fn loader(dir: &Path) -> impl Fn(&str) -> Result<Vec<u8>, String> + '_ {
    move |name: &str| std::fs::read(dir.join(name)).map_err(|e| format!("{name}: {e}"))
}

fn errors(e: Vec<gc_asm::AsmError>) -> String {
    e.iter().map(|e| e.to_string()).collect::<Vec<_>>().join("\n")
}

/// A font drawn as text (`assets/fontN.txt`): `= C` or `= 0xNN` starts a glyph, then one line
/// per pixel row, `#` ink and `.` background. Returns (code, rows), each row a string.
pub fn parse_font(text: &str) -> Result<Vec<(u8, Vec<String>)>, String> {
    let mut glyphs: Vec<(u8, Vec<String>)> = Vec::new();
    for (n, line) in text.lines().enumerate() {
        // Comments (`#` lines) come before the first glyph; after it, `#` is a pixel.
        if line.trim().is_empty() || (glyphs.is_empty() && line.starts_with('#')) {
            continue;
        }
        if let Some(c) = line.strip_prefix("= ") {
            let code = if let Some(h) = c.strip_prefix("0x") {
                u8::from_str_radix(h, 16).map_err(|_| format!("line {}: bad code", n + 1))?
            } else {
                let mut ch = c.chars();
                match (ch.next(), ch.next()) {
                    (Some(ch), None) if ch.is_ascii() => ch as u8,
                    _ => return Err(format!("line {}: one ASCII character expected", n + 1)),
                }
            };
            glyphs.push((code, Vec::new()));
        } else if let Some((_, rows)) = glyphs.last_mut() {
            rows.push(line.trim_end().to_owned());
        } else {
            return Err(format!("line {}: pixels before the first glyph", n + 1));
        }
    }
    Ok(glyphs)
}

/// The shell's 8 x 8 font, codes 20-7E: 8 bytes a glyph, one per row, bit 7 the left pixel.
pub fn font8_rows() -> Result<Vec<u8>, String> {
    let text = std::fs::read_to_string(root().join("assets").join("font8.txt")).map_err(|e| format!("assets/font8.txt: {e}"))?;
    let glyphs = parse_font(&text)?;
    let mut out = vec![0u8; 95 * 8];
    for (code, rows) in glyphs {
        if !(0x20..0x7F).contains(&code) {
            return Err(format!("font8: code {code:02X} out of range"));
        }
        if rows.len() != 8 || rows.iter().any(|r| r.len() != 8) {
            return Err(format!("font8: glyph {code:02X} is not 8 x 8"));
        }
        for (r, row) in rows.iter().enumerate() {
            let bits = row.bytes().fold(0u8, |b, c| (b << 1) | u8::from(c == b'#'));
            out[(code as usize - 0x20) * 8 + r] = bits;
        }
    }
    Ok(out)
}

/// Assemble `bios/main.s` into the 4 KiB internal ROM and the 256 KiB kernel (unused bytes `FF`).
/// Files it includes come from `bios/`, but for the ones made here from `assets/`.
pub fn bios() -> Result<Images, String> {
    let dir = root().join("bios");
    let src = std::fs::read_to_string(dir.join("main.s")).map_err(|e| format!("bios/main.s: {e}"))?;
    let load = |name: &str| match name {
        "font8.bin" => font8_rows(),
        "soundtab.bin" => Ok(crate::sound::tables()),
        "adpcmtab.bin" => Ok(crate::sound::decode_table()),
        "click.snd" => Ok(crate::sound::click()),
        "blip.snd" => Ok(crate::sound::blip()),
        "chime.snd" => Ok(crate::sound::chime()),
        "voice.snd" => std::fs::read(root().join("assets").join("voice.pcm"))
            .map(|pcm| crate::sound::voice(&pcm))
            .map_err(|e| format!("assets/voice.pcm: {e}")),
        "music-data.s" => crate::music::load(&root().join("assets").join("music"))
            .map(|tunes| crate::music::source(&tunes).into_bytes()),
        "mixer-periods.s" => Ok(crate::music::periods_source().into_bytes()),
        "art-sheet-0.bin" => crate::art::sheet05().map(|s| s[..0x2000].to_vec()),
        "art-sheet-1.bin" => crate::art::sheet05().map(|s| s[0x2000..].to_vec()),
        "font-sheet-0.bin" => crate::font::sheet().map(|s| s[..0x2000].to_vec()),
        "font-sheet-1.bin" => crate::font::sheet().map(|s| s[0x2000..].to_vec()),
        _ => loader(&dir)(name),
    };
    let out = gc_asm::assemble("main.s", &src, &load).map_err(errors)?;
    if out.image.len() > KERNEL_SIZE {
        return Err(format!("the kernel is {} bytes, more than 256 KiB", out.image.len()));
    }
    let mut kernel = vec![0xFF; KERNEL_SIZE];
    for (i, (&b, &used)) in out.image.iter().zip(&out.used).enumerate() {
        if used {
            kernel[i] = b;
        }
    }
    let mut internal = out.internal.clone();
    if internal.len() > INTERNAL_SIZE {
        return Err(format!("the internal ROM is {} bytes, more than 4 KiB", internal.len()));
    }
    internal.resize(INTERNAL_SIZE, 0xFF);
    Ok(Images { internal, kernel, symbols: out.symbols })
}

/// The probe cart's test pattern for image bank $12: 256 lines of 64 bytes, every pen, and no
/// two lines alike, so a blit from the wrong place shows.
pub fn pattern() -> Vec<u8> {
    (0..0x4000u32)
        .map(|i| {
            let (line, x) = (i / 64, i % 64);
            ((line.wrapping_mul(37) ^ x.wrapping_mul(11) ^ (line >> 3)) & 0xFF) as u8
        })
        .collect()
}

/// Compressed streams for probe 56, each decoding to 8000 bytes (a 160 x 200 image): the cost of
/// a code depends on its kind, so each kind gets a stream of its own. `kind`: lit (all
/// literals), short (3-byte runs), long40 / long41 / long320 / long1000 (C0 lo hi v runs: one a
/// column, across columns, high byte 1, few), mix (literal, then a
/// 3-byte run, alternating: the Internet title globe's makeup), max (63-byte runs).
pub fn rle_stream(kind: &str) -> Result<Vec<u8>, String> {
    let val = |i: u32| ((i.wrapping_mul(37) ^ (i >> 3) ^ (i >> 7)) & 0xFF) as u8;
    let mut v = Vec::new();
    // A run of n: the short form (C1-FF) below 64 unless `long`, else C0 lo hi.
    let code = |v: &mut Vec<u8>, n: u32, i: u32, long: bool| {
        if n < 64 && !long { v.push(0xC0 | n as u8) } else { v.extend([0xC0, n as u8, (n >> 8) as u8]) }
        v.push(val(i));
    };
    let run = |v: &mut Vec<u8>, n: u32, i: u32| code(v, n, i, false);
    match kind {
        "lit" => (0..8000).for_each(|i| v.push(val(i) & 0x7F)),
        "short" => { for i in 0..2666 { run(&mut v, 3, i) } run(&mut v, 2, 2666) }
        "long40" => for i in 0..200 { code(&mut v, 40, i, true) },
        "long1000" => for i in 0..8 { run(&mut v, 1000, i) },
        "long41" => { for i in 0..195 { code(&mut v, 41, i, true) } code(&mut v, 5, 195, true) }
        "long320" => for i in 0..25 { code(&mut v, 320, i, true) },
        "mix" => for i in 0..2000 { v.push(val(i) & 0x7F); run(&mut v, 3, i) },
        "max" => { for i in 0..126 { run(&mut v, 63, i) } run(&mut v, 62, 126) }
        _ => return Err(format!("rle_stream: no stream kind {kind}")),
    }
    Ok(v)
}

/// The probe cart and the CPU addresses of its `pre` and `post` labels.
pub struct Probe {
    pub rom: Vec<u8>,
    pub pre: u16,
    pub post: u16,
    pub wait: u16,
}

pub fn probe_cart() -> Result<Probe, String> {
    let dir = root().join("probes");
    let src = std::fs::read_to_string(dir.join("probe.s")).map_err(|e| format!("probes/probe.s: {e}"))?;
    let load = |name: &str| {
        match name {
            "pattern.bin" => Ok(pattern()),
            "mixer-tune.bin" => std::fs::read_to_string(dir.join("mixer-tune.txt"))
                .map_err(|e| format!("probes/mixer-tune.txt: {e}"))
                .and_then(|t| crate::music::parse("probes/mixer-tune.txt", &t))
                .and_then(|t| crate::music::binary(&t)),
            n if n.starts_with("rle_") => rle_stream(n.trim_start_matches("rle_").trim_end_matches(".bin")),
            _ => loader(&dir)(name),
        }
    };
    let out = gc_asm::assemble("probe.s", &src, &load).map_err(errors)?;
    let sym = |n: &str| {
        out.symbols
            .iter()
            .find(|(s, _)| s == n)
            .map(|(_, s)| s.value as u16)
            .ok_or_else(|| format!("probe.s has no `{n}`"))
    };
    let (pre, post, wait) = (sym("pre")?, sym("post")?, sym("wait")?);
    use gc_pack::{Header, HEADER_LEN};
    let mut name = *b"         ";
    name[..5].copy_from_slice(b"PROBE");
    let header = Header {
        unknown0: 0,
        entry_bank: 0x20,
        entry_addr: 0x4020,
        flags: gc_pack::flags::SLOT1 | gc_pack::flags::SLOT2,
        icon: gc_pack::Icon::None,
        name,
        program_id: 0,
        checksum: 0,
    };
    let body = &out.image[HEADER_LEN.min(out.image.len())..];
    let used = &out.used;
    let size = gc_pack::ChipSize::K256;
    let rom = gc_pack::pack_with(&header, body, size, |o| !used.get(o).copied().unwrap_or(false))
        .map_err(|e| e.to_string())?;
    Ok(Probe { rom, pre, post, wait })
}
