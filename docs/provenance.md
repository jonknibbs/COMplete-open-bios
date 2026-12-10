# Provenance

One line per session that changes the BIOS or the spec: date, room (spec or build), what it
read, what it changed.

- 2026-12-10, spec: read `plan.md`, the emulator's `bios-map.md`, `hardware.md`,
  `technical-reference.md` and `gc-core` source; the Tiger kernel through `gc-cli disasm`
  (internal ROM, kernel banks 2 and 5, parts of bank 3), `coverage` (Lights Out launch, all
  buttons, three touch cells, watches), `trace` (Lights Out at power-on init, start, and play),
  `dump` (on-chip RAM at the init and start messages, the key-code and system-call tables);
  a static scan of all cart images for kernel-RAM references. Created `docs/bios-spec.md`:
  sections 1-5 (conventions, launch state, interrupts, events, service index) and full entries
  for `00`, `1D`, `2F`, `4C`, `57`; empty Questions section.
- 2026-12-10, spec (text): read the emulator's `bios-map.md` and `gc-core` DMA/CPU source; the
  Tiger kernel through `gc-cli disasm` (kernel banks 2 and 5: the text services), `dump`
  (system-call table; kernel font sheet `06` and sheet `05`, rendered in scratch to name glyphs
  by meaning and to check pen use), `coverage` of all 24 cart images (blits, data maps, watches
  on the font services), `trace` (Lights Out, Indy 500, Lost World, Internet, Sonic Jam: timing,
  DMA register writes); a static scan of cart stubs for text services. Changed
  `docs/bios-spec.md`: 1.6 rows `0080-009F`, `01E8-01FF`, `0200`, `0204`, `0206`; section 5
  rows `01`-`1A`, `2A`, `2B`, `2D`, `59`, `5A`, `5F`, `67`/`68`; new section 6 group "Text"
  (font sheets and character sets, window and cursor, colours, pages, and entries for
  `01`-`18`, `1A`, `2A`, `2B`, cursor services); four Text questions in section 7.
- 2026-12-10, spec (sound and link): read the emulator's `bios-map.md`, `hardware.md`,
  `technical-reference.md`, `link-play-research.md` and `gc-core` UART/audio/timer source; the
  Tiger kernel through `gc-cli disasm` (banks 2, 3 and 5: sound, sequencer, UART services and
  handlers), `dump` (system-call table, sample headers, ADPCM step table, note and envelope
  tables, RAM at frame 300), `trace` (Lights Out, Batman and Robin, Centipede: `33`/`34`
  calls, `00A8`, sequencer RAM and wave-RAM writes), `coverage` of all 24 cart images with
  watches on the sound and link services; a scan of cart `33` call sites for kernel
  addresses. Changed `docs/bios-spec.md`: 3.1 (sample and stream notes), 3.5 (UART handler
  and rings), section 5 Sound and Link rows and the `4F`/`84` rows; new section 6 group
  "Sound and link" (sample format, BIOS player and bank-`38` layout, kernel-resident samples,
  tone sequencer format and RAM, entries `33`, `34`, `48`, `49`, `4A`/`4B`, `4E`, `4F`, `84`,
  `3C`-`40`); four Sound questions in section 7.
- 2026-12-10, spec (system): read the emulator's `bios-map.md`, `hardware.md`,
  `technical-reference.md` and `gc-core` CPU/DMA source; the Tiger kernel through `gc-cli
  disasm` (banks 1-5: system services, dialogs and pop-ups, clock, power-off and wake, boot),
  `dump` (system-call table, dialog strings and month table read for meaning only, on-chip RAM
  at power-on init, launch init, start, wake init and after `79`), `trace` and `run --break`
  (Lights Out: `79`, Power off/wake, launch timing from several tap frames), `coverage` with
  watches on `78`/`79`/`81`, screenshots of the dialog and pop-ups for layout; temporary
  black-box `obios record` probes (deleted) of `36` (month roll-over), `37`, `38`, `43`, `47`,
  `4A`, `72`, `76`, `77`, `7A`, `80`; a static scan of cart stubs and headers. Changed
  `docs/bios-spec.md`: 2.3 and 2.4 (corrections), new 2.5-2.7, 3.3 (clock settled), 3.4;
  section 5 rows `35`-`38`, `82`/`83`, `78`, `7A`, `43`-`47`, `45`, `4A`/`4B`, `6E`, `6F`,
  `70`-`75`, `76`, `77`, `79`, `7E`, `80`, `81`; new section 6 group "System" (`35`-`38`,
  `43`/`46`, `47`, `45`/`6F`, `6E`, `70`-`75`, `76`/`77`, `78` with the pop-ups, `79`, `81`,
  `7A`, `7E`, `80`, `82`/`83`); five System questions in section 7.
- 2026-12-10, spec (graphics): read the emulator's `bios-map.md` and `gc-core` DMA/CPU/bus
  source; the Tiger kernel through `gc-cli disasm` (banks 2 and 5: blit, copy, fill, decoder
  and page services, and the cartridge-start routine), `dump` (system-call table; a kernel
  sheet-`05` region and VRAM, compared in scratch only), `coverage` of all 24 cart images with
  watches on the graphics services, `trace` (Duke Nukem 3D, Quiz Wiz, Indy 500, Lights Out,
  Sonic Jam, Lost World: timing and DMA register writes). Changed `docs/bios-spec.md`: section
  5 rows `1C`, `26`/`27`, `20`, `22`, `56`, `58`, `5B`, `5C`, `60`/`61`, `62`/`63`, `64`,
  `69`/`6A`, `6B`; new section 6 group "Graphics" (common DMA facts, blit core, solid fills,
  entries `1C`, `26`/`27`, `20`/`5C`, `22`, `56` with the compressed-image format, `58`, `5B`,
  `60`/`61`, `62`/`63`, `64`, `69`/`6A`, `6B`); three Graphics questions in section 7.
- 2026-12-10, build (main session). Read: `docs/bios-spec.md`, `docs/plan.md`, conformance
  results (`conformance/*.toml`, recorded with `obios record`, the console BIOS run as a black
  box), the emulator's own `gc-core` source, gamecom-studio's assembler, packer, docs and its
  small open BIOS (our code), cart screens under the open BIOS only. Changed: the BIOS source
  `bios/` (gate, vectors, internal ROM, events, interrupts, timers, graphics, text, save,
  system, boot/power, shell, menu, cart detection), the `obios` tool (`crates/obios`: build,
  probe record/conform, font sheet), probes (`probes/`) and their console results
  (`conformance/`), `tools/carts.sh`, `docs/conformance.md`, our own fonts
  (`assets/font8.txt`, `font8-symbols.txt`, `font8-mode1.txt`, drawn from scratch; box
  drawing, shades and accents generated), and section 7 questions in `docs/bios-spec.md`.
- 2026-12-10, spec (reconcile section 1): read `docs/bios-spec.md` sections 3.5 and 6 (Sound
  and link, System, Text, Graphics), the build room's measurements of `0095-009A` passed by the
  caller, and `bios-map.md` (no new kernel facts used). Changed `docs/bios-spec.md`: 1.5 (bank
  `28`, bank `38` as sample-player state), 1.6 (rows `0091-0092`, `0095-0099`, `009A-009B`,
  `00AC`, `00AD`, `00B0`, `00B1`, `0179`), 1.7 (`F800-FBFF`, `FC00-FC27`, `FC20-FC5F`, note on
  `62`/`63`), 2.4 (wave RAM sentence); removed the two answered section 7 questions.
- 2026-12-10, spec (input, `2F` registers): read the Tiger kernel through `gc-cli disasm`
  (kernel banks 2 and 5: service `2F`, its key scan, the system tick) and `dump` (system-call
  table entry), plus the build room's `conformance/2f.toml`. Changed `docs/bios-spec.md`: 3.1
  step 1 (lock-out and hold-off on one counter), 4.3 (new touch during the hold-off), `2F`
  entry (Out: registers after a scan, position index and line read; step 3; timing); removed
  the two Input questions from section 7.
- 2026-12-10, spec (Lights Out sheet-`05` art): ran Lights Out under the Tiger BIOS through
  `gc-cli run` (blit log, pixel origins, frame dumps, screenshots, scripted touches of every
  cell on the pop-up) and `coverage` (services called while the pop-up redraws); no
  disassembly or `bios-map.md` used. Changed `docs/bios-spec.md`: section 6, Text, "Other
  kernel images blitted by carts", Lights Out bullet (table rows, mapping, full-screen frame
  strips, pop-up element boxes and touch cells, what the cart draws over them, deeper play);
  removed the matching section 7 question.
- 2026-12-10, build (sound and link): read `docs/bios-spec.md` (1.1-1.6, 2.4-2.5, 3.1, 3.5,
  section 5 Sound/Link rows, section 6 "Sound and link"), `docs/conformance.md`, the bios
  sources, the studio's `assembly.md` and `gc-asm` module docs, and `gc-core` (CPU register
  file, UART, register names); ran the console BIOS only as a black box through `obios record`
  for the new probes. Added `bios/sound.s` and `bios/uart.s` (services `33`, `34`, `3C`-`40`,
  `48`, `49`, `4A`, `4B`, `4E`, `4F`, `84`, the sample player, the UART handler, the default
  tick hook, power-on ring/waveform set-up), `crates/obios/src/sound.rs` (ADPCM tables and
  encoder, note table, envelopes, waveform, and our own synthesised click, blip and chime at
  kernel 1F:1DC6, 16:1023, 16:16D4); edited `main.s`, `table.s`, `defs.s`, `boot.s`,
  `power.s` (one call), `build.rs`, `main.rs`; probes `33`, `34`, `3c`, `3d`, `3d-vector`,
  `3e`, `3f`, `40`, `48`, `49`, `4a`, `4b`, `4e`, `4f` recorded; six questions added to
  section 7.
- 2026-12-10, build room (bios-builder): read `docs/bios-spec.md` (1.1-1.8, section 5
  Graphics, section 6 `00`, `1D`, Graphics group, `70`-`75`, `76`/`77`), the studio's
  `assembly.md`, gc-core's DMA, MMU and CPU push/pop code, and the console's black-box results
  of the new probes. Added `bios/graphics2.s` (bank-2 stubs and `60`/`61`) and the Graphics
  services `1C`, `22`, `26`, `27`, `56`, `58`, `5B`, `62`-`64`, `69`, `6A`, `70`, `71` in
  `bios/far2.s` (kernel bank 5); rows in `table.s`, one include in `main.s`, zero-page names in
  `defs.s`; compressed-image test data (our own bytes) in `probes/probe.s` bank `26`; probes
  `1c`, `22`, `26`, `27`, `56`, `58`, `5b`, `60`-`64`, `69`, `6a`, `70`, `71` recorded; two
  questions added to section 7 (`62`/`63` layout, `69`/`6A` registers).
- 2026-12-10, spec: read the build room's conform recordings `conformance/62.toml`, `63.toml`,
  `69.toml`, `6a.toml` (console BIOS, black box). Changed `bios-spec.md`: 1.7 note on `62`/`63`,
  section 6 index rows `62`/`63`, Graphics entries `62`/`63` (layout `E000-FBFF`, `DMVP`,
  timing) and `69`/`6A` (`r8`-`r11`, `009A`, timing); removed the two section 7 questions and
  narrowed "services no cart called".
- 2026-12-10, spec: read the kernel's `34`, `48`, `49`, `3D`, `3F` service bodies (gc-cli
  disasm/dump through agent-cli) and the conform recordings `conformance/34.toml`, `48.toml`,
  `49.toml`, `3d.toml`, `3f.toml`. Changed `bios-spec.md`: section 5 index row `34`; section 6
  entries `34` (Out per mode, timing), `49` (`r1 = 1`: the other channel's level is never
  rescaled), `48` (Out `r1`), `3D` (Out `r0`), `3F` (Out `r0`); removed three section 7
  questions and narrowed "`84` and `34` mode 2" to `84`.
- 2026-12-10, build room: read `docs/bios-spec.md` (1.1-1.7, 2.2-2.6, 3.1-3.4, 4, 5 System/Timers/Input, 6 System, Sound `48`/`49`/`4E`, Text), the conformance results, the assembler docs and gc-core (DMA, P3, input, CPU halt/stop, CLKT); ran the console BIOS only as a black box (`obios record`). Wrote `bios/sysfar.s` (kernel bank 6: `76`, `77`, `7A`, `80`, `79`, `81`, `78`'s Sound and Pause pop-ups and warning tone); `bios/system.s` (`43`/`46`, `47`, `78`, `82`, `83`, stubs, `6E` split), `bios/timers.s` (`37` signed check, `38` as the spec gives it), `bios/power.s` (`6E` off state and wake), `bios/table.s` rows, `bios/defs.s`, `bios/main.s` (bank 6); probes `43 46 47 76 77 78 78p 79 7a 80 81 82 83` recorded, `38` ignores leftover registers; four System questions added to section 7.
- 2026-12-10, build room (main session): read `docs/bios-spec.md` (sections 1-6, Text, Graphics, Input, Clock, Sound `4E`), the conformance results, gc-core, and Lights Out's screens under the open BIOS only. Wrote `bios/text.s` (text services `01`-`19`, `2A`, `2B`, `2D`, `59`, `5A`, `5F`, `67`, `68`), `crates/obios/src/font.rs` with our fonts in `assets/font8*.txt` (modes 0-2), `crates/obios/src/art.rs` (our sheet-05 art), `bios/extras.s` with `docs/extensions.md` and probes `ext-85`-`ext-89` (extension services `85`-`89`), the start screen and key-click setting in `bios/menu.s`, `bios/power.s`, `bios/carts.s`; reworked `2F`'s key scan in `bios/events.s`, clock roll-over in `bios/irq.s`, timing pads in `bios/graphics.s` and `bios/text.s`, the click length in `crates/obios/src/sound.rs`, and moved `sound.s`/`uart.s` data to bank 8 via `far2`; `obios check`, ignored registers recorded as `--`; probes for the text services, `2f`, `36-roll`, `34`, `38` recorded. After the code review: `41`/`42` written (`bios/uart.s`) with probes `41`, `42`; `48` masks `r1`; `2F`'s zero flag (and `compare_zero` in probes); the menu's own record copy; `6E` disables interrupts before mapping bank 3; the `far` macro removed; two Link questions added to section 7.
- 2026-12-10, build room (main session): read this repo's shell sources, `docs/bios-spec.md` 1.6, 1.7 and 4.2, and the studio's assembler guide; ran our BIOS only, with no cart. Wrote `bios/apps.s` (the apps screen, opened with Menu) and `bios/mines.s` (Mines, kernel bank 9 at MMU3, with our own design and glyphs), and `docs/apps.md`. Changed `bios/menu.s`: split `draw_char` into `draw_char` and `draw_glyph`, Menu opens the apps, new help line and touch zones. Changed `bios/main.s` and `bios/defs.s` (`MINES_BANK`). `obios check` and `conform` pass; smoke 22 of 23 OK, as before.
- 2026-12-10, spec: read `bios-map.md` (memory map, shell, service index), the kernel disassembly of the High Score application, Solitaire's score store and the battery-store check, and ran the console BIOS in the emulator (each cart launched and `FC60-FEDF` dumped; the High Score screen and its exit opened). Changed `docs/bios-spec.md`: 1.7 table (`FC60-FEDF` note, `FEE0-FEE1` Solitaire best score, `FEE2-FFFF`), new 1.7 "High scores" subsection (display convention, carts using it, clearing, user-visible features), the extended-RAM row of the init-messages table (2.5), the `4C` entry ("High scores" line); one Battery RAM question added to section 7.
- 2026-12-10, build room (main session): read `docs/bios-spec.md` 1.7 ("High scores", the battery RAM table) and `4C`, this repo's shell, app and save sources, and the emulator CLI's help; ran our BIOS only, with no cart and with carts as a black box (Lights Out's record, smoke). Wrote `bios/scores.s` (the High scores app, kernel bank `0E`: the carts' records read by the spec's display convention, plus our own date, NEW, "was" and NEXT OUT; Mines' top 5). Changed `bios/mines.s` (top 5 with initials, replacing the single best time), `bios/save.s` (`4C` stamps the open BIOS's score table, `hs_stamp`), `bios/system.s` (`hs_date`), `bios/apps.s` (the app row, `hs_init`), `bios/shell.s`, `bios/defs.s` (`HS` table, `SCORES_BANK`), `bios/main.s`, `docs/apps.md`. `conform` 106 passed, `check` 5 passed; smoke: statuses unchanged, five carts' frame-4000 hashes moved (cart start timing).
- 2026-12-10, build room (main session): read `docs/bios-spec.md` 3.5 and the Link port and `2F` entries, the DMA notes (Graphics), this repo's `uart.s`, `events.s`, `graphics.s` and `menu.s`, and the emulator's own `gc-core` UART and `gc-host` modem and mock service sources; ran our BIOS only, under the emulator's modem and with `--link-send`, and traced our own code. Wrote `bios/term.s` (the Terminal app, kernel bank `0F`). Changed `bios/apps.s` (the app row), `bios/defs.s` (`TERM_BANK`), `bios/main.s`, `docs/apps.md`. After the code review of the scores work: `bios/mines.s` keeps a top-5 time on Menu or Power while initials are asked for, `bios/system.s` reads the clock with interrupts masked in `hs_date`, comments in `bios/defs.s`, `bios/save.s` and `bios/apps.s`.
- 2026-12-10, build room (main session): read this repo's `scores.s`, `term.s`, `uart.s`, `menu.s` and `docs/apps.md`, and the emulator's own `gc-host` modem source (its `Remote` trait), its mock online service source and its `docs/online-plan.md`; ran our BIOS only, under the emulator's modem and with `--link-send`, with Lights Out as a black box (its save record). Wrote `bios/online.s` (online scores in the High scores app: a Hayes modem call and our own line protocol, `SCORES 1`, `PUT`, `GET`, `BYE`). Changed `bios/scores.s` (A goes online), `bios/main.s`, `docs/apps.md` ("Online scores", with the protocol). `conform` 106 passed, `check` 5 passed.
- 2026-12-10, build room (main session): read this repo's `term.s` and `docs/apps.md`; ran our BIOS only. Changed `bios/term.s` (the keyboard's show and hide are labelled: the help line and welcome text say C or a touch brings it up, the status bar says how to hide it, and a touch on the text above the keys hides it) and `docs/apps.md`.
- 2026-12-10, build room (main session): read this repo's `menu.s`, `shell.s`, `power.s`, `term.s`, `apps.s`, `defs.s` and `docs/apps.md`; ran our BIOS only (scripted presses, taps and `--link-send`). Added your name: `bios/menu.s` (the Settings row, the name editor, `name_len`, the power-on greeting, `draw_year`; setting the minute zeroes the seconds), `bios/term.s` (answers the first log-in prompt of a call with the name), `bios/shell.s` and `bios/power.s` (call the greeting), `bios/defs.s` (`NAME` at battery `FFE6`), `docs/apps.md`. `conform` 106 passed, `check` 5 passed.
