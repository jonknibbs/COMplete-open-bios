//! The built-in font sheet (kernel image bank `DMBR = 06`), laid out as the spec's section 6,
//! Text, "Font sheets" says: mode 0 (8 x 8) on lines 00-3F, mode 1 (8 x 16) on 40-BF, mode 2
//! (16 x 16) on C0-FF. Every glyph is ours: the letters come from `assets/font8.txt`, symbols
//! from `assets/font8-symbols.txt` and `assets/font8-mode1.txt`, and box drawing, shades,
//! blocks and accents are made here.

use crate::build::{parse_font, root};
use std::collections::HashMap;

/// A glyph: `h` rows of `w` booleans (ink).
pub(crate) type Glyph = Vec<Vec<bool>>;

pub(crate) fn load(name: &str) -> Result<HashMap<u8, Glyph>, String> {
    let text = std::fs::read_to_string(root().join("assets").join(name)).map_err(|e| format!("assets/{name}: {e}"))?;
    let mut map = HashMap::new();
    for (code, rows) in parse_font(&text)? {
        if rows.len() != 8 || rows.iter().any(|r| r.len() != 8) {
            return Err(format!("{name}: glyph {code:02X} is not 8 x 8"));
        }
        map.insert(code, rows.iter().map(|r| r.bytes().map(|c| c == b'#').collect()).collect());
    }
    Ok(map)
}

fn blank(w: usize, h: usize) -> Glyph {
    vec![vec![false; w]; h]
}

/// Line segments of CP437's box-drawing codes B3-DA: (up, down, left, right), 0 none,
/// 1 single, 2 double.
const BOX: [(u8, [u8; 4]); 40] = [
    (0xB3, [1, 1, 0, 0]), (0xB4, [1, 1, 1, 0]), (0xB5, [1, 1, 2, 0]), (0xB6, [2, 2, 1, 0]),
    (0xB7, [0, 2, 1, 0]), (0xB8, [0, 1, 2, 0]), (0xB9, [2, 2, 2, 0]), (0xBA, [2, 2, 0, 0]),
    (0xBB, [0, 2, 2, 0]), (0xBC, [2, 0, 2, 0]), (0xBD, [2, 0, 1, 0]), (0xBE, [1, 0, 2, 0]),
    (0xBF, [0, 1, 1, 0]), (0xC0, [1, 0, 0, 1]), (0xC1, [1, 0, 1, 1]), (0xC2, [0, 1, 1, 1]),
    (0xC3, [1, 1, 0, 1]), (0xC4, [0, 0, 1, 1]), (0xC5, [1, 1, 1, 1]), (0xC6, [1, 1, 0, 2]),
    (0xC7, [2, 2, 0, 1]), (0xC8, [2, 0, 0, 2]), (0xC9, [0, 2, 0, 2]), (0xCA, [2, 0, 2, 2]),
    (0xCB, [0, 2, 2, 2]), (0xCC, [2, 2, 0, 2]), (0xCD, [0, 0, 2, 2]), (0xCE, [2, 2, 2, 2]),
    (0xCF, [1, 0, 2, 2]), (0xD0, [2, 0, 1, 1]), (0xD1, [0, 1, 2, 2]), (0xD2, [0, 2, 1, 1]),
    (0xD3, [2, 0, 0, 1]), (0xD4, [1, 0, 0, 2]), (0xD5, [0, 1, 0, 2]), (0xD6, [0, 2, 0, 1]),
    (0xD7, [2, 2, 1, 1]), (0xD8, [1, 1, 2, 2]), (0xD9, [1, 0, 1, 0]), (0xDA, [0, 1, 0, 1]),
];

fn box_glyph(seg: [u8; 4], w: usize, h: usize) -> Glyph {
    let mut g = blank(w, h);
    let (cx, cy) = (3usize, h / 2 - 1);
    let [up, down, left, right] = seg;
    // Vertical lines run to the far line of a double horizontal, and the other way round.
    let reach_y = |kind: u8| if kind == 2 { 1 } else { 0 };
    let hx = left.max(right);
    let vy = up.max(down);
    let cols = |kind: u8| if kind == 2 { vec![cx - 1, cx + 1] } else { vec![cx] };
    for x in cols(up.max(down)) {
        if up > 0 {
            for y in 0..=cy + reach_y(hx) {
                g[y][x] = true;
            }
        }
        if down > 0 {
            for y in cy - reach_y(hx)..h {
                g[y][x] = true;
            }
        }
    }
    let rows = |kind: u8| if kind == 2 { vec![cy - 1, cy + 1] } else { vec![cy] };
    for y in rows(left.max(right)) {
        if left > 0 {
            for x in 0..=cx + reach_y(vy) {
                g[y][x] = true;
            }
        }
        if right > 0 {
            for x in cx - reach_y(vy)..w {
                g[y][x] = true;
            }
        }
    }
    g
}

fn shade(level: u8, w: usize, h: usize) -> Glyph {
    (0..h)
        .map(|y| {
            (0..w)
                .map(|x| {
                    let quarter = (x % 4 == 0 && y % 2 == 0) || (x % 4 == 2 && y % 2 == 1);
                    match level {
                        0 => quarter,
                        1 => (x + y) % 2 == 0,
                        _ => !quarter,
                    }
                })
                .collect()
        })
        .collect()
}

fn block(code: u8, w: usize, h: usize) -> Glyph {
    (0..h)
        .map(|y| {
            (0..w)
                .map(|x| match code {
                    0xDB => true,
                    0xDC => y >= h / 2,
                    0xDD => x < w / 2,
                    0xDE => x >= w / 2,
                    _ => y < h / 2,
                })
                .collect()
        })
        .collect()
}

/// Accent marks for rows 0-1 above a letter (x offsets 0-4).
fn accent(kind: char) -> [&'static [usize]; 2] {
    match kind {
        '\'' => [&[3], &[2]],
        '`' => [&[1], &[2]],
        '^' => [&[2], &[1, 3]],
        ':' => [&[], &[1, 3]],
        'o' => [&[1, 2, 3], &[1, 3]],
        '~' => [&[2, 4], &[1, 3]],
        _ => [&[], &[]],
    }
}

/// Accented letters: (code, base letter, accent; ',' = cedilla).
const ACCENTED: [(u8, u8, char); 31] = [
    (0x80, b'C', ','), (0x81, b'u', ':'), (0x82, b'e', '\''), (0x83, b'a', '^'), (0x84, b'a', ':'),
    (0x85, b'a', '`'), (0x86, b'a', 'o'), (0x87, b'c', ','), (0x88, b'e', '^'), (0x89, b'e', ':'),
    (0x8A, b'e', '`'), (0x8B, b'i', ':'), (0x8C, b'i', '^'), (0x8D, b'i', '`'), (0x8E, b'A', ' '),
    (0x8F, b'A', ' '), (0x90, b'E', ' '), (0x91, b'a', ' '), (0x92, b'A', ' '), (0x93, b'o', '^'),
    (0x94, b'o', ':'), (0x95, b'o', '`'), (0x96, b'u', '^'), (0x97, b'u', '`'), (0x98, b'y', ':'),
    (0x99, b'O', ' '), (0x9A, b'U', ' '), (0xA0, b'a', '\''), (0xA1, b'i', '\''), (0xA2, b'o', '\''),
    (0xA3, b'u', '\''),
];

/// Mode 1's accented capitals and small letters at B0-BD.
const MODE1_ACCENTED: [(u8, u8, char); 14] = [
    (0xB0, b'A', '^'), (0xB1, b'E', '^'), (0xB2, b'O', '^'), (0xB3, b'A', '`'), (0xB4, b'E', '`'),
    (0xB5, b'O', '`'), (0xB6, b'A', '\''), (0xB7, b'I', '\''), (0xB8, b'U', '\''), (0xB9, b'O', '\''),
    (0xBA, b'a', '~'), (0xBB, b'A', '~'), (0xBC, b'o', '~'), (0xBD, b'O', '~'),
];

struct Fonts {
    letters: HashMap<u8, Glyph>,
    symbols: HashMap<u8, Glyph>,
    mode1: HashMap<u8, Glyph>,
}

impl Fonts {
    fn letter(&self, c: u8) -> Glyph {
        self.letters.get(&c).cloned().unwrap_or_else(|| blank(8, 8))
    }

    /// A letter with an accent in rows 0-1 (small letters only have room; capitals keep none).
    fn accented(&self, base: u8, kind: char) -> Glyph {
        let mut g = self.letter(base);
        if kind == ',' {
            g[7][2] = true;
        } else if base.is_ascii_lowercase() && kind != ' ' {
            g[0] = vec![false; 8];
            g[1] = vec![false; 8];
            for (row, xs) in accent(kind).iter().enumerate() {
                for &x in *xs {
                    g[row][x] = true;
                }
            }
        }
        g
    }

    /// Rotated half a turn within the 5 x 7 letter box (for the inverted ? and !).
    fn turned(&self, c: u8) -> Glyph {
        let g = self.letter(c);
        let mut out = blank(8, 8);
        for y in 0..7 {
            for x in 0..5 {
                out[y][x] = g[6 - y][4 - x];
            }
        }
        out
    }

    /// Mode 0's glyph for code c (8 x 8).
    fn mode0(&self, c: u8) -> Glyph {
        if let Some(g) = self.symbols.get(&c) {
            return g.clone();
        }
        if let Some(&(_, base, kind)) = ACCENTED.iter().find(|e| e.0 == c) {
            return self.accented(base, kind);
        }
        if let Some(&(_, seg)) = BOX.iter().find(|e| e.0 == c) {
            return box_glyph(seg, 8, 8);
        }
        match c {
            0x20..=0x7E => self.letter(c),
            0x9E => self.letter(b'P'),
            0x9F => self.letter(b'f'),
            0xA4 => self.accented(b'n', '~'),
            0xA5 => self.letter(b'N'),
            0xA6 => self.letter(b'a'),
            0xA7 => self.letter(b'o'),
            0xA8 => self.turned(b'?'),
            0xAD => self.turned(b'!'),
            0xA9 | 0xAA => {
                let mut g = blank(8, 8);
                for x in 0..5 {
                    g[3][x] = true;
                }
                let x = if c == 0xA9 { 0 } else { 4 };
                g[4][x] = true;
                g[5][x] = true;
                g
            }
            0xB0..=0xB2 => shade(c - 0xB0, 8, 8),
            0xDB..=0xDF => block(c, 8, 8),
            _ => blank(8, 8),
        }
    }

    /// Mode 1's glyph for code c (8 x 16): mode 0's, rows doubled, but for its own codes.
    fn mode1(&self, c: u8) -> Glyph {
        if let Some(&(_, seg)) = BOX.iter().find(|e| e.0 == c && (0xC0..=0xDA).contains(&c)) {
            return box_glyph(seg, 8, 16);
        }
        let single = |code: u8| box_glyph(BOX.iter().find(|e| e.0 == code).unwrap().1, 8, 16);
        match c {
            0xDB => return single(0xDA),
            0xDC => return single(0xBF),
            0xDD => return single(0xB3),
            0xDE => return single(0xC4),
            _ => {}
        }
        if let Some(&(_, base, kind)) = MODE1_ACCENTED.iter().find(|e| e.0 == c) {
            if base.is_ascii_uppercase() {
                // The accent in rows 0-1, the capital's seven rows doubled below it.
                let mut g = blank(8, 16);
                for (row, xs) in accent(kind).iter().enumerate() {
                    for &x in *xs {
                        g[row][x] = true;
                    }
                }
                let letter = self.letter(base);
                for y in 2..16 {
                    g[y] = letter[(y - 2) / 2].clone();
                }
                return g;
            }
            return double(&self.accented(base, kind));
        }
        let g8 = match c {
            0x01 => self.mode0(0x10),
            0x02 => self.mode0(0x11),
            0x03 => self.mode0(0x1F),
            _ => match self.mode1.get(&c) {
                Some(g) => g.clone(),
                None => self.mode0(c),
            },
        };
        double(&g8)
    }
}

fn double(g: &Glyph) -> Glyph {
    (0..16).map(|y| g[y / 2].clone()).collect()
}

/// Mode 2's index of code c, or None where the index lands outside the mode-2 glyphs.
fn mode2_char(i: u8) -> Option<u8> {
    match i {
        0x00..=0x09 => Some(b'0' + i),
        0x0A..=0x23 => Some(b'A' + i - 0x0A),
        0x24..=0x3D => Some(b'a' + i - 0x24),
        _ => None,
    }
}

/// The 16 KiB sheet: line L is 64 bytes at L x 64, position P in byte P / 4, bits 7-6 first.
pub fn sheet() -> Result<Vec<u8>, String> {
    let fonts = Fonts { letters: load("font8.txt")?, symbols: load("font8-symbols.txt")?, mode1: load("font8-mode1.txt")? };
    let mut out = vec![0u8; 0x4000];
    let mut put = |line: usize, pos: usize, g: &Glyph| {
        for (y, row) in g.iter().enumerate() {
            for (x, &ink) in row.iter().enumerate() {
                if ink {
                    let (l, p) = (line + x, pos + y);
                    out[l * 64 + p / 4] |= 0xC0 >> (2 * (p % 4));
                }
            }
        }
    };
    for c in 0..=255u8 {
        let c_ = c as usize;
        put(8 * (c_ / 32), 8 * (c_ % 32), &fonts.mode0(c));
        put(0x40 + 8 * (c_ / 16), 16 * (c_ % 16), &fonts.mode1(c));
    }
    for i in 0..0x40u8 {
        if let Some(ch) = mode2_char(i) {
            let g = fonts.letter(ch);
            let big: Glyph = (0..16).map(|y| (0..16).map(|x| g[y / 2][x / 2]).collect()).collect();
            let i_ = i as usize;
            put(0xC0 + 16 * (i_ / 16), 16 * (i_ % 16), &big);
        }
    }
    Ok(out)
}
