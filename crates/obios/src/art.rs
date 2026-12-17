//! The open BIOS's own art on kernel sheet `DMBR = 05` (kernel image bytes 14000-17FFF),
//! drawn here from plain shapes and our font. Lights Out blits two rectangles of it (spec
//! section 6, Text, "Other kernel images blitted by carts"): a full-screen one, of which only a
//! frame round the board stays visible, and its "enter puzzle number" pop-up. Element
//! positions follow the spec; the look is ours. The menu uses a third picture of its own, for
//! an empty slot.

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

    // The menu's picture for an empty slot, 64 x 64 at sheet line 0, position 0 (free: the
    // pictures above start at position 0x44): a cart drawn in dashes, in the light shades, and
    // an arrow pointing into the slot. menu.s blits it as it blits a cart's icon.
    let mut empty = Canvas::new();
    // The cart: a dashed outline with its top right corner cut, 36 x 44 at (14, 16).
    let (x0, y0, x1, y1, cut) = (14i32, 16i32, 49i32, 59i32, 7i32);
    let mut outline: Vec<(i32, i32)> = Vec::new();
    outline.extend((x0..=x1 - cut).map(|x| (x, y0)));
    outline.extend((1..=cut).map(|i| (x1 - cut + i, y0 + i)));
    outline.extend((y0 + cut + 1..=y1).map(|y| (x1, y)));
    outline.extend((x0..x1).rev().map(|x| (x, y1)));
    outline.extend((y0 + 1..y1).rev().map(|y| (x0, y)));
    for (i, &(x, y)) in outline.iter().enumerate() {
        if i % 5 < 3 {
            empty.px[y as usize][x as usize] = 2;
        }
    }
    empty.fill(19, 23, 22, 17, 1); // the label
    empty.frame(19, 23, 22, 17, 2);
    for y in [46, 49, 52] {
        empty.fill(23, y, 18, 1, 1); // grip lines
    }
    // The arrow: a shaft and a head, pointing down into the cart.
    empty.fill(30, 1, 4, 6, 2);
    for (i, y) in (7..13).enumerate() {
        let half = 6 - i;
        empty.fill(32 - half, y, 2 * half, 1, 2);
    }
    place(&mut sheet, &empty, 0, 0, 64, 64, 0, 0);
    Ok(sheet)
}
