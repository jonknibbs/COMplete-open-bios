# Apps

The open BIOS's own programs (`docs/plan.md` section 6, item 7). They are new designs, drawn
from scratch, and copy nothing from the console's own apps.

## How an app runs

Press **Menu** in the main menu, or touch `M APPS` on its help line, to open the apps
screen. **Up**/**Down** choose, **A** or a touch on the row opens one, and **B** goes back.

Each app has its own kernel bank and runs at MMU3 (`6000-7FFF`). The shell's bank 3 stays at
MMU4, so the app draws and reads events with the shell's helpers in `bios/menu.s`
(`draw_char`, `draw_glyph`, `draw_string`, `draw_dec2`, `box`, `bar`, `next_event`, `refresh`).
An app ends by jumping to `apps` (`bios/apps.s`). To add one, give it a bank in `defs.s`,
include its source in `main.s` at `.org $6000`, and add a row to `app_table` in `apps.s`.

No cart runs while an app does, so an app may use the cart's on-chip RAM `022C-02FF` and
`0310-037F`. The shell keeps `0300-030F`, and the stack grows down from `03FF`: Mines' deepest
path (a dig that floods, through the drawing services and an interrupt) reaches about `0390`, so
`0380-03FF` is left to it.

`0208-022B` is the menu music's RAM (`MUS` in `bios/defs.s`). The music plays on from the apps
list into every app, so an app must leave this block alone (each app's sources stop the build if
its RAM starts below `MUS_END`) and must not write the sound generators' registers or the wave
RAM while `MUS_STATE` (`0208`) is `01`. For a key click, call `mus_click` while the music is
armed and `svc_click` otherwise, as `next_event_with` does: the click sample would silence the
notes. While an app runs, `ACTIVE_APP` (`0168`) is `01`; `apps_back` puts it back to `00`. Use
`apps_back`, not `apps`, to leave an app.

Saved games over the link (`bios/savelink.s`, in the link test's bank `15`) is a shell screen,
not an app, but it uses the same kind of RAM: its state at `0330-0335`, the link's rings at
`0240-02DF` (as the Terminal's), and `4C`'s scratch record `FC20-FC5F` for a record coming in.
The music plays on while the link is on, as it does on the Test screen.

Only the D-pad should auto-repeat in an app. Call `next_event_with` with `r0 = 00` (no repeat)
after any other event, so that holding A, B or a touch acts once and doesn't carry into the
next screen; `next_event` turns repeat on.

Apps don't write extended RAM below `FEE2`, which holds carts' data (High scores reads the save
records there, never writes them). `FEE0-FEE1` is left alone: the console's BIOS keeps a score
there (spec 1.7). Battery bytes from `FEE2` up are the open BIOS's own; see "Battery RAM" below.

| Bank | App | Source |
|---|---|---|
| `0E` | High scores, with online scores; and the Board, which shares its link code | `bios/scores.s`, `bios/online.s`, `bios/board.s` |
| 9 | Mines | `bios/mines.s` |
| `0F` | Terminal | `bios/term.s` |
| `11` | Clock | `bios/clock.s` |
| `10` | Calculator | `bios/calc.s` |

Free banks: `18-1E` (`12` is the intro, `13-14` its voice, `15` the link test and saves over the link, `16` Lights Out's samples, `17` the music). The on-screen keyboard (`bios/keys.s`) is in the shell's bank 3, so any app can call it.

Three things to know when writing an app:

- **VRAM can't be read back by the CPU.** Draw whole glyphs or rectangles. To change part of
  the screen, redraw it, or copy it with DMA (`5C`, with `DMVP` picking the pages).
- **Waiting for events blocks the link.** `2F`'s wait halts with the UART interrupt masked,
  then puts `IR0` back as it was (spec 6, `2F`), so a transmit-empty request that falls due
  meanwhile is lost and sending stalls. An app that uses the link polls instead (`00BD` bit 2).
- **`next_event_with` writes the whole of `00BD`.** In a polling loop that keeps clearing bit
  3 (a scan is due), and no key is ever seen. Set or clear single bits instead, as the
  Terminal's `tm_event` does.

## Battery RAM

| Bytes | Holds |
|---|---|
| `FEE2-FEE3` | `"HS"` once the shell has set up the score table (at power-on, `hs_init` in `bios/apps.s`) |
| `FEE4-FEE6` | The last initials entered, the default for the next ones (`AAA` at first) |
| `FEE7-FF09` | Mines' top 5, best first, 7 bytes each: initials (3; first byte `00` = empty), seconds' hundreds, the rest (0-99), date |
| `FF0A-FFE5` | Ten game entries of 22 bytes: game id (`0000` free), the date it last opened its save record, its score text when last seen on the Scores screen (9), the score before that (9). Texts are `00`-padded |
| `FFE6-FFEF` | Your name (see "Your name" below): up to 10 characters `20-7E`, the first not a space, then `00`s. Anything else counts as no name, and the shell clears it |
| `FFF0-FFF4` | Settings (`bios/menu.s`) |
| `FFF5` | The Clock's hours: `01` 12-hour, anything else 24-hour (cleared with the settings when they are first set up) |
| `FFF6` | Settings, "Start-up intro": `01` the intro is off, anything else it plays (cleared to `00`, on, when the settings are first set up; a value above `01` is cleared when they are read) |
| `FFF7` | Settings, "Music": `00` the first tune in `assets/music/` (Ambient), `01` the menu music is off, `02` and up the other tunes in order (cleared to `00` when the settings are first set up; a value past the last tune is cleared when they are read) |

A cold-start reformat (silent, or B at the keep-or-clear prompt; `bios/store.s`, spec 1.7) zeroes `FEE0-FEE1` and the table `FEE2-FFE5` (the shell sets it up again) and keeps `FFE6-FFFF` (name and settings).

A date is a word: the clock's year (0-99, from 1980) in bits 9-15, month in 5-8, day in 0-4;
`0000` is none. `hs_date` (`bios/system.s`, kernel bank 2) gives today's.

When the table is first set up, a best time an older open BIOS kept for Mines (`FFF8` = `"M"`,
time at `FFF9-FFFA`) becomes Mines' first entry, with initials `---`, and `FFF8` is cleared.

The save-record service `4C` also writes here. After it finds or makes a game's record, it
puts today's date on that game's entry, making the entry if there is none (a free one, else
one whose game no longer has a record). It does this only once the table is set up, and only
for a game id other than `0000`. This is the open BIOS's own addition, which carts can't see:
spec 1.7 finds no cart using these bytes. It costs `4C` some time: a search of ten entries,
and when a new entry is made, a search of the records for each entry until a stale one turns
up. That shifts when a cart starts by a fraction of a frame (Fighters MegaMix's attract mode is
at a different point at frame 4000).

## Your name

**Settings** has a **Your name** row, the last one. **A**, **Left** or **Right** on it opens
the name editor: a keyboard of 52 keys on the bottom four touch rows (capitals, digits,
`- . _`, a few symbols, **SP**, **BS**, **OK**, and **ab**/**AB** to switch to small letters
and back). Touch a key to type it, or move the highlight with the D-pad and press **A**. **B**
deletes, **C** switches case, **OK** saves, and **Menu** leaves without saving. A name can't
start with a space, and spaces at its end are dropped. Saving an empty name clears it.

With a name set, switching on (power-on, or the wake after Power) shows a greeting for about
two seconds before the menu or the cart: "Good morning," (05:00-11:59), "Good afternoon,"
(12:00-17:59) or "Good evening,", then the name, the date and the time. A key or a touch ends
it sooner. With no name, there is no greeting, and start-up is as before.

The Terminal answers log-in prompts with the name (see "Terminal").

The editor's RAM: `0310-031D` (the name being edited, its length, the highlighted key, the
case and the repeat flag).

Also in Settings: setting the minute starts the seconds again from `00`, so the clock can be
set to the second.

## High scores

Two pages; **Left**/**Right**, or a touch on the help line, switch between them. **A** goes
online (below). **B** or **Menu** goes back to the apps.

**Carts.** One row per save record that the console's list would show (spec 1.7, "High
scores"): records in order from `FC60`, stopping at the first free one and skipping those with
byte `+2` ≠ `00`. Each row shows the game's name, its score text right-aligned in 9 characters,
and **NEW** when the score changed since you last left this screen. **Up**/**Down** select a
row; the line above the help line shows the selected game's details:

- the date it last opened its record (from `4C`), when the open BIOS has seen it do so;
- "was" and the score it had before the last change, once there has been one;
- **NEXT OUT** when all ten records are in use and this one is last, so the next new game takes
  its record (spec, `4C`).

Leaving the screen marks each score as seen. A game's first score, after `4C` made its entry,
counts as a change, so it shows NEW once. A score that changed is kept as the "was" score.
Games whose records were made before this table existed have no entry, so they show no date
and never NEW, until they next start. Text codes outside `20-7E` show as spaces.

**Mines.** The top 5: place, initials, time in seconds and date. Empty places show `---`.

## Online scores

**A** on either High scores page dials a modem on the link port. The console sends every
listed score (a record with no score text is skipped), then shows the score service's list
for the selected game (or for Mines, from the Mines page). **Up**/**Down** step through the games, fetching each one's list, and **B**
hangs up and goes back. While it dials or waits, **B** cancels. **Menu** and **Power** hang up
first, then do what they always do. A row with your initials is marked `<`.

Carts' scores go up with the initials last entered (`FEE4`), because a save record has no
name. Mines' top 5 go up with their own. The service and its protocol are ours: nothing like
this existed for the console. An emulator session or a server has to provide the service
side: `crates/online` is ours (`cargo run -p online -- test` runs it behind the emulator's
modem, end to end). The emulator's own mock online service doesn't speak it; under that one the
console waits 10 seconds, then says "No score service there".

**The call.** The console sends `ATZ`, waits half a second, sends `ATDT0` (the number doesn't
matter to the emulator's modem), and waits up to 30 seconds in all for a line starting
`CONNECT`. A line starting `NO `, `BUSY` or `ERROR` ends the attempt. To hang up, it sends `BYE`, waits a
second, sends `+++`, waits 1.25 seconds, and sends `ATH`. If the call never connected, or the
modem reported `NO CARRIER`, it sends only `ATH`. Then the link is put back as the Terminal leaves
it.

**The protocol.** Lines of printable ASCII. The console ends its lines with CR. The service
ends its lines with CR, LF or both. Fields are separated by `|`; a `|` in a name or score goes
as `/`, and a byte outside `20-7E` as `?`. The console reads at most 31 characters of a line. `ERR` counts as an answer only with a space after it (so a modem's `ERROR` isn't one).
It skips lines that don't start with one of the answers below, so a banner or an echo does no
harm. It waits up to 10 seconds for each line, and a line starting `NO CARRIER` counts as the
call dropping.

| Console sends | Service answers |
|---|---|
| `SCORES 1` (hello, protocol version 1) | `OK ...` if it speaks it. Anything else, or nothing, and the console gives up |
| `PUT\|id\|initials\|score\|name` | `OK`, or `ERR ...` if refused (the console goes on either way) |
| `GET\|id` | Up to 5 lines `ROW\|place\|initials\|score`, best first, then `END`. `ERR ...` counts as an empty list |
| `BYE` | Nothing needed: the console hangs up |

- `id` is the game: for a cart, the first two bytes of its save record (the game id `4C`
  takes), as four hex digits in upper case, as stored (`0917` for Lights Out). For Mines it is
  `MINES`.
- `initials` is three characters (`A`-`Z`, or `-` in an entry moved from an older open BIOS).
- `score` is the record's score text (spec 1.7: up to 9 characters, any text the cart chose).
  For Mines it is the time as three digits, in seconds (`010`).
- `name` is the record's name, up to 12 characters (`Mines` for Mines).
- The console shows the fields as they come: place (2 characters), initials (3), score (9,
  right-aligned).

**What the service decides.** It keeps the lists, ranks them and drops duplicates. A cart's
score is free text, so the console doesn't rank it. Suggested: rank by the number the score's
digits make, highest first, and Mines lowest first. Keep one row per game and initials, the
best one. Treat a `PUT` it already has as done.

RAM: `0313-0319` beside High scores' state, the line at `02E0-02FF`, and the rings at the
Terminal's addresses (`0240-02DF`).

The link code (`sc_dial`, `sc_off`, `sc_line`, `sc_reply_in`, `sc_fail` and the rest of `bios/online.s`) is
shared with the Board. `sc_reply_in` takes the table of answers to listen for, so each app has its own.

## Board

A bulletin board over the modem: read what others posted, and post a message of your own. It
needs a board service at the far end; `crates/online` is one (`cargo run -p online -- test`
runs the Board against it, end to end). Under the emulator's own mock service the console says
"No board service there".

**The list.** **A** on the apps screen's Board row dials (as online scores do), says `BOARD 1`,
and shows the newest four posts: a card for each, with the poster's name and the post's date
on a shaded band and up to two rows of the text below it, newest first, and "1-4 of 12" under
them. **Up**/**Down** move the list a post, **Left**/**Right** a screen, and the service is
asked again each time. **A**, or a touch on the help line, writes a post. **B** and **Menu**
hang up and go back to the apps; **Power** hangs up and switches off.

**Writing.** A title bar with the count (`12/56`), who is posting (your name from Settings,
`FFE6`; `---` if none is set), a box for the text (two rows of 28 characters, so a post is at
most 56) and the on-screen keyboard of the Terminal (`bios/keys.s`). Touch a key, or move
its highlight with the D-pad and press **A**. **C** deletes, **D** and the **RT** key send,
**B** goes back to the list without sending (the text is dropped), and **Menu** hangs up and
leaves. A post of nothing, or only spaces, isn't sent. Only printable ASCII can be typed; a
`|` goes up as `/`. After a send the list comes back from the top with the new post on it.

**Errors.** Each is a short screen. No answer from the modem, no board service (the hello
wasn't answered with `OK`), and a line that drops are as in online scores: the console hangs
up and **B** goes back to the apps. If the service refuses the post (`ERR ...`), a screen
shows its reason; **B** or **A** goes back to the writing screen with the text still there,
the line still up.

**The line.** It is kept open from the first screen until the app is left, so posting doesn't
dial again (a call takes a few seconds). The cost is
that a service which drops an idle line is noticed only at the next send or read, which then
says "The line dropped". While writing, the console polls for events as online scores do, and
drops what the service sends.

**The call and the protocol.** The dial and the hang-up are online scores' (see above). Lines
are printable ASCII; the console ends its lines with CR, the service ends its own with CR, LF
or both; the console reads at most 31 characters of a line, skips lines that start with none
of the answers it wants, and waits up to 10 seconds for each. Fields are separated by `|`.

| Console sends | Service answers |
|---|---|
| `BOARD 1` (hello, protocol version 1) | `OK ...` if it speaks it. Anything else, or nothing, and the console gives up |
| `READ\|nn` (`nn`: two digits, the first post wanted; `00` is the newest) | For each of up to 4 posts, newest first from there, a line `P\|name\|date`, then one or two lines `T\|row`; then `END\|total` (two digits: the posts it holds). `ERR ...` counts as an `END` |
| `POST\|name\|text` | `OK`, or `ERR reason` |
| `BYE` | Nothing needed: the console hangs up |

- `name` is 1-10 printable characters, as in Settings (`---` when the player has none).
- `text` is 1-56 printable characters. The console sends a `|` in it as `/`; a byte outside
  `20-7E` is sent as `?`. The service should refuse what it can't show: no text, a
  name or text that is too long, bytes outside `20-7E`.
- `date` is `YYYY-MM-DD`, the service's day when the post came in (the console's own clock may
  be unset; ten characters).
- `row` is a line of the text, at most 28 characters, so that a `T|` line is at most 30. The
  service breaks the text: at spaces where it can, and at the 28th column where a word is
  longer or the words would need a third row. The console draws the rows as they come, two at
  most, and ignores more, and more than 4 posts.
- Every line the service sends is at most 31 characters, which is all the console keeps.

**What the service decides.** What to keep (`crates/online` keeps the newest 99 in memory, so
that `total` has two digits), the date, and what to refuse. The console keeps no posts, only the
list it is drawing.

**RAM.** Nothing beyond the cart RAM an app may use: `0310-0312` (the first post shown, the
total, the length being typed), `031C` (rows of the post being read), `0330-0368` (the text being
typed, 57 bytes), the keyboard's `0328-0329`, and the online scores' bytes `0313-0319`, the line
`02E0-02FF` and the rings `0240-02DF`. Why no more: no post is kept. The list is drawn as it
arrives, because VRAM can't be read back by the CPU, and the only larger RAM, extended RAM
`E000-F7FF`, is battery-backed and holds carts' data and the store (spec 1.7), so no app writes it.
That is also why scrolling asks the service again (a second or two a screen at 2,400 baud).
Nothing in battery RAM.

## Mines

Open every cell of a 13 × 9 field that hides 18 mines. A number is how many mines touch its
cell. The first dig is always safe and opens an area: the mines are laid after it, never on
that cell or next to it.

| Input | Does |
|---|---|
| D-pad | Move the cursor |
| A | Dig the cursor's cell. On an opened number with as many flags around it, dig all its other neighbours |
| B | Flag the cursor's cell, or remove its flag |
| Touch a cell | Move the cursor there; touch it again to dig |
| C | New game |
| Menu | Back to the apps |

Each field cell sits under one touch cell (field row *r* is touch row *r* + 1). The bar
at the top shows the mines not yet flagged, a message, and the time in seconds, up to 999.
Losing shows every mine, inverts the one that went off, and marks wrong flags with a cross.
Winning flags every mine. A time that makes the top 5 (faster than an entry, or into an empty
place) asks for three initials in the bar: **Up**/**Down** change the letter (A-Z), **Left**/**Right**
move, **A** keeps them. Until then C, B and touches do nothing; leaving with Menu or Power keeps
the time with the initials as they stand. The bar then says
NEW BEST! for first place, else TOP 5!. The top 5 is shown on the High scores screen.

RAM: the field at `0220-0294`, one byte per cell (bits 0-3 the count, bit 4 a mine, bit 5
opened, bit 6 flagged), and the state at `0310-0321` (state 4 while waiting for initials).
Battery RAM: the top 5 at `FEE7` (see "Battery RAM").

## Clock

The time in large seven-segment digits (hours and minutes), with the seconds small to their
right, and under them the weekday and the date ("Wednesday", "16 December 2026"). **A**
switches between 24-hour and 12-hour time (12-hour shows AM or PM and drops the hour's leading
zero); the choice is kept at `FFF5`. **B** or **Menu** goes back to the apps. The time and date
are set in Settings. The weekday is worked out from the date: the clock's years run 1980-2079.

It looks at the clock four times a second and redraws only what changed (each big digit, the
seconds, AM/PM, the date). Our own design and digits (rectangles, no font). RAM: `0310-0316`.

## Calculator

A pocket calculator: ten digits, a decimal point, + - × ÷ and a change of sign, worked one
operation at a time as it is keyed (2 + 3 × 4 = gives 20). A keypad of 20 keys fills the lower
half of the screen: touch a key, or move the highlight with the D-pad and press **A**. **B**
deletes the last digit keyed, **C** clears everything, **Menu** goes back to the apps.

| | | | | |
|---|---|---|---|---|
| 7 | 8 | 9 | / | C |
| 4 | 5 | 6 | x | CE |
| 1 | 2 | 3 | - | DEL |
| 0 | . | +/- | + | = |

The display shows the number keyed, or the result, right-aligned in small seven-segment digits,
with the operation waiting at its left. Results are rounded to the ten digits the display
holds (below 1, the 0 before the point is one of them, so nine places after it: 1 / 3 shows
0.333333333), and trailing zeros after the point are dropped. Inside, a number keeps 12 decimal digits and an
exponent, so 0.1 + 0.2 is exactly 0.3. A result of 10,000,000,000 or more, or a division by 0,
shows **E**, and only C clears it; one smaller than the display can show (under 0.000000001)
shows 0. An operation key pressed twice changes the operation; = with nothing keyed does
nothing.

RAM: the numbers and work space at `0220-029C`, the state at `0310-0318`. Nothing in battery
RAM.

## Terminal

A text terminal for a Hayes modem on the link port. **A** dials: the link opens at about
2,400 baud (`3C` rate index 1, 8 bits, no parity, one stop bit), then `ATZ`, half a second
later `ATDT0`. The number doesn't matter to the emulator's modem, which answers any number
with its mock online service (`gc-cli run --modem`). What comes back is shown as it arrives,
modem replies included. The status bar shows OFFLINE, MODEM (the modem in command mode) or
ONLINE: the terminal watches the incoming text for `CONNECT` and `NO CARRIER`.

| Input | Does |
|---|---|
| A | Offline: dial. Otherwise: Return |
| B | Delete (sends `08`) |
| C | Show or hide the keyboard. A touch also shows it, and a touch on the text above the keys hides it. The help line says so while it is hidden, and the status bar (C/TAP: HIDE KEYS) while it is shown |
| D | Online: hang up (a second's quiet, `+++`, quiet, `ATH`). In command mode: switch the link off (the help line says LINE OFF) |
| D-pad | Sends `ESC [ A`, `B`, `D`, `C` (Up, Down, Left, Right) |
| Menu | Hang up, switch the link off, back to the apps |

The screen is 32 × 18 characters, from our 8 × 8 font. It understands CR, LF, backspace, tab,
and `ESC [` `H`/`f` (move), `J` (clear: `2` all, else to the end), `K` (clear to the end of
the line), `m` (`7` inverse, `0` normal, any number of parameters, in order) and `A`-`D` (cursor
moves); other codes are ignored, as are `ESC` sequences such as `ESC ( B`. Parameters stop at
255. Text past column 32 wraps, and the screen scrolls at the bottom.

**Keyboard.** Four rows of 13 keys on the bottom four touch rows: digits, letters, some
punctuation, **SH** (the next key shifted: capitals and more symbols), **BS** (delete), **RT**
(Return) and **SP** (space). Its code and tables are `bios/keys.s` (kernel bank 3), shared with the
Board, which also has a highlight on it that the D-pad moves. While it is shown, the screen shows the status bar and the 11
terminal rows around the cursor.

**How it works.** The terminal is drawn on VRAM page 1, which is shown while the keyboard is
hidden. With the keyboard, page 0 is shown: the window is copied onto it from page 1 with DMA
after each batch of text. The cursor is an underline glyph, drawn only past the text already
on its row (each row's written length is kept), so taking it away never erases a character.

RAM: the state at `0310-0326` (the keyboard's shift and highlight are `KB_SHIFT` and `KB_HI`, `0328-0329`, set in `bios/keys.s`), the row lengths at `0220-0231`, the receive ring (128 bytes) at
`0240-02BF` and the transmit ring (32 bytes) at `02C0-02DF`. Leaving switches the link off
and puts it back as a cart expects to find it (spec 2.5): `3D` with nothing enabled, then the
default rings (`0180`, `0188`, 8 bytes each), `00B1 = 00`, `URTC = 00` and `IE0 = 00`.

**Log-ins.** With a name set (see "Your name"), the welcome text says so, and the first
log-in prompt of each call is answered: while online, when the incoming text ends a `login:`,
`name:` or `user:` (in any case: `Login:`, `Username:`, `USER:`), the terminal sends the name
and Return. It does this once per call, until the next `CONNECT`. Later prompts in the same
call are yours to answer.

Text arriving reloads the auto-off countdown, so a call isn't cut off for want of key
presses; the auto-off time still applies when nothing arrives.

Not yet tried: a real modem on real hardware, which would need a number in place of `0`. The
rate index 1 runs at 2,441 baud under the emulator's timer model, close enough to 2,400 for a
real modem, but the real rate is one of the open questions in spec section 7.

