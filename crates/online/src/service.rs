//! The score and board service: the far end of a High scores call (docs/apps.md, "Online
//! scores") and of a Board call (docs/apps.md, "Board").
//!
//! Score protocol, version 1. The console sends `SCORES 1`, then `PUT|id|initials|score|name`
//! lines, `GET|id` lines and `BYE`, each ended with CR. The service answers `OK ...`, `OK` or
//! `ERR ...`, and for `GET` up to five `ROW|place|initials|score` lines, best first, then `END`.
//! It keeps one row per game and initials (the best), ranks a cart's free-text score by the
//! number its digits make (highest first) and Mines' times lowest first.
//!
//! Board protocol, version 1. The console sends `BOARD 1`, `READ|first` (two digits) and
//! `POST|name|text`, each ended with CR, and `BYE`. The service answers `OK BOARD 1`; for `READ`
//! up to four posts, newest first from the `first`th (0 is the newest), each a `P|name|date`
//! line and one or two `T|row` lines, then `END|total` (two digits); for `POST` `OK`, or `ERR
//! reason`. Every line it sends is at most 31 characters, which is all the console reads.

use std::collections::BTreeMap;

use gc_host::link::modem::Remote;

/// Rows a `GET` returns.
pub const ROWS: usize = 5;
/// The console reads at most this many characters of a line; longer fields are cut to fit.
pub const LINE_LIMIT: usize = 31;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Row {
    pub initials: String,
    pub score: String,
    /// The game's name as the console sent it (kept for a server's own pages; `GET` doesn't
    /// return it).
    #[allow(dead_code)]
    pub name: String,
}

/// Field widths (docs/apps.md): initials 3, score up to 9, name up to 12; an id is a cart's
/// four hex digits or `MINES`.
const INITIALS: usize = 3;
const SCORE: usize = 9;
const NAME: usize = 12;
const ID: usize = 8;

/// The lists, by game id.
#[derive(Debug, Default)]
pub struct Scores {
    games: BTreeMap<String, Vec<Row>>,
}

impl Scores {
    /// The number a score's digits make (`"  1,200"` is 1200); none for a score without digits.
    fn value(score: &str) -> Option<u64> {
        let digits: String = score.chars().filter(char::is_ascii_digit).take(18).collect();
        digits.parse().ok()
    }

    /// Whether `a` ranks above `b` in game `id`'s list.
    fn better(id: &str, a: &str, b: &str) -> bool {
        match (Self::value(a), Self::value(b)) {
            (Some(x), Some(y)) if id == "MINES" => x < y,
            (Some(x), Some(y)) => x > y,
            (Some(_), None) => true,
            _ => false,
        }
    }

    /// Adds a score, keeping only the best row per game and initials.
    pub fn put(&mut self, id: &str, row: Row) {
        let list = self.games.entry(id.to_owned()).or_default();
        if let Some(old) = list.iter_mut().find(|r| r.initials == row.initials) {
            if Self::better(id, &row.score, &old.score) {
                *old = row;
            }
        } else {
            list.push(row);
        }
        list.sort_by(|a, b| {
            if Self::better(id, &a.score, &b.score) {
                std::cmp::Ordering::Less
            } else if Self::better(id, &b.score, &a.score) {
                std::cmp::Ordering::Greater
            } else {
                std::cmp::Ordering::Equal
            }
        });
    }

    /// Game `id`'s best rows.
    pub fn get(&self, id: &str) -> &[Row] {
        self.games.get(id).map(|l| &l[..l.len().min(ROWS)]).unwrap_or_default()
    }
}

/// Posts a `READ` returns, text rows in each post, and characters in a row.
pub const PAGE: usize = 4;
pub const TEXT_ROWS: usize = 2;
pub const TEXT_COLS: usize = 28;
/// Longest post text and name, and the posts kept (the oldest drop off); `END|total` is two digits.
pub const POST_MAX: usize = TEXT_ROWS * TEXT_COLS;
pub const NAME_MAX: usize = 10;
pub const KEPT: usize = 99;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Post {
    pub name: String,
    /// `YYYY-MM-DD`, the service's day when the post came in.
    pub date: String,
    pub text: String,
}

/// The bulletin board: posts, oldest first.
#[derive(Debug, Default)]
pub struct Board {
    posts: Vec<Post>,
}

impl Board {
    /// Checks and adds a post. The text loses the spaces at its ends, and a `|` in it becomes `/`.
    /// `Err` is the reason the service gives (`ERR reason`).
    pub fn post(&mut self, name: &str, text: &str, date: &str, clean: bool) -> Result<(), &'static str> {
        let printable = |s: &str| s.bytes().all(|b| (0x20..=0x7E).contains(&b));
        if !clean || !printable(name) || !printable(text) {
            return Err("chars");
        }
        let name = name.trim();
        let text = text.trim().replace('|', "/");
        if name.is_empty() || name.len() > NAME_MAX {
            return Err("name");
        }
        if text.is_empty() {
            return Err("empty");
        }
        if text.len() > POST_MAX {
            return Err("long");
        }
        self.posts.push(Post { name: name.to_owned(), date: date.to_owned(), text });
        if self.posts.len() > KEPT {
            self.posts.remove(0);
        }
        Ok(())
    }

    pub fn total(&self) -> usize {
        self.posts.len()
    }

    /// The page of posts from the `first`th newest.
    pub fn page(&self, first: usize) -> Vec<&Post> {
        self.posts.iter().rev().skip(first).take(PAGE).collect()
    }
}

/// A post's text in rows of at most `TEXT_COLS` characters: broken at spaces where it can be,
/// and at the column where a word is too long or the words would need a third row.
pub fn wrap(text: &str) -> Vec<String> {
    let mut rows: Vec<String> = Vec::new();
    for word in text.split(' ').filter(|w| !w.is_empty()) {
        match rows.last_mut() {
            Some(row) if row.len() + 1 + word.len() <= TEXT_COLS => {
                row.push(' ');
                row.push_str(word);
            }
            _ => {
                let mut rest = word;
                while rest.len() > TEXT_COLS {
                    rows.push(rest[..TEXT_COLS].to_owned());
                    rest = &rest[TEXT_COLS..];
                }
                rows.push(rest.to_owned());
            }
        }
    }
    if rows.len() > TEXT_ROWS {
        let flat = text.split(' ').filter(|w| !w.is_empty()).collect::<Vec<_>>().join(" ");
        rows = flat.as_bytes().chunks(TEXT_COLS).map(|c| String::from_utf8_lossy(c).into_owned()).collect();
    }
    rows
}

/// Today as `YYYY-MM-DD` from the system clock (days since 1970 to a civil date).
fn system_date() -> String {
    let days = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() / 86_400)
        .unwrap_or(0) as i64;
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + i64::from(month <= 2);
    format!("{year:04}-{month:02}-{day:02}")
}

/// One call's state, with the lists kept across calls.
#[derive(Debug, Default)]
pub struct Service {
    pub scores: Scores,
    pub board: Board,
    /// The date posts get, `YYYY-MM-DD`; the system's day if none is set (tests set one).
    pub date: Option<String>,
    /// Every line received, for tests and logs.
    pub log: Vec<String>,
    line: Vec<u8>,
    out: Vec<u8>,
    hello: bool,
    /// The line being received had a byte outside `20-7E`.
    dirty: bool,
}

/// A line as the console can show it: each byte outside `20-7E` as `?` (fields are split on
/// `|` afterwards, so a `|` stays a separator).
fn clean(bytes: &[u8]) -> String {
    bytes.iter().map(|&b| if (0x20..=0x7E).contains(&b) { b as char } else { '?' }).collect()
}

impl Service {
    fn send(&mut self, line: &str) {
        self.out.extend_from_slice(line.as_bytes());
        self.out.extend_from_slice(b"\r\n");
    }

    /// Answers one line from the console.
    pub fn line(&mut self, line: &str) {
        self.log.push(line.to_owned());
        let fields: Vec<&str> = line.split('|').collect();
        match fields[0] {
            _ if line.starts_with("SCORES") => {
                if line == "SCORES 1" {
                    self.hello = true;
                    self.send("OK SCORES 1");
                } else {
                    self.send("ERR version");
                }
            }
            _ if line.starts_with("BOARD") => {
                if line == "BOARD 1" {
                    self.hello = true;
                    self.send("OK BOARD 1");
                } else {
                    self.send("ERR version");
                }
            }
            _ if !self.hello => self.send("ERR hello first"),
            "READ" if fields.len() == 2 && fields[1].len() <= 3 && fields[1].bytes().all(|b| b.is_ascii_digit()) => {
                let first: usize = fields[1].parse().unwrap_or(0);
                let mut lines = Vec::new();
                for p in self.board.page(first) {
                    lines.push(format!("P|{}|{}", p.name, p.date));
                    lines.extend(wrap(&p.text).into_iter().map(|r| format!("T|{r}")));
                }
                lines.push(format!("END|{:02}", self.board.total()));
                for l in lines {
                    debug_assert!(l.len() <= LINE_LIMIT, "{l}");
                    self.send(&l);
                }
            }
            "POST" if line.splitn(3, '|').count() == 3 => {
                let mut f = line.splitn(3, '|').skip(1);
                let (name, text) = (f.next().unwrap_or(""), f.next().unwrap_or(""));
                let date = self.date.clone().unwrap_or_else(system_date);
                match self.board.post(name, text, &date, !self.dirty) {
                    Ok(()) => self.send("OK"),
                    Err(why) => self.send(&format!("ERR {why}")),
                }
            }
            "PUT" if fields.len() == 5 => {
                let (id, ini, score, name) = (fields[1], fields[2], fields[3], fields[4]);
                if id.is_empty() || id.len() > ID || ini.len() != INITIALS || score.len() > SCORE || name.len() > NAME {
                    self.send("ERR fields");
                    return;
                }
                let row = Row { initials: ini.to_owned(), score: score.to_owned(), name: name.to_owned() };
                self.scores.put(id, row);
                self.send("OK");
            }
            "GET" if fields.len() == 2 => {
                let rows: Vec<String> = self
                    .scores
                    .get(fields[1])
                    .iter()
                    .enumerate()
                    .map(|(i, r)| {
                        // Fields are checked on PUT, so the line fits the console's 31 characters.
                        let l = format!("ROW|{}|{}|{}", i + 1, r.initials, r.score);
                        debug_assert!(l.len() <= LINE_LIMIT);
                        l
                    })
                    .collect();
                for r in rows {
                    self.send(&r);
                }
                self.send("END");
            }
            "BYE" => {} // nothing needed: the console hangs up
            _ => self.send("ERR what"),
        }
    }
}

impl Remote for Service {
    fn answer(&mut self, _number: &str) -> bool {
        self.line.clear();
        self.out.clear();
        self.hello = false;
        true
    }

    fn receive(&mut self, byte: u8) {
        match byte {
            b'\r' | b'\n' => {
                if !self.line.is_empty() {
                    self.dirty = self.line.iter().any(|b| !(0x20..=0x7E).contains(b));
                    let line = clean(&std::mem::take(&mut self.line));
                    self.line(&line);
                }
            }
            _ if self.line.len() < 256 => self.line.push(byte),
            _ => {}
        }
    }

    fn poll(&mut self, out: &mut Vec<u8>) -> bool {
        out.append(&mut self.out);
        false
    }

    fn hang_up(&mut self) {
        self.line.clear();
        self.out.clear();
        self.hello = false;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn talk(s: &mut Service, lines: &[&str]) -> String {
        for l in lines {
            for &b in l.as_bytes() {
                s.receive(b);
            }
            s.receive(b'\r');
        }
        let mut out = Vec::new();
        s.poll(&mut out);
        String::from_utf8(out).unwrap()
    }

    #[test]
    fn hello_put_get() {
        let mut s = Service::default();
        s.answer("0");
        assert_eq!(talk(&mut s, &["GET|0917"]), "ERR hello first\r\n");
        assert_eq!(talk(&mut s, &["SCORES 1"]), "OK SCORES 1\r\n");
        talk(&mut s, &["PUT|0917|ABC|   1200|LIGHTS OUT", "PUT|0917|XYZ|  9,000|LIGHTS OUT", "PUT|0917|ABC|    900|LIGHTS OUT"]);
        assert_eq!(talk(&mut s, &["GET|0917"]), "ROW|1|XYZ|  9,000\r\nROW|2|ABC|   1200\r\nEND\r\n");
        assert_eq!(talk(&mut s, &["GET|FFFF"]), "END\r\n");
    }

    #[test]
    fn mines_lowest_first_and_five_rows() {
        let mut s = Service::default();
        s.answer("0");
        talk(&mut s, &["SCORES 1"]);
        for (i, t) in ["090", "010", "050", "030", "070", "020"].iter().enumerate() {
            talk(&mut s, &[&format!("PUT|MINES|A{i}A|{t}|Mines")]);
        }
        let got = talk(&mut s, &["GET|MINES"]);
        assert!(got.starts_with("ROW|1|A1A|010\r\nROW|2|A5A|020\r\n"), "{got}");
        assert_eq!(got.matches("ROW|").count(), 5);
    }

    #[test]
    fn bad_fields_refused_and_bytes_cleaned() {
        let mut s = Service::default();
        s.answer("0");
        talk(&mut s, &["SCORES 1"]);
        assert_eq!(talk(&mut s, &["PUT|0917|ABCDEFGHIJ|1200|X"]), "ERR fields\r\n");
        assert_eq!(talk(&mut s, &["PUT|0917|AB|1234567890|X"]), "ERR fields\r\n");
        for &b in b"PUT|0917|AB\xC3\xA9|1|X" {
            s.receive(b);
        }
        s.receive(b'\r');
        let mut out = Vec::new();
        s.poll(&mut out);
        assert_eq!(out, b"ERR fields\r\n", "two bytes, two ?s: 4 initials");
        assert_eq!(talk(&mut s, &["SCORES"]), "ERR version\r\n");
    }

    #[test]
    fn board_read_post_read() {
        let mut s = Service::default();
        s.date = Some("2026-12-16".into());
        s.answer("0");
        assert_eq!(talk(&mut s, &["READ|00"]), "ERR hello first\r\n");
        assert_eq!(talk(&mut s, &["BOARD 1"]), "OK BOARD 1\r\n");
        assert_eq!(talk(&mut s, &["READ|00"]), "END|00\r\n");
        assert_eq!(talk(&mut s, &["POST|Ann|Hello there"]), "OK\r\n");
        assert_eq!(talk(&mut s, &["POST|Bob| a | b "]), "OK\r\n");
        assert_eq!(
            talk(&mut s, &["READ|00"]),
            "P|Bob|2026-12-16\r\nT|a / b\r\nP|Ann|2026-12-16\r\nT|Hello there\r\nEND|02\r\n"
        );
        assert_eq!(talk(&mut s, &["READ|01"]), "P|Ann|2026-12-16\r\nT|Hello there\r\nEND|02\r\n");
        assert_eq!(talk(&mut s, &["READ|09"]), "END|02\r\n");
    }

    #[test]
    fn board_refuses_bad_posts() {
        let mut s = Service::default();
        s.answer("0");
        talk(&mut s, &["BOARD 1"]);
        assert_eq!(talk(&mut s, &["POST|Ann|   "]), "ERR empty\r\n");
        assert_eq!(talk(&mut s, &["POST||hi"]), "ERR name\r\n");
        assert_eq!(talk(&mut s, &["POST|ABCDEFGHIJK|hi"]), "ERR name\r\n");
        assert_eq!(talk(&mut s, &[&format!("POST|Ann|{}", "x".repeat(57))]), "ERR long\r\n");
        assert_eq!(talk(&mut s, &["POST|Ann"]), "ERR what\r\n");
        for &b in b"POST|Ann|caf\xC3\xA9" {
            s.receive(b);
        }
        s.receive(b'\r');
        let mut out = Vec::new();
        s.poll(&mut out);
        assert_eq!(out, b"ERR chars\r\n");
        assert_eq!(s.board.total(), 0);
        assert_eq!(talk(&mut s, &["BOARD 2"]), "ERR version\r\n");
    }

    #[test]
    fn board_wraps_and_fits_the_console() {
        assert_eq!(wrap("Hello there"), ["Hello there"]);
        assert_eq!(wrap("aaaa bbbb cccc dddd eeee ffff gggg hhhh iiii"), ["aaaa bbbb cccc dddd eeee", "ffff gggg hhhh iiii"]);
        // Three rows of words would not fit: broken at the column instead.
        let long = format!("{} {} {}", "a".repeat(18), "b".repeat(18), "c".repeat(18));
        assert_eq!(wrap(&long).len(), 2);
        assert_eq!(wrap(&"z".repeat(56)), vec!["z".repeat(28), "z".repeat(28)]);
        // The longest line the service sends fits the console's 31 characters.
        let mut s = Service::default();
        s.date = Some("2026-12-16".into());
        s.answer("0");
        talk(&mut s, &["BOARD 1"]);
        talk(&mut s, &[&format!("POST|ABCDEFGHIJ|{}", "w".repeat(56))]);
        let got = talk(&mut s, &["READ|00"]);
        assert!(got.lines().all(|l| l.len() <= LINE_LIMIT), "{got}");
    }

    #[test]
    fn board_keeps_the_newest_99() {
        let mut b = Board::default();
        for i in 0..120 {
            b.post("A", &format!("post {i}"), "2026-12-16", true).unwrap();
        }
        assert_eq!(b.total(), KEPT);
        assert_eq!(b.page(0)[0].text, "post 119");
    }

    #[test]
    fn system_date_looks_like_one() {
        let d = system_date();
        assert_eq!(d.len(), 10);
        assert!(d.starts_with("20"), "{d}");
    }

    #[test]
    fn other_versions_refused() {
        let mut s = Service::default();
        s.answer("0");
        assert_eq!(talk(&mut s, &["SCORES 2"]), "ERR version\r\n");
    }
}
