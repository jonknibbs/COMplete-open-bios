//! The score service: the far end of a High scores call (docs/apps.md, "Online scores").
//!
//! Line protocol, version 1. The console sends `SCORES 1`, then `PUT|id|initials|score|name`
//! lines, `GET|id` lines and `BYE`, each ended with CR. The service answers `OK ...`, `OK` or
//! `ERR ...`, and for `GET` up to five `ROW|place|initials|score` lines, best first, then `END`.
//! It keeps one row per game and initials (the best), ranks a cart's free-text score by the
//! number its digits make (highest first) and Mines' times lowest first.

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

/// One call's state, with the lists kept across calls.
#[derive(Debug, Default)]
pub struct Service {
    pub scores: Scores,
    /// Every line received, for tests and logs.
    pub log: Vec<String>,
    line: Vec<u8>,
    out: Vec<u8>,
    hello: bool,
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
            _ if !self.hello => self.send("ERR hello first"),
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
    fn other_versions_refused() {
        let mut s = Service::default();
        s.answer("0");
        assert_eq!(talk(&mut s, &["SCORES 2"]), "ERR version\r\n");
    }
}
