//! The open BIOS's own art on kernel sheet `DMBR = 05` (kernel image bytes 14000-17FFF),
//! drawn here from plain shapes and our font. Lights Out blits two rectangles of it (spec
//! section 6, Text, "Other kernel images blitted by carts"): a full-screen one, of which only a
//! frame round the board stays visible, and its "enter puzzle number" pop-up. Element
//! positions follow the spec; the look is ours.

use crate::font::{load, Glyph};

/// A 200 x 160 picture in colours 0-3.
struct Canvas {
    px: Vec<[u8; 200]>,
}

impl Canvas {
    fn new() -> Self {
        Canvas { px: vec![[0; 200]; 160] }
    }
    fn fill(&mut self, x: usize, y: usize, w: usize, h: usize, c: u8) {
        for row in &mut self.px[y..y + h] {
            row[x..x + w].iter_mut().for_each(|p| *p = c);
        }
    }
    fn frame(&mut self, x: usize, y: usize, w: usize, h: usize, c: u8) {
        self.fill(x, y, w, 1, c);
        self.fill(x, y + h - 1, w, 1, c);
        self.fill(x, y, 1, h, c);
        self.fill(x + w - 1, y, 1, h, c);
    }
    fn glyph(&mut self, g: &Glyph, x: usize, y: usize, c: u8) {
        for (dy, row) in g.iter().enumerate() {
            for (dx, &ink) in row.iter().enumerate() {
                if ink {
                    self.px[y + dy][x + dx] = c;
                }
            }
        }
    }
}

/// Put screen pixel (x, y) of `c` at sheet line x + dl, position y + dp.
fn place(sheet: &mut [u8], c: &Canvas, x0: usize, y0: usize, w: usize, h: usize, dl: isize, dp: isize) {
    for y in y0..y0 + h {
        for x in x0..x0 + w {
            let (l, p) = ((x as isize + dl) as usize, (y as isize + dp) as usize);
            let i = l * 64 + p / 4;
            let shift = 6 - 2 * (p % 4);
            sheet[i] = (sheet[i] & !(3 << shift)) | (c.px[y][x] << shift);
        }
    }
}

pub fn sheet05() -> Result<Vec<u8>, String> {
    let font = load("font8.txt")?;
    let ch = |c: char| font.get(&(c as u8)).cloned().unwrap_or_default();
    let mut sheet = vec![0u8; 0x4000];

    // Full screen: a frame round the board (the cart covers the rest in the same frame).
    let mut full = Canvas::new();
    full.fill(0, 0, 200, 160, 1);
    full.frame(0, 0, 157, 160, 3);
    full.frame(2, 2, 153, 156, 2);
    place(&mut sheet, &full, 0, 0, 200, 160, 0, 0x44);

    // The pop-up, 89 x 85 at screen (61, 16).
    let mut pop = Canvas::new();
    pop.fill(61, 16, 89, 85, 1);
    pop.frame(61, 16, 89, 85, 3);
    pop.fill(73, 17, 73, 13, 3); // title strip: "PUZZLE NO."
    for (i, c) in "PUZZLE NO.".chars().enumerate() {
        pop.glyph(&ch(c), 80 + 6 * i, 20, 0);
    }
    pop.fill(62, 18, 11, 11, 0); // close box with a cross
    pop.frame(62, 18, 11, 11, 3);
    for i in 2..9 {
        pop.px[18 + i][62 + i] = 3;
        pop.px[18 + i][62 + 10 - i] = 3;
    }
    pop.fill(75, 33, 56, 29, 0); // the number display: plain colour 0 inside
    pop.frame(75, 33, 56, 29, 3);
    pop.frame(76, 34, 54, 27, 2);
    // Digit keys 1-5 and 6-0, each kept inside its touch cell (x 61.5 + 15.4c).
    for (row, digits) in ["12345", "67890"].iter().enumerate() {
        for (k, d) in digits.chars().enumerate() {
            let x = (61.5 + 15.4 * k as f64).ceil() as usize + 1;
            let y = 64 + 16 * row + 1;
            pop.fill(x, y, 13, 14, 0);
            pop.frame(x, y, 13, 14, 3);
            pop.glyph(&ch(d), x + 4, y + 3, 3);
        }
    }
    place(&mut sheet, &pop, 61, 16, 89, 85, -57, 57);
    Ok(sheet)
}
