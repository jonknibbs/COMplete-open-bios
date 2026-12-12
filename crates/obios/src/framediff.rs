//! `obios framediff REF OTHER [--from N] [--shift D] [--exact] [--skip K]`: where two runs' frames
//! part.
//!
//! REF and OTHER are `gc-cli run --dump-frames` files (200 × 160 pen bytes a frame) written with
//! the same `--dump-from N`, so their first frame is N + 1. OTHER may run a few frames behind or
//! ahead of REF (a later tap); its frames are matched to REF's at the shift within 3 of D that
//! leaves the fewest differing frames over REF's frames K..K + 670 (ties go to the shift nearest
//! D); `--exact` uses D itself. The first K frames of REF are not compared (a later tap leaves
//! them on the start screen). If OTHER ends before REF (a run that stopped early), its first
//! missing frame counts as differing in every pixel, so a crash never passes as `-`.
//!
//! Prints one line: `shift=+S first=F px=P apart=A`, where F is REF's first frame that differs
//! (`-` if none), P how many of its 32,000 pixels differ, and A the first frame of 30 in a row
//! that each differ in more than 5% of the screen (`-` if none). Frames are numbered as in
//! `--frames`. Used by `tools/noise-floor.sh`.

const FRAME: usize = 200 * 160;
const APART_PX: usize = FRAME / 20;
const APART_RUN: usize = 30;
const ALIGN_LEN: usize = 670;

fn frame(buf: &[u8], i: usize) -> &[u8] {
    &buf[i * FRAME..(i + 1) * FRAME]
}

fn px(a: &[u8], b: &[u8]) -> usize {
    a.iter().zip(b).filter(|(x, y)| x != y).count()
}

pub fn cmd_framediff(args: &[String]) -> Result<bool, String> {
    let mut files = Vec::new();
    let (mut from, mut shift, mut skip, mut exact) = (0i64, 0i64, 29usize, false);
    let mut it = args.iter();
    while let Some(a) = it.next() {
        let mut num = |name: &str| -> Result<i64, String> {
            it.next()
                .and_then(|v| v.parse().ok())
                .ok_or_else(|| format!("framediff: {name} needs a number"))
        };
        match a.as_str() {
            "--from" => from = num("--from")?,
            "--shift" => shift = num("--shift")?,
            "--skip" => skip = num("--skip")?.max(0) as usize,
            "--exact" => exact = true,
            _ => files.push(a.clone()),
        }
    }
    let [r, o] = files.as_slice() else {
        return Err("usage: obios framediff REF OTHER [--from N] [--shift D] [--exact] [--skip K]".into());
    };
    let read = |p: &String| std::fs::read(p).map_err(|e| format!("{p}: {e}"));
    let (a, b) = (read(r)?, read(o)?);
    let (na, nb) = ((a.len() / FRAME) as i64, (b.len() / FRAME) as i64);
    if na == 0 || nb == 0 {
        return Err("framediff: a dump holds no frames".into());
    }
    let pair = |i: i64, d: i64| (0..nb).contains(&(i + d)).then(|| (frame(&a, i as usize), frame(&b, (i + d) as usize)));

    let end = (skip + ALIGN_LEN).min(na as usize) as i64;
    let width = if exact { 0 } else { 3 };
    let d = (shift - width..=shift + width)
        .min_by_key(|&d| {
            let misses = (skip as i64..end).filter(|&i| pair(i, d).map_or(true, |(x, y)| x != y)).count();
            (misses, (d - shift).abs(), d)
        })
        .unwrap_or(shift);

    let (mut first, mut first_px, mut apart, mut run) = (None, 0, None, 0);
    for i in skip as i64..na {
        let Some((x, y)) = pair(i, d) else {
            // OTHER stopped early: its missing frames differ everywhere.
            if first.is_none() {
                first = Some(i);
                first_px = FRAME;
            }
            if apart.is_none() {
                apart = Some(i);
            }
            break;
        };
        if x == y {
            run = 0;
            continue;
        }
        let n = px(x, y);
        if first.is_none() {
            first = Some(i);
            first_px = n;
        }
        run = if n > APART_PX { run + 1 } else { 0 };
        if run == APART_RUN && apart.is_none() {
            apart = Some(i + 1 - APART_RUN as i64);
        }
    }
    let show = |v: Option<i64>| v.map_or("-".to_string(), |i| (i + from + 1).to_string());
    println!("shift={d:+} first={} px={first_px} apart={}", show(first), show(apart));
    Ok(true)
}
