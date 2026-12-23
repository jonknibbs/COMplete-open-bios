# COMplete BIOS: a guide

This guide explains what the COMplete BIOS (the open BIOS) is, how to use it, and how it works. It starts with
what you need to know to switch it on and find your way around, and gets more technical as it
goes. Stop reading whenever you have what you need.

**Video:** an 86-second tour of every screen and app, with its sound (the start-up voice and the menu music), is in
[`docs/media/overview.mp4`](media/overview.mp4).

Contents:

1. [What it is](#1-what-it-is)
2. [Getting started](#2-getting-started)
3. [Buttons and the touch screen](#3-buttons-and-the-touch-screen)
4. [The menu and your cartridges](#4-the-menu-and-your-cartridges)
5. [Settings, your name and the test screen](#5-settings-your-name-and-the-test-screen)
6. [Power, and the battery memory](#6-power-and-the-battery-memory)
7. [The apps](#7-the-apps)
8. [How it works](#8-how-it-works)
9. [For developers](#9-for-developers)

---

## 1. What it is

The Game.com is a handheld console from 1997 with a touch screen, two cartridge slots and a
link port. Inside it is a **BIOS**: built-in software that starts the console, shows its menu,
and gives every cartridge a set of ready-made routines to draw, play sound, read the buttons and
keep save data.

The **COMplete BIOS**, an open BIOS, is a complete replacement for that built-in software, written from scratch
and free to use (MIT licence). It:

- **runs the original cartridges.** Games call the same routines at the same addresses and get
  the same results, down to how long each routine takes;
- **has a new menu and settings**, with a clock, your name, and a test screen;
- **adds apps**: High scores (with online score tables over a modem), Mines, a Terminal, a
  Clock, a Calculator and a Board (a bulletin board over a modem);
- **adds services for new games** ("homebrew") written for the console today.

It contains no code, art or sound from the original. Section 8 explains how that is kept true.

Today it runs in an emulator (COMplete). It has not yet been tried on a real console.

## 2. Getting started

The BIOS is two files:

| File | Size | What it is |
|---|---|---|
| `open-internal.bin` | 4 KiB | The small ROM inside the CPU |
| `open-kernel.bin` | 256 KiB | The main BIOS ROM |

**To get them**, build them from this repository (section 9, two commands), or take them from a
release if one is published. They appear in `out/bios/`.

**To use them**, put both files in the folder where your emulator looks for the BIOS. COMplete
tells the two apart by their size, so their names don't matter. Then start the emulator as you
would with any BIOS, with or without a cartridge.

When it starts, you'll see the menu.

## 3. Buttons and the touch screen

| Button | In the menu and screens | In general |
|---|---|---|
| **A** | Go: start the cartridge, open, confirm | The main action |
| **B** | Saved games (in the menu); back | Back, or delete |
| **C** | Settings (in the menu) | A third action (in apps: often "clear" or "keyboard") |
| **D** | Test screen (in the menu) | |
| **Menu** | Apps (in the menu) | Back out of an app |
| **D-pad** | Move the highlight | |
| **Power** | Switch off; press again to switch on | |

The **help line** at the bottom of every screen lists what the buttons do there, so you rarely
need this table. Anything on screen with a label can also be **touched**: the help line's words,
list rows, keys on the on-screen keyboards, and the Calculator's keypad.

Holding a direction repeats it. Holding A or B does not: one press, one action.

## 4. The menu and your cartridges

![The menu, with no cartridges](images/menu.png)

The menu shows the two cartridge slots. A slot with a cartridge shows the game's own icon and
name; an empty one shows a plain cartridge and says **(EMPTY)**. The clock is at the
top right.

- **Left/Right** or a touch choose a slot, and **A** starts it. A short start screen shows
  the game's name and a progress bar, then the game begins.
- When the game exits (many have an "exit" option), you're back in the menu.
- A cartridge that can only run from slot 1 isn't offered from slot 2.

**Settings → Start with** can skip the menu and start the cartridge in slot 1 straight away.

### Saved games

![Saved games](images/saves.png)

**B** in the menu shows the console's ten save records: the battery-backed memory games use
for save data and high scores. Each row is one game's record, or **free**. A game takes a free
record the first time it saves. When all ten are in use, the next new game takes over one of
them; the one it will take is marked `<`.

To delete a record, select it, press **A**, then **A** again to confirm. **B** goes back.

#### Saves over the link

Records can go over the link cable to another console running this BIOS, or to a PC.

- **To send**, press **C**, then **C** again for the selected record or **A** for all of
  them.
- **To take records in**, press **D** on the receiving console.

Start either side first: each waits up to a minute for the other, and **B** stops the wait.
The screen counts the records as they go. A record that arrives damaged is sent again.

Each record that comes in goes to the top of the list, as if its game had just saved:

- It replaces the receiver's record for the same game, if there is one.
- Otherwise it takes a free record.
- If none is free, it takes the record marked `<`.

Records are sent oldest first, so they arrive in the sender's order, in front of the
receiver's others.

**On a PC**, `obios saves` is the other end. It is built with the BIOS (section 9):

    cargo run --release -p obios -- saves get backup.sav --port COM3   # then on the console: C, A
    cargo run --release -p obios -- saves put backup.sav --port COM3   # then on the console: D

A backup file holds the records as they are in battery memory, 64 bytes each, newest first.
`obios` sets the port up itself: 5,208 baud, 8 data bits, no parity, one stop bit, raw. That
rate isn't a standard one, so the serial adapter must allow custom rates (most USB adapters do).
This has not been tried with a real console: the link's rate on real hardware is still an
open question (`docs/bios-spec.md`, section 7).

The protocol is our own:

| From | Bytes | Meaning |
|---|---|---|
| Sender | `S` `V` `1` *n* | Hello: *n* records (1-10) to come. Sent again every half second until answered |
| Receiver | `06` `FF` (ACK) | Ready. Until the first record has come, a repeated hello is answered again, and its *n* taken (the sender may have started again) |
| Sender | `R` *k* *64 bytes* *sum* | Record *k* (0 to *n*-1). *sum* is *k* plus the 64 bytes, mod 256 |
| Receiver | `06` *k*, or `15` *k'* (NAK) | Kept (a repeat is acknowledged but kept once), or send it again (*k'*: the record it wants). The sender also sends it again after 2 seconds with no answer, three tries in all |
| Sender | `04` (EOT) | After the last record |
| Receiver | `06` `FE` | Done. If this never comes, the sender counts the transfer done all the same: every record was acknowledged |

Every answer names what it answers, so a late one, such as the answer to a hello sent twice,
is never taken for another's.

## 5. Settings, your name and the test screen

![Settings](images/settings.png)

**C** in the menu opens Settings. **Up/Down** pick a row, **Left/Right** change it, **B** saves
and goes back.

| Setting | What it does |
|---|---|
| Start with | **menu**, or **slot 1**: start the cartridge in slot 1 at switch-on |
| Auto power off | Switch off after **3 min** or **5 min** without a key press, or **never** |
| Year, Month, Day, Hour, Minute | The clock. Setting the minute restarts the seconds at 00, so you can set it to the second |
| Key click | A click on each key and touch in the menus |
| Your name | Opens the name editor (below) |
| Start-up intro | **on** or **off**: the short opening animation and spoken line when you switch on (below) |
| Music | **Ambient**, **Bossa**, **Lullaby**, **Arcade** or **off**: the menu music (below); takes effect at once |

### The start-up intro

![The start-up intro, with the name spelt out](images/intro.png)

When you switch on, the screen draws a line that opens into a band, spells out the BIOS's name,
**COMplete**, in it, and a robot voice says "completely reactivated" while a bar fills; it takes about four
seconds. **Any key or touch skips it** (that press is used up, so it doesn't also act on the
menu). It plays only when you switch on, not when you come back from a cartridge or an app or
wake the console. **Settings → Start-up intro** turns it off. The voice is our own, and the key
click setting doesn't affect it.

### Menu music

Background music plays everywhere in the shell (the main menu, Saved games, Settings, the Test
screen, the apps list and every app) and carries on as you move between them. **Settings → Music** chooses the tune with Left and Right, and the new
one starts at once:

| Tune | What it is |
|---|---|
| **Ambient** (the default) | Slow sine pads that swell in, with soft glassy bells above; about a minute, then it repeats |
| **Bossa** | A quiet, slow bossa nova; about 38 seconds |
| **Lullaby** | A music-box waltz; about 29 seconds |
| **Arcade** | A brisk chiptune; about 28 seconds |
| **off** | No music (it comes after Arcade, or one step Left from Ambient) |

All four are our own tunes. It stops when a cartridge starts and when the console switches off. With the music on, the key click is a
short burst of noise on the third sound generator and the music plays on through it (the click sample
needs the DAC, which silences the tone generators). The scores are text files in `assets/music/`, one
per tune; its `README.md` says how to change one or add another, and `obios` compiles them into the
BIOS.

### Your name

![The name editor](images/name-editor.png)

Your name is used in two places: a greeting when you switch on, and the Terminal, which types
it for you when a server asks you to log in.

Type it on the touch keyboard, or move the highlight with the D-pad and press **A**. **B**
deletes, **C** switches between capitals and small letters, **OK** saves, and **Menu** leaves
without saving. Saving an empty name removes it.

![The greeting](images/greeting.png)

With a name set, switching on shows "Good morning", "Good afternoon" or "Good evening", your
name, the date and the time, for about two seconds. Any key skips it.

### The test screen

![The test screen](images/test.png) ![Battery memory](images/test-battery.png)

**D** in the menu opens a test screen. It shows the buttons you're holding and where you touch,
live. **A** shows the battery memory as bytes (**Up/Down** page through it). **C** tests the
link port: with a loopback plug in the port it reports whether bytes and the handshake lines
come back.

## 6. Power, and the battery memory

**Power** switches the console off from anywhere: the menu, an app, or a game. Press it again
to switch back on. With **Auto power off** set, the console switches itself off after the chosen
time without a key press. A game running then gets a warning shortly before, so it can save.

The console has a small **battery-backed memory** that keeps the clock, your settings and name,
and every game's save record while it's off. When the console starts from cold (for example,
after the main batteries were changed), the BIOS checks that memory:

- if it looks **damaged or empty**, the BIOS sets it up again silently: every save record is
  cleared;
- if it looks **fine**, it asks first, on a screen titled **SAVED DATA**: **A** keeps
  everything, **B** clears every save record and the high scores. No other button does
  anything there, so a stray press can't wipe your saves. (Your name and settings are kept
  either way.)

The memory is kept in the same format as the original BIOS's, so save records survive moving a
console from one BIOS to the other, in either direction.

## 7. The apps

![The apps](images/apps.png)

**Menu** in the main menu opens the apps. **Up/Down** and **A** open one (or touch it); **B**
goes back.

### High scores

![High scores: cartridges](images/high-scores.png) ![High scores: Mines](images/high-mines.png)

Most games keep their best score in their save record. High scores lists them: the game, its
score, and **NEW** if it has changed since you last looked. Select a game to see when it last
played and its previous best. **Left/Right** switch to the second page, Mines' top five.

**Online scores.** **A** dials a modem plugged into the link port and connects to a score
service: your scores go up (with your initials), and the service's tables come back, one game
at a time (**Up/Down**). **B** hangs up.

![Online: dialling](images/online-dial.png) ![Online: no service](images/online-none.png)

If nothing answers, or what answers isn't a score service, it says so and hangs up. The score
service is our own design; this repository includes one (section 9).

### Mines

![Mines](images/mines.png)

Open every square that doesn't hide a mine. A number tells how many mines touch its square.
**A** (or a touch) digs, **B** plants a flag where you think a mine is, **C** starts a new game,
**Menu** quits. The timer is at the top right; a top-five time asks for your initials.

### Terminal

![Terminal](images/terminal.png) ![Terminal with its keyboard](images/terminal-keys.png)

A text terminal for a modem on the link port, for dialling bulletin-board style services.
**A** dials; once connected, what comes back is shown as it arrives, and you type on the touch
keyboard (**C** or a touch shows it). **D** hangs up. With your name set, the first log-in prompt
of each call is answered with it.

### Clock

![Clock, 24-hour](images/clock.png) ![Clock, 12-hour](images/clock-12.png)

The time in large digits, with the seconds, the day of the week and the date. **A** switches
between 24-hour and 12-hour time, and the choice is remembered. The time is set in Settings.

### Calculator

![Calculator](images/calculator.png)

A pocket calculator: ten digits, a decimal point, **+ − × ÷** and a change of sign. Touch the
keys, or move the highlight with the D-pad and press **A**. **B** deletes the last digit,
**C** clears, **Menu** goes back.

It works one step at a time as you key it, like most pocket calculators: 2 + 3 × 4 = gives 20.
Results are rounded to fit the display's ten digits. Inside it keeps twelve, so 0.1 + 0.2 gives exactly 0.3. An
answer too big to show, or a division by zero, shows **E**; press **C** to carry on.

### Board

![Board: the posts](images/board-list.png) ![Board: writing a post](images/board-post.png)

A bulletin board over a modem on the link port: read what other people have posted, and post
something yourself. **A** dials and shows the newest posts, each with who wrote it, the day, and
what they said. **Up/Down** scroll, **A** (or a touch on the help line) writes a post, and
**B** hangs up.

To write, type on the touch keyboard, or move its highlight with the D-pad and press **A**.
**C** deletes, **D** (or the **RT** key) sends it, and **B** goes back without sending. A post
can be 56 characters long, and goes up under the name you set in Settings (or `---`). When it's
sent, the list comes back with your post at the top.

If nothing answers, or what answers isn't a board, it says so and hangs up
(![Board: no service](images/board-none.png)). The board service is our own design; this
repository includes one (section 9).

---

## 8. How it works

This section is for readers who want to know what happens inside. It assumes you know what a
CPU, memory and an interrupt are.

### The console in brief

The Game.com has a Sharp SM8521 CPU (an 8-bit CPU with a 64 KiB address space and 16-bit
register pairs), a 200 × 160 LCD with four shades, a touch panel read as a 13 × 10 grid of
cells, two cartridge slots, tone and sample sound, a serial link port, a real-time clock, and 8 KiB of battery-backed memory. Memory banks are switched
through MMU registers, 8 KiB at a time: the BIOS kernel is 256 KiB (32 banks), cartridges up
to several MiB.

### What the BIOS does

1. **Starts the console.** At power-on the CPU runs the 4 KiB internal ROM, which sets up the
   hardware and hands over to the kernel. The kernel checks the battery memory (section 6),
   starts the system tick (an interrupt about 200 times a second that drives timers, the
   clock and the button scan) and shows the menu.
2. **Launches cartridges.** It checks the cartridge's header, maps its first bank and calls its
   entry point with a small protocol of "messages": set up, run, exit.
3. **Provides services.** A cartridge never touches most hardware directly. It calls numbered
   BIOS services instead: there are about 140, from `00` to `94`. They draw (fill, blit, text in
   the BIOS's fonts), play sound (tones, sequences, ADPCM samples), report events, run software
   timers, keep save records, and talk over the link port.
4. **Handles interrupts.** The tick, the clock, the link port and the sound player all run from
   interrupts while the game runs.

### Services and the gate

A cartridge calls service *N* through a fixed entry point, the **gate** at address `20F1`:

```
pushw rr6          ; keep the caller's rr6
mov   r7, #N       ; the service number
jmp   20F1         ; the gate pops rr6 back and jumps to service N
```

Arguments and results travel in the CPU's registers, as each service's entry in
[`bios-spec.md`](bios-spec.md) describes. The gate looks the number up in a table of service
entry points. In the open BIOS each table entry points at a two-instruction stub that restores
`rr6` and jumps to the service, so the dispatch keeps the address only in a register: an
interrupt handler that calls a service in the middle of someone else's dispatch can't change
which service runs. (The original BIOS keeps it in memory, and Wheel of Fortune trips over
that; ours deliberately doesn't.)

### Events, the tick and timing

Buttons, touches, expired timers and the end of a sound sample are **events** in a 16-entry
queue. Service `2F` hands the next one to the game, waiting (halting the CPU) or not as the game
asks. The system tick scans the buttons every fourth tick, counts down the software timers and
the auto-off, and steps the clock.

Many games take their random numbers from the timer's counter, so **when** the BIOS does things
matters, not just what it does: a few cycles' difference and a game deals a different hand of
cards. The open BIOS is therefore built to take the same number of CPU cycles as the original
for each service, measured from outside (section 9, conformance). The test of "close enough" is
the original's own noise: tapping the screen one frame later under the original BIOS also makes
games play out differently, and every game we test stays within that.

### Battery memory

| Bytes | Holds |
|---|---|
| `E000-F3FF` | The original BIOS's phone book, and its signature at `F3FC-F3FF` (checked at a cold start) |
| `F400-FBFF` | Two large save slots some games use |
| `FC60-FEDF` | The ten save records, 64 bytes each: a game id, a flag, and the game's own data |
| `FEE0-FEE1` | The original BIOS's Solitaire best score (kept, never used) |
| `FEE2-FFE5` | The open BIOS's high-score table (dates, previous scores, Mines' top five) |
| `FFE6-FFEF` | Your name |
| `FFF0-FFF7` | Settings |

[`apps.md`](apps.md) has the byte-level detail.

### Where the open BIOS differs from the original, on purpose

- **The menu, settings and apps are new designs**, drawn from scratch. Games can't tell.
- **The fonts are our own.** Games that print through the BIOS's text services show the same
  text in a slightly different face.
- **Wheel of Fortune's title plays to the end.** Under the original BIOS it is usually cut
  short by the dispatch race described above.
- **Services `85` and up** are new (section 9); the original BIOS ignores them.

### The clean room

The open BIOS was written in a **clean room**, the way the first IBM PC-compatible BIOSes were.
One side (the "spec room") studied the original BIOS and wrote down only its *behaviour*: what
each service does, what it returns and how long it takes, in
[`bios-spec.md`](bios-spec.md). The other side (the "build room") wrote the open BIOS from
that document alone, never seeing the original code. Every session is logged in
[`provenance.md`](provenance.md), and an automated auditor checks each change for anything that
came from the original. All art, fonts and sounds were made new.

---

## 9. For developers

### Building

You need [Rust](https://rustup.rs/) 1.85 or later and `git`; Cargo fetches the assembler and the
emulator core it needs on the first build.

```sh
cargo run --release -p obios -- build      # writes out/bios/open-internal.bin and open-kernel.bin
```

The source is SM8521 assembly in [`bios/`](../bios): `main.s` includes the rest, one file per
group of services or apps. Fonts are text files in [`assets/`](../assets).

### Testing

`tools/test.sh` runs a round of tests and prints one line per stage:

| Stage | What it checks |
|---|---|
| **conform** | About 130 probes: small test programs that call a service with set inputs. Each was run once under the original BIOS, as a black box, and its results (registers, memory, screen, cycles) recorded in `conformance/`. The open BIOS must give the same results |
| **cycles** | From the same runs: services whose timing is off by more than 10% |
| **check** | The open BIOS's own services (`85` and up), against results written in the probe |
| **cold** | Cold starts with battery memory set up in different ways (section 6) |
| **saves** | Saved games over the link (`obios saves test`): sending to and taking from a PC end, two consoles together, a cancelled wait, damaged or lost bytes each way (a bad sum, lost answers to the hello, a record and the end), and a sender that starts again |
| **scenarios** | Scripted runs (`tests/scenarios/`): games played from power-on with checks on what's on screen, and the menu and apps with exact screen hashes |
| **smoke** | Every game in the emulator's library for a few thousand frames, compared with a baseline |

`tools/test.sh --all` runs everything but the longest scenarios, kept for before a release
(about a minute and a half); `tools/test.sh --release` runs those too. `tools/noise-floor.sh` measures
how far each game's play drifts from the original's against the original's own noise
(section 8). [`conformance.md`](conformance.md) explains the tools in full.

`tools/screenshots.sh` and `tools/video.sh` regenerate this guide's pictures and video.
`python tools/social-preview.py` redraws the repository's GitHub social preview,
`docs/images/social-preview.png`, from the menu screenshot and the BIOS's font; upload it
under the repository's Settings > General > Social preview.

### Writing a game for the open BIOS

Everything a cartridge can use is in [`bios-spec.md`](bios-spec.md). On top of that, the open
BIOS offers its own services from `85` ([`extensions.md`](extensions.md)): identify the BIOS,
random numbers, number formatting and drawing, waiting a number of ticks, and from `8A` a mixer
for a tune and effects, sprite tables (draw, animate, collide) and a text window. Call `85` first:
under the original BIOS it returns with nothing changed, so your game can fall back to its own
code there.

### Starting a cartridge straight away (for emulators and tools)

A tool that runs one game, such as the studio's Play, can skip the intro and the menu. Write
these 8 bytes at `FFF0` in battery RAM before power-on:

```
FFF0: 4F 42 01 00 00 00 01 00
```

That is the settings' mark (`OB`), **Start with** set to slot 1, and the intro off. Every other
setting keeps its default. The cartridge's start screen shows, and the game runs by frame 250.
`tests/cold.toml` checks this ("host preset").

### Releases

`tools/release.sh vX.Y.Z` builds the two images, checks their sizes and that a second build
gives the same bytes, and writes them with `SHA256SUMS`, `LICENSE` and `THIRD-PARTY-NOTICES` to
`out/release/`. With `--publish` it also tags the commit and publishes a GitHub release with
those files and [`release-notes.md`](release-notes.md). Run `tools/test.sh --release` first.

### Writing an app

Each app has its own 8 KiB kernel bank and runs at `6000-7FFF`, using the menu's drawing and
event helpers. Give it a bank in `bios/defs.s`, include its source in `bios/main.s`, and add a
row to the app table in `bios/apps.s`. [`apps.md`](apps.md) lists the rules (which RAM an app
may use, the stack, button repeat) and documents each app; `bios/clock.s` is a short one to
copy from.

### The online score and board service

`crates/online` is the service behind High scores' online tables and the Board, and an
end-to-end test of both: `cargo run -p online -- test` boots the BIOS, dials it through the
emulator's modem, uploads and downloads scores, then reads the board, posts a message and reads
it again, and checks what arrived. The protocols are plain text lines, described in
[`apps.md`](apps.md#online-scores) and [`apps.md`](apps.md#board), so a real server can speak
them over a real modem.

### Where to read next

- [`plan.md`](plan.md): the project plan, where each part stands, and what's left.
- [`bios-spec.md`](bios-spec.md): every service, the launch protocol, interrupts and timing.
- [`provenance.md`](provenance.md): the clean-room log.
