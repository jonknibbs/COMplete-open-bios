# A full open BIOS: plan

Status (2026-12-17): phases 0-8 are built, on `main`. Phases 0-6 are done; 7's done-when
holds in a scenario and needs a hand check; 8's done-when holds too (every feature has a scenario,
2026-12-17). All 75 scenarios pass under ours (42 cart scenarios, 33 open ones), and the 42 cart scenarios pass under the console's BIOS too.
The first release, v1.0.0, is published (2026-12-16) as a GitHub release with the two images and
`SHA256SUMS` (section 7). The ten spec questions
answered on 2026-12-10 are built in (phase 1). Section 5 has each phase's status and the open
items. The plan moved here from the emulator repo (COMplete) so
the BIOS work stays separate from it.

Goal: an MIT-licensed BIOS that runs **commercial carts** as well as studio games, without
the console's BIOS dumps. It should do what the console's BIOS does, and do some of it better:
a quicker, cleaner shell, a save manager, settings, and new services for homebrew. It must
contain no Tiger code, art or sound.

## 1. Where we started

This section is the starting point the plan was written from; section 5 has where things stand
now.

The studio repo already has a small open BIOS (`bios/bios.s`, its `docs/bios.md`, about 400
lines, shipped in the emulator's `demo/`). It boots straight into slot 1 and has no menu. It provides the
gate at `20F1`, the IRQ tail at `2142`, the event post at `22FA`, the interrupt stubs, the
clock, and two services: `4C` (save record) and `6E` (exit). Studio games drive the hardware
themselves, so that is enough for them. Commercial carts call up to 67 of the 133 services
in the coverage runs, so they need the real BIOS today.

The emulator repo's `emulator/docs/bios-map.md` already describes the interface: the 133 services (most marked ✓), kernel RAM,
interrupts, the shell's message protocol and the data banks. Section 7 lists what a
replacement must provide. About 25 services do most of the work.

## 2. The law

This is not legal advice. It is a summary of the well-known cases. If the BIOS is ever sold,
or Hasbro (which owns Tiger) objects, talk to a lawyer.

**What copyright protects, and what it doesn't**

| Not protected: free to reproduce | Protected: must be our own |
|---|---|
| What the BIOS *does*: its services, their numbers and arguments, results, side effects, timing | Its code: the instruction bytes and the structure of its routines |
| The fixed addresses carts jump to (`20F1`, `2142`, `22FA`, `4020`), RAM layouts (`0100` vectors, `0130` queue, `FC60` save records), the header check | Its images: the intro, menus, icons, the calculator and Solitaire art |
| Data formats needed to interoperate: the RLE and ADPCM formats, the font sheet's *layout* (where each glyph sits) | Its sounds: boot jingle, cart-start jingle, key click, speech |
| Facts about the hardware | The glyph shapes of its two fonts (draw our own) |
| | The look of its screens, closely copied |

The cases behind this:

- **Sega v. Accolade** (US, 1992): disassembling a console's code to learn its interface is
  fair use when that is the only way to get at the unprotected ideas, for interoperability.
  It also held that a lock-out check (Sega's trademark string) can't be used to stop a
  compatible product from carrying the string the check needs.
- **Sony v. Connectix** (US, 2000): Connectix disassembled the PlayStation BIOS while building
  an emulator. That was fair use, and the BIOS they shipped was their own code. This is the
  closest case to ours.
- **Google v. Oracle** (US, 2021): reimplementing an interface so existing programs keep
  working was fair use.
- **EU**: the Software Directive (2009/24/EC) lets a lawful user observe, study and test a
  program (Art. 5(3)) and decompile it for interoperability (Art. 6). *SAS Institute v WPL*
  (2012): a program's functionality, its language and its data formats are not protected.
- **UK**: the same rules, in CDPA sections 50A-50C, survive Brexit.
- **Anti-circumvention** (DMCA 1201, EU Art. 6 of 2001/29): the Game.com has no encryption or
  access control, so nothing is circumvented. The header check (`TigerDMGC`) is a plain
  comparison.
- **Trademarks**: "Tiger", "Game.com" and the Tiger logo are marks. The BIOS must not show
  them or look like Tiger's product. Saying "runs Game.com cartridges" is fine (nominative
  use). Checking a cart for `TigerDMGC` is fine (Accolade). The BIOS never displays it.

**Does it have to be clean room?** No. The law forbids copying protected expression; it
doesn't require a particular process. Connectix's engineers read Sony's code and still won.
But clean room is the strongest **evidence** that nothing was copied: Phoenix used it for the
IBM PC BIOS in 1984. It costs us little, because `bios-map.md` already is most of the spec.
So we keep a light clean room (section 3), and we never touch Tiger's assets.

What is ours already: the reverse-engineering itself (`bios-map.md`, `gc-cli disasm` and
`coverage`) is lawful study for interoperability under all of the above. The current open BIOS
was written from `bios-map.md`, not from the disassembly.

## 3. Process: two rooms

| Room | May read | Writes |
|---|---|---|
| **Spec** (the `spec-writer` agent) | The Tiger kernel: `disasm`, `coverage`, traces, the emulator running the real BIOS, the emulator repo's `bios-map.md` | `docs/bios-spec.md`: behaviour only. Answers to questions |
| **Build** (every other session and agent in this repo) | `docs/bios-spec.md`, conformance results, hardware docs, our own emulator source | `bios/*.s` and our own assets |

Rules:

- The spec says what a service does, never how. It gives no Tiger addresses inside the kernel,
  no instruction sequences, no "the BIOS loops over ...". `bios-map.md` stays as the spec
  room's notes; `bios-spec.md` is the cleaned copy the build room reads. A paragraph
  that is hard to write without saying "how" is a sign the fact is not needed.
- A build session never runs `disasm`, `coverage --watch` or a trace on the Tiger kernel, and
  never opens `bios-map.md`. It sees the real BIOS only as a black box: conformance results
  (section 4), screenshots and timings.
- The rooms are agents, not repos: everything happens here, and the emulator repo is used
  only as a tool. `CLAUDE.md` states the rules for every session; each agent in
  `.claude/agents/` repeats the ones that apply to it. `spec-writer` is the only one that reads
  the Tiger kernel, and its report names the spec entries it changed without describing the
  code, so the calling session learns only what the spec says. `clean-room-auditor` may open
  the dumps, only to compare bytes.
- Questions go from build to spec in writing (a "Questions" section in `bios-spec.md`), and
  answers come back as behaviour. `clean-room-auditor` checks each new spec entry for leaked
  internals before it is committed.
- `docs/provenance.md` here records each session: which room, what it read.
  It is what we would show if anyone asked.
- Assets are drawn and recorded from scratch. No tracing over Tiger screens; nobody in the
  build room looks at the intro or the menu while drawing.

## 4. Conformance: the real BIOS as a black box

Black-box testing is both the safest and the most useful source of truth. The `conform` tool
in this repo is a small Rust crate on `gc-core`, pinned to a tag through git as the studio
does (if it ever needs more of `gc-core` than is public, that is a narrow API addition and a
new tag there). It:

1. Boots a small **probe cart** (assembled with the studio) under a given BIOS. The probe calls
   one service with a list of argument sets, and after each call records the registers, carry,
   the RAM and VRAM it wrote, the hardware registers it set, and the cycles it took.
2. Writes the results as TOML. Recorded once under the real BIOS, they are committed in a
   cleaned form (no kernel addresses, no kernel bytes), so the build room can test without
   the dumps.
3. Runs the same probe under the open BIOS and diffs.

Built: the `obios` tool (`crates/obios`) has `build`, `record`, `conform`, `show` and `check`,
and `docs/conformance.md` says how to use them. `conform` passes the 132 recorded probes under our
BIOS, the full-queue posts included. `check` runs the
extension probes `ext-85` to `ext-94` (`docs/extensions.md`), which have no console results to
record, and the checks `ext-33-bank38`, `ext-34-bank38` and `ext-4c-dates`. `tools/carts.sh`
runs the carts under our images.

Some services have state (timers, the event queue, UART, sound), so a probe can also be a
script: call, wait N frames, call, press a key, call. The scenario format may do for those.

`bash tools/test.sh --full` runs a whole test round quietly: `conform`, `check`, `cold`, `saves`
(`obios saves test`, the save records over the link) and every scenario but the release-only
ones in `tests/scenarios/release/` (`--all` adds the smoke comparison, `--release` both). The probes boot once and run in parallel, so a full
`conform` takes under a second. `docs/conformance.md` has its options.

Beyond the per-service probes, the end-to-end tests are the carts and our own scenarios. Every
smoke run and every scenario should pass under both BIOSes, with the same frames where the BIOS
is not on screen. `tools/carts.sh smoke` runs every cart under our images against our baseline;
`tools/carts.sh scenarios` runs `tests/scenarios` (`carts/` under either BIOS, `open/` under
ours). `tools/profile.sh` compares every cart's pacing under both BIOSes (phase 5), and
`tools/smoke-compare.sh` compares their final frames. `obios port` brings the emulator's
scenarios over to `tests/scenarios/carts`.

The emulator's `--roms DIR` already picks BIOS images by size, so pointing `check` and `smoke`
at a folder holding our images needs no emulator change; a script here does it in one command.

## 5. Phases

Each phase ends with a "done when".

| # | What | Done when |
|---|---|---|
| 0 | **Groundwork.** `bios-spec.md` (the cleaned spec, sections 5-7 of `bios-map.md` restated as behaviour). The provenance log. The `conform` tool (the agents are already in `.claude/agents/`) and the probe cart | Probes for `00`, `1D`, `2F`, `4C`, `57` record under the real BIOS and diff against the open one |
| 1 | **Spec gaps.** The `?` rows, the exact r2 messages, which services carts read the kernel through directly (font sheet, samples by kernel address in service `33`) and what layout that pins down. Per-service cycle costs from the profiler | Every service any cart references has a behaviour entry and a probe |
| 2 | **Core services**: graphics init, the main blits (`1D`, `28/29`, `2C`, `23/2E`, `56`), page flip (`54/55/57`), fills, get event and the event queue (`2F`, `30`, `22FA`), software timers and delay (`31/32/50/51`), the system tick, auto-off (`52`) | The first commercial carts that use only these reach gameplay under the open BIOS (pick them from the coverage table) |
| 3 | **Text and fonts**: our own two fonts on a sheet laid out as carts expect; the text services `05-19` | Carts' text screens draw, in our font |
| 4 | **Sound and link**: ADPCM player (`33/34`, `4E`), with our own click and samples at the addresses carts use; tone helper `49`; UART services `3C-42` | Sonic Jam's speech plays (with our sample data where it is the BIOS's); two consoles link through BIOS services in `gc-cli link` |
| 5 | **Timing parity**: blit and service cycle costs, interrupt masking during blits, the tick phase. Batman's pacing depends on them | `tools/noise-floor.sh --pace` passes: on every cart our run first differs from the console's no sooner than the console's own run does with the tap a frame later (a difference that is only our font on a BIOS text screen aside), and flips/s fall within the console's three runs plus 3% |
| 6 | **The rest**: far memory and banks, dialogs `79/81`, the cross-slot services `70-75`, slot 2, the `F800`/`FC00` battery stores | Every scenario passes under both BIOSes |
| 7 | **Shell**: section 6 | The menu launches either slot and comes back on exit |
| 8 | **Extras**: apps, homebrew services | Each feature has a scenario |

Phases 2-6 are most of the work: about 40 KiB of SM85 assembly in the real BIOS, so expect
somewhat less in ours. Order inside a phase follows how many carts each service unlocks.

### Where the phases stand (2026-12-11)

- **0 Groundwork: done.** `bios-spec.md`, the provenance log, the `obios` tool (`crates/obios`)
  and the probe cart. Probes `00`, `1D`, `2F`, `4C` and `57` are recorded and pass.
- **1 Spec gaps: done in substance.** Every service in the spec's section 5 index is written.
  Ten section-7 questions were answered as behaviour on 2026-12-10, and the open BIOS matches
  them: the link lines in `P3` (and why the old port model read 0), `12`, `20`/`5B`/`5C`/`60`/
  `61`/`64`, `84`, `3D` (its return value and bit-6 vector case), `79`/`81` registers and system
  codes, the pop-ups' event handling, and the sequencer's step phase. The questions that remain
  are in section 7 of `bios-spec.md`.
- **2 Core services: done.** Graphics, blits, page flip, events, timers and the tick are in.
  Smoke at the default 4000 frames: 19 OK and 4 STATIC (Henry, Lights Out, Wheel of
  Fortune 1 and 2, which are STATIC under the console's BIOS too). Run `bash tools/carts.sh smoke`: it
  compares each cart with our own baseline, `tests/smoke-open.tsv`, prints only the carts that
  differ, and exits 1 if any differ.
  `--bless` re-records the baseline (it is never passed to gc-cli). The baseline was recorded
  on 2026-12-11; runs are deterministic.
- **3 Text and fonts: done.** Our own fonts for modes 0-2 (`assets/font8*.txt`, drawn from
  scratch), and text services `01`-`19` with their extras. Text draws in our font.
- **4 Sound and link: done.** The ADPCM player (`33/34`), `4E`, the tone helper `49` and the
  UART services `3C`-`42` are written. The UART's default handler is entered at + 8, as carts
  do, so Mortal Kombat Trilogy links under `gc-cli link` and reaches fighter select and a fight
  on both consoles. The ADPCM decode table carts read at `02:36D4` is generated from the spec's
  rule, and our player reads it: Sonic Jam's speech plays, correlating 0.98 with the console's.
  Our own key click and synthesized sounds are in `crates/obios/src/sound.rs`. The Terminal app
  (phase 8) drives the same UART services (`3C`-`42`) against the emulator's mock modem.
- **5 Timing parity: done (2026-12-16).** Every cart is within the console's noise floor on
  frames (`tools/noise-floor.sh`); Williams' pace flag is a different idle game (its ship
  dies), accepted by the user as luck. Polish left, none of it outside the floor: `47`, `84`,
  `4C` and `56`'s long codes (below). The gate dispatches in place at `20F1`.
  `conform` passes 118/118 (probe `7b` is cycles-only) and `check` 8/8. The key scan (`2F`),
  `1D`, the fills (`26`/`27`), `7A` and `4F` are padded to the console's recorded cycle counts.
  The launch, the start screen and power-on follow spec 2.5's tick schedule. Software timers
  are counted inline in the tick. The sample player follows spec section 6 ("Timing per
  interrupt" and "Lost Timer1 requests"), measured to the end point (the first instruction after
  the return): a divider-only interrupt is 87 cycles, output and decode are 213 and 238, the
  same-bank end test is +21 (the spec says +19), and the tick adds +155 or +181. The earlier
  figures were 12 cycles short. Probes `30` and `7B` are each 6 cycles over the console. There
  is no pad for them; the padded services probably absorb it.
  The 2F ordering is built as the spec's open question describes: a due scan is tested again
  with interrupts masked before the queue is read.
  The click is `L = 319` (`encode_len`). A tick due on a sample's last code runs after the
  restart (spec 2.5, rule 5). Early ticks, measured in traces of ours (the tick's `0112` write,
  after the restart): after the click +1,579 and +1,775 (spec +1,572 and +1,758); after the
  start screen's two paced stretches +3,108 and +3,428 (spec +3,099 and +3,419), from the DAC
  glide to `58` and `62` before their stop.
  The tick's timer loop: probe `51-timers` (timers 0, 1, 6 and 7; state matches the console)
  and probe `50`'s queue-scan cases give, as differences between cases that start alike, a
  post at +288 over a running count and timer 7's restart at +385, the spec's figures. Ours
  were 187 and +35; both are padded now (`bios/irq.s`). `50`'s remove is 62 cycles short in its
  fixed part and 25 long per queued entry (within its 10% budget; not changed).
  Profiles (2026-12-11, after the timer pads): Batman 27.7 against 29.1 and Sonic Jam 8.4
  against 8.4; every other cart within 10% except Williams Arcade Classics (-34%; 612 frames
  that never halt against 327 on the console). Mortal Kombat Trilogy is at -10% (was -19%).
  Williams re-checked on 2026-12-12 (after `58c742f`; still 9.7 against 14.8 flips/s over
  frames 2400-3600): before the runs drift apart its profile is the same under both BIOSes
  (frames 1550-2050, from just after the cart's start at about 1510: irq%, never-halted frames
  and flips identical). The -34% is measured after the two runs reach different game states,
  so it says the scenes differ, not that a service is slow. Profile windows before about 1510
  measure the two start screens, which differ by design.
  Williams triage (2026-12-12, compat-triage, black box): frames 1505-2302 are now identical.
  2303 differs in one frame (Defender II's menu cursor erased before vblank under ours, not
  under the console), from 2432 only the score's "0" in our font differs, and from 2458 the runs
  are fully apart (Defender II's materialise dots: different random numbers). The cart's random
  routine mixes in `TM1D` (the Timer1 count) twice a call, so a few hundred cycles move it. Its
  first call is 1,173 cycles later under ours, because the A event from `2F` returns 1,244 cycles
  later. The cart waits in `2F` (wait mode, a sample playing) for its timer event `90`. Timed
  from *our* post of `90`, ours returns it about 20,850 cycles later (after the due scan) every
  time; the console returned it 1,179 and 875 cycles later at frames 1831 and 1951 and 514-877
  cycles sooner after 1951. The triage read that as the console returning the event before the
  scan, but it could not see the console's tick times. Probe `2f-race` (same day: `2F` waiting
  with a sample playing, the next tick both a scan tick and a timer expiry, 50 starts in 29-cycle
  steps) found the console scans first in every case, as ours does. So the likelier cause is
  the console's ticks falling at other cycles than ours while a sample plays (the player's
  interrupt cost or the tick's place in its schedule), not the order in `2F`. Not yet measured.
  `tools/profile.sh` needs no offset. `tools/smoke-compare.sh`: 13 of 23 carts end on identical
  final frames (Jeopardy! joined; Indy 500 joined, then left again with the auto-off fix of
  2026-12-12). The ten that differ: Centipede, Duke Nukem 3D, Frogger, Game.com Internet,
  Indy 500, Lights Out, The Lost World, Mortal Kombat Trilogy, Quiz Wiz and Williams Arcade
  Classics.
  The first single-frame difference from the console's BIOS is now at Williams frame 2303
  (see the triage above; was 2059 before `58c742f`), Centipede 2085 (was 1584) and Mortal
  Kombat Trilogy 2412 (unchanged). Mortal Kombat Trilogy was fully apart by about 3001 (not
  re-measured).
  Still open: service `47` is 10.7% over.
  `obios cycles --over PCT` lists the probe cases still off by more than PCT. Also open: `84`'s
  call cost (354 cycles in its probe on the console, 435 ours; the spec's figure is a question)
  and `4C`'s record (29,161 cycles on the console, 27,611 ours).
  Exact start-screen waits (2026-12-12): the start screen's three tick-anchored waits (ticks
  263, 581 and 803, `bios/menu.s`) used to end when the foreground noticed the tick, up to
  about 1,400 cycles late while the bar was drawn, so any foreground change moved both paced
  stretches and the cart's start and flipped the luck-sensitive Williams high-refresh
  scenarios. `ticks_exact` now runs `ticks_to` up to tick *n* - 1 and waits for tick *n* in
  `halt`. Measured from the tick's `0112` write (traces of ours, launches at frames 1200, 1215
  and 1230): the first stretch's `TM1C = 80` at +9,383 after tick 263, the second's at +349
  after tick 581, and the cart's first instruction at +9,947 after tick 803 (was about 923
  late), the spec's figures less the write's 100 cycles. The Defender and Joust high-refresh
  scenarios take the lives cheats, and their checks become hang checks (moving within 150 frames), as Defender II's did; both pass
  under either BIOS.
  Leads followed before the noise floor (2026-12-11 to 12; closed by it, kept as history):
  - Williams Arcade Classics (see the triage above; `2f-race` rules out `2F`'s order).
    Probe `2f-sample-ticks` (2026-12-12) times ticks 1-10 after a sample's start, from `34`'s
    return, with `2F` waiting and the scans off: the two ticks with a scan due (4 and 8) are 216
    and 165 cycles early under ours, the other eight within about 50 (muted, ticks 1-2 within
    60). Probe `34-start`: `34` mode 1 with the ramp takes 3,654 cycles on the console
    and 3,399 ours (muted 375 and 391). Slowing our ramp loop by 2 cycles a step matched the
    call (3,655) but made Williams diverge sooner (first difference at frame 2124, 2,542 pixels
    at 2303, against 154), and moved ticks 4-10 by up to 600 cycles, so it was not kept. The
    muted case shows the ramp runs after the player's timer starts with interrupts masked
    (the player's lost interrupts delay the ticks), under both BIOSes. Padding the 255 cycles
    before the timer starts instead (tried with room made by hand) also matched the call and
    left the ticks in place, but Williams was no better (frame 2303 with 2,542 pixels, fully
    apart from about 2453, against 2458): `34`'s cost is not what moves Williams.
    The sample player's own cost (2026-12-12): a key scan while a sample plays is up to 3.5%
    shorter under ours (`2f-scan-sample`), though the same scans match with no sample. Probe
    `2f-player-cost` measures the player per kind of code through that scan (four one-code
    samples in the probe cart, the scan started 92,000 cycles after the sample's start): cycles
    per sample, console / ours, `00` 405.5 / 405.7, `11` 411.0 / 411.1, `EE` (clamps at `FF`)
    412.4 / 415.3, `FF` (clamps at `00`) 421.3 / 412.5. So the console's clamp at `00` costs
    about 10 and at `FF` about 7; ours about 1 and 10 (our clamp at `FF` takes a branch more).
    Fixed (2026-12-12): the down step runs out of line after the player's `iret`, so a clamp
    at `00` pays a branch as on the console, and a clamp at `FF` has a 2-byte pad (the
    bytes balance: the up path lost its `br .level`, `.sub` gained one, and the high-nibble
    pad became `bbc`, `nop`, `br .code`): all four codes within 0.1 cycles a sample. Williams'
    frames did not change (first difference at 2303). `williams-robotron-timed-walk`'s check of
    where the walk ends ([`00DB`] at frame 4070) failed with it: Robotron's random wave kills the
    player around 3950-4050 under either BIOS, and which side of the walk's start that lands
    on is luck, so that check is dropped and the scenario keeps only hang checks, as Defender's and Joust's became. A probe's
    `frames_before` runs to each BIOS's own next vblank, which falls about 52,000 cycles
    later after the setup calls under ours than under the console's BIOS (their booted
    states sit at different points in the frame); with a sample playing that changes how far
    it has got, so such probes use `cycles_before` (docs/conformance.md). That, not the BIOS,
    was behind an apparent 35-sample lead of our player after a frame and a 52,000-cycle gap
    in `12` after a frame. The scan-due ticks of `2f-sample-ticks` (scratch probes, 2026-12-12):
    when the event's tick also has a scan due (scans off), `2F` in wait mode during a sample
    returns about 415-470 cycles later than with no scan due on the console, at every tick
    tried (2, 4, 6, 8, 10, 11, 12, 16); ours 390-465 at ticks 6, 8, 12 and 16 but -214 to
    +280 at 2, 4, 10 and 11. Everything around it matches within about 70: the same returns
    with no scan due, ticks after a scan, the scan with no sample (wait mode, all four `00BD`
    settings) and in no-wait mode with a sample. So it is how long one return waits, by where
    the tick lands in our wait loop, not a cost that adds up: it cannot move Williams' pace.
    Compat-triage at frame 2303 (2026-12-12): the cart sits on Defender II's menu polling
    `2F` no-wait, then `30`, about 133 times a frame, and redraws every 60 ticks (a timer whose
    expiry tick also has a scan due); at 2303 a redraw starts about 1,850 cycles later under
    ours and crosses the vblank (154 pixels). Same services, same order, same RAM before it.
    Two effects: in about 7 of 24 redraws the console's event came about 20,000 cycles (a scan)
    sooner, and a drift of about 4.5 cycles a frame (about 2,000 by frame 2200) whose cause was
    not found (the tick count `0112` was one apart at 2250). Probe `2f-race-nowait` then showed
    the first: in no-wait mode a tick between the due-scan test and the queue read returns its
    event before the scan, on the console. Matching it was tried (no re-test before the
    no-wait read, the test after the stack pushes), but our window stayed one 29-cycle step
    from the console's: Williams did not move (fully apart at about 3145 before and after) and
    Indy 500's smoke run left the console's, so it was reverted. Kept: the wait-mode return
    after a halt now takes the console's 348 cycles more (the probe's sync; no smoke final
    frame changed). Rebuilt (2026-12-16, from the spec room's `2F` "Interrupts" and "A tick
    between the test and the read"): `2F` never masks interrupts and does not re-check "scan
    due" before the queue read, so the window is the console's: positions from the gate's
    entry, the test at 143, the read edges 149 and 159 (a 16-cycle window), and a wait pass
    with a sample of 61 cycles (built from a 6-cycle test, an 8-cycle read, a nop, the 9-cycle
    compare, the exits, two 5-cycle compares, two nops and a jump). The 348-cycle pad after a halt is now a
    400-cycle one (plus 4), since the path through the loop to the event is shorter (no stack
    pushes, no re-check). The first version of the pass was 56 cycles, not 61 (`cmpw` costs 9
    in gc-core, not 14; found in review, 2026-12-16): fixed, and the new probe `2f-pass` (wait
    mode, sample flag set, a timer a few hundred cycles into the call, 124 starts one apart)
    pins it: the returned cycles step by 61 as under the console, 1,562, 1,501, 1,440, ours
    14 (0.9%) lower. With the true pass, the test position that fits all of `2f-pass`,
    `2f-race`, `2f-race-nowait` and `2f-race-wait` is 44 cycles of delay before the test
    (`GET_PRE`), with `SCAN_NONE` 6 and 4 cycles after a wake. The cost of that is that no-scan
    calls are within 0.3-1.3% and the scans with touch off 1.0-1.5% over (probe `2f` now has
    a 1.5% budget; B held, touch off is the worst, +14 on 951). Probes `2f-race-nowait` (now
    with the edges of its three zones: starts 25240/41, 25298/99, 25319, 25326-29) and
    `2f-race` pass, and the new `2f-race-wait` (wait mode, no sample, 90 starts two apart)
    matches the console's outcome at every start: window, the tail zone that still halts, and
    scan first. Its cycles match within 1.2% except the starts where the tick lands after the
    halt began (+389, 4.1%): the time from wake to return in a call whose scan is due is about
    400 cycles longer under ours there, as the 415-470 note above (the sync's and the call's
    paths cannot both be fitted with one pad); that probe's budget is 5%. `2f-race` passes
    only at test positions where the window phase happens to miss: its outcome depends on
    where our sample interrupts fall against the passes, which the pass length alone does not
    fix. Post-halt wake (2026-12-16, bios-builder, black box; supersedes the 400-cycle pad,
    the 389-415 mismatch and the 415-470 note above): the pad was never the console's wake. Probe
    `2f-wake` (a halting call, the tick landing well inside the halt, the sync always the same)
    shows the console's wake costs the same whatever the pass does: scan due with both scans on,
    buttons only, touch only, both off, or no scan due, all within 0-0.4% of ours with one pad
    (the differences are the scan's +15 and a few cycles of tick). What was different was the
    sync: with a timer of count 1 the sync returns on the first tick after the probe starts, and
    that tick (and the call that ends on it) runs about 384 cycles longer on the console than
    any other tick (a sync of count 2, 3 or 5, or a second or third sync, returns 384 cycles
    later against the same measured call). The spec room found the cause (spec 3.2, "Timer 7's
    expiry"): that tick is timer 7's expiry (+385), which the probe runner's start state puts on
    the first count step under the console; under ours timer 7 starts elsewhere, so it isn't. Every probe that synced on count 1 (`2f-pass`, `2f-race-nowait`,
    `2f-race-wait`, and the scan-due-tick scratch probes above) therefore pinned the post-halt
    pad to that long tick: 400 cycles, which cancels in a halting probe (sync and measured wake
    both gain it) and shows only as the 389-415 mismatch. The pad is now 4 cycles (`GET_WNOPS`);
    the timer-expiry tick is 12 cycles longer (`TICK_POST_PAD` 112: the window and after-read
    zones 1244 vs 1234 and 1218 vs 1205 before, 1246 and 1217 now; and `2f-pass`'s "14 cycles
    early" is gone). The new probes `2f-pass2`, `2f-race-nowait2` (135 starts, one apart) and
    `2f-race-wait2` (155) are the same cases synced on count 2, starts moved 384 later, recorded
    under the console: every outcome matches, `2f-pass2` within 2 cycles (budget 0.3%), the
    other two within 25 (0.5%; was 5% on `2f-race-wait`). The pad's range is 14-18 cycles wide
    (the zone edges, `2f-pass2`'s sawtooth), so 4 is its centre. The three old probes carried
    timer 7's expiry on the console's side only and could pass under no pad that fits steady
    wakes: retired with their recordings (the user's decision, 2026-12-16). Remaining: ours is +15 on every
    scan (probe `2f`), which is the whole of `2f-race-wait2`'s +23 in the tail zone.
    Timer 7's expiry (2026-12-16, spec 3.2): now modelled whole. `tick_expiry` (far2.s) ends a `5E` wait, else blinks the cursor as `5A` does (its body without the call's pads: `cursor_save_raw`, `blink_call`), keeping `35-3D` and `009A` (the console leaves them as the blink set them: probes `t7-tick`, `t7-blink`, `t7-off`, which ignore those registers; spec section 7 asks whether that matters). `t7-tick` lengths are within 2 cycles of the console's: plain +385, block +1,574, underscore +1,331, restore +521, and the `5E`-ending expiry measured at +287 (98 under the plain one), which ours now matches. The five `2f-*` probes that sync on timers pin `0165-0167 = 01 00 0A` and were re-recorded; all pass, budgets unchanged. Bank 2 has about 12 bytes left before the ADPCM table (the expiry's code lives in bank 5 for that reason). Review (2026-12-16): the DMA registers are saved as even-addressed pairs (an odd word address is not known to work on the hardware), and `0D`'s pads now come before bit 5 is set, narrowing its race with the blink. Smoke re-blessed: Game.com Internet's login cursor now blinks; Indy 500, Mortal Kombat Trilogy and Williams drift as before. Added: a probe of our own, `ext-t7-keep` (checked by `obios check`, not recorded), which interrupts a waiting `2F` with the blink (block and underscore drawn, restored at the second expiry, cursor off) and checks `35-3D` and `009A` hold marker values; it passes.
    Noise floor after this change (`tools/noise-floor.sh --pace`): all 23 carts within on frames; pace
    within everywhere except Williams (10.5 flips/s against 12.7-14.8, the luck below; was 9.3) and Batman's
    flip-count note. Smoke differed on four carts (Indy 500 and Lights Out by one frame's count with the
    same hash; Mortal Kombat Trilogy and Williams by hash: both still in play on our last
    frame); re-blessed.
    Noise floor after the previous change (2026-12-16): every cart within on frames; Williams' pace is
    flagged again (9.3 flips/s, apart at 3240): in smoke's idle run Defender's ship dies about
    3150 and the cart goes back to its title (our screens), the luck the user accepted for
    phase 5. Smoke re-blessed. The idle tick (scratch probes, 2026-12-12): 2F waiting for timers of 1-50 counts
    (up to about 500 ticks) keeps the tick grid exactly under both BIOSes (27,179.1 cycles a
    tick); the only steps are timer 7's restarts (+385, every 10 counts), whose phase the
    probes inherit from each BIOS's own boot. `34` mode 0 or 2 restarts Timer1 under both
    (the next tick a full period later, within 15 cycles). So no drift with no sample, and
    the 4.5 cycles a frame Williams shows on its menu is still unexplained: the cart calls `34`
    at frames 1801 and 2041 (each restarts the tick at the cart's own moment), and otherwise
    `2F`, `30` and `1D`. Found on the way: auto-off counted on the wrong second of each pair
    (fixed, probe `auto-off-parity`; smoke re-blessed: Indy 500's run no longer matches the console's, as which absolute seconds count depends on the seconds each BIOS's start-up takes, and our start-up differs by design; with bit 3 set at power-on it matched again, which was not kept). Next: measure the cart's own per-pass cost on the menu
    (`2F` no-wait plus `30`) under both BIOSes, then the same check for Mortal Kombat
    Trilogy's -10%;
  - a probe for the sample player's output.
  Noise floor (2026-12-12): the chase above assumed the console's runs are a fixed target. They
  are not: carts mix the Timer1 count into their random numbers, and the console's BIOS parts
  from its own run when the tap or the A presses move a frame, or the tap 15 frames
  (`tools/noise-floor.sh`, `docs/conformance.md`). With the tap a frame later the cart still starts on
  the same frame, yet Williams parts at 1951 (ours 2303), Centipede at 1531 (ours 2086) and Mortal
  Kombat Trilogy at 2102 (ours 2407). Mortal Kombat Trilogy's console pace swings 27.0, 23.4, 23.2
  flips/s between those runs (ours 23.6), so its -10% was the console's own swing. So the
  done-when (table above) is now this floor, and the leads above are closed. First full run
  (2026-12-12): 19 of 23 carts `within`. `OUTSIDE`: Jeopardy! (ours parts at 1796, floor 1798) and
  Lights Out (1713, floor 1716) by 2-3 frames; Game.com Internet (1530, floor 1544) and Wheel of
  Fortune (1867, floor 1917, fully apart at once) by more. Pace: every cart within; Batman's flip count
  is 29.1 against 27.7-27.8 (+4.7%), but that count is not its pace (below). Batman's `1C` (32 tiles of 54 x 20, palette rotation,
  page 1) and `1D` flag mixes (silhouette and transparent, mirror, 92 x 58) are now probe cases:
  ours is 0-3.4% *slower* than the console in each, and the irq share is the same (12.2%), so its
  faster pace is not a service's cost. Then (same day) the flip count itself: Batman's loop draws
  22 images and calls `57` once a pass, about every 27,500 cycles (36,000 with a key scan), so
  about 3 flips a vblank, and the profiler counts a flip when `LCDC` bit 6 differs between
  vblanks: a count of where flips land against the vblank, not of pace. Over the window (frames
  2401-3600) our frames differ from the console's in 1 frame of 1,200 (745 pixels), fewer than
  the console's own run with the tap a frame later (12). So Batman's pace matches, and
  `noise-floor.sh` now fails a pace flag only when our frames are fully apart before 3600.
  Next:
  - Compat-triage (2026-12-12) found a cause for each `OUTSIDE` cart; none is luck:
    - Wheel of Fortune (the gate below; its title now plays out, a kept difference): the
      old gate (`bios/gate.s`) wrote the service address to `012A` and
      jumped through it with interrupts on. Wheel's own Timer1 handler re-enables interrupts and
      calls `52`, which overwrites `012A` in that window, so the cart's `2F` runs `52`, returns
      its leftover `r0 = 1` as an event, and the title jingle ends 119 frames early, every
      time under ours and never in about 10 console variants. Spec question first (what the
      console's gate does when a handler calls a service mid-dispatch), as a gate change moves
      every service's cycles.
    - Game.com Internet: `56` is about 8% slow on the cart's globe (3,849 codes for 8,000
      bytes, mostly literals and short runs), and the cart waits on `56` once per animation
      step. The `56` probe cases all use one kind of data; add mixed streams, record, refit
      the padding in `rle` (`bios/far2.s`).
    - Lights Out and Jeopardy!: tight polling loops. `4F` while playing, `30` and `35` are each
      6 cycles over the console (within their 10% budgets), and Lights Out calls `4F` about
      17,000 times per 120 frames: its animation drifts about 4%. Jeopardy! is likely the same
      family (`2F` "B new, touch off" +84). Trim them and tighten the budgets.
  - Done (2026-12-12): `56` (bios-builder): six stream cases in banks `34`-`39` of the probe
    cart (all literals, 3-byte runs, long runs of 40, 1000 and 63, the globe's mix); our run
    codes cost about 19 cycles too much, so the run path was cut down and the padding refitted:
    every case within 0.6%, Game.com Internet `within`. `2F`'s scan: seven touch-off cases
    and B with touch on show the console's scan costs 20 cycles a line (lines 8-9 counted from
    8) on top of a base per mode (new 287 more than held); ours cost 34 a line. The line search
    and the rotation of the lines as read are now one loop, the button reads inline, `.index`
    loads 130 or 140 for the buttons, and the pads are refitted: all 23 cases within 1 cycle
    (budget now 1%). A new key Up with touch off returned zero set (the scan's last compare);
    fixed, and a touch at the last cell (code `82`) no longer leaves zero set either (review).
    Lights Out and Jeopardy! are `within` without touching `30`/`35`/`4F`.
  - `56` long codes (`C0 lo hi v`; review: the first stream had none): four cases (runs of 40,
    41, 320 and 1000). Ours is about 27 cycles a code over with a count under 256, 17 at 256-511
    and about -8 at 768-1023: the console's long code costs about 10 more per 256 of its count,
    from a base below ours. Cutting the long path could not reach that base (tried, reverted),
    so `56`'s budget is 1.5% (the long-40 and long-41 cases are +1.1%; an image with 50 long
    codes is off by about 0.2%). Open.
  - After both: 22 of 23 carts `within` (Wheel of Fortune, the gate, is the one left); pace
    within everywhere (Batman's flip-count note only). Smoke re-blessed (ten rows, all within
    the floor).
  - The gate (Wheel of Fortune) and its 6 cycles over the console (`30`, `35`, `4F` "playing";
    padded services absorb it): the spec room could not answer what the console's gate does
    (kernel tools refused; spec section 7 has the question and a black-box probe for it).
    Done (2026-12-12, the user chose a gate without the shared word): the table holds each
    service's gate entry (`ent_*` in `gate.s`, `popw rr6` then `jmp service`, in the free
    space at 2149-22F9 and 22FE-24FF), and the gate jumps through `rr6`, so the address is
    never in RAM and a cart handler's service call mid-dispatch cannot swap the foreground's
    service. It costs 16 less than the old gate; a 10-cycle pad leaves it 6 under the old one,
    the console's cost: `30`, `35` and `4F` "playing" now match exactly. The services whose
    pads were fitted with the old gate (`0D`, `0E`, `11`, `14`, `18`, `1C`, `1D`, `22`, `26`,
    `27`, `2F`, `34`, `3C`, `3E`, `43`, `46`, `50`, `52`, `56`, `5A`, `5C`, `67`, `68`, `6A`,
    `7A`) get 6 back in their entries, so internal calls are unchanged. 126/126 probes, none
    over 10%. `far2_go` keeps its own, much narrower window (a handler calling a `far2s`
    service in it). Wheel of Fortune now plays its title to the end (about frame 2980).
    Triage (2026-12-16) and spec 1.1 ("The gate is not re-entrant") show the console's gate
    has the same race: most console launches leave the title at about 1986 through a hijacked
    `2F` (a phantom touch `01`, nothing queued), some play it out; the jingle is the same
    length under both. The user chose (2026-12-16) to keep the race-free gate: a known
    difference, only on Wheel's title. Noise floor after it: every cart within on frames;
    Williams' pace is flagged (10.4 flips/s against 12.7-14.8, apart at 3144), because in
    smoke's idle run Defender's ship dies about 3300 and the cart returns to its title (our
    screens), where at HEAD it lived: a different game, not a slow one. Smoke re-blessed.
  - Bounded costs left: `47` (10.7% over), `84` (354 against 435), `4C` (29,161 against 27,611).
- **6 The rest: done.** Far memory and banks, dialogs `79`/`81`, the cross-slot services
  `70`-`75`, slot 2 and the battery stores are in. 36 of the emulator's scenarios are ported into
  `tests/scenarios/carts` with `obios port`, 42 cart scenarios in all. All 42 pass under the
  console's BIOS and under ours. The Williams high-refresh scenarios pass since the Williams
  triage fixes (`81f2347`). The two Centipede checks (`centipede-from-fixture`,
  `centipede-two-cart`) and `williams-robotron-timed-walk` now check moments that do not depend
  on random game outcomes (`fb9bab5`). `tests/scenarios/open/` passes 8/8. The done-when holds.
- **7 Shell: done-when holds in a scenario; hand check to do.** The start screen (cart title and
  a progress bar), the menu with saves, a test screen with a link loopback on C, settings (key
  click and your name), a power-on and wake greeting with the name, date and time, and power off
  and wake (`6E`), which works on every shell screen. The clean menu (each cart's 64 × 64 icon
  and title, the clock, a picture for an empty slot) and the save manager (delete, and backup
  and restore over the link, 2026-12-17) are in too. The menu launches either slot and comes
  back on exit (`slots-launch-exit`). Carts that cannot run from their slot (header `+04`) are
  left out of the menu and the saves screen (`slot2-not-runnable`,
  `slot1-only-cart-plus-slot2`). A held B no longer carries into the next shell screen. A hand
  check on hardware is still to do.
- **8 Extras: done-when holds (2026-12-17).** Extension services `85`-`94` are in and pass `obios check` (probes
  `ext-85` to `ext-94`; see `docs/extensions.md`): `85`-`89` identify the BIOS, give random
  numbers and decimals, draw numbers, and wait ticks; `8A`-`8D` are the mixer (a game's tune on the tone
  generators, with effects by priority; `obios music FILE -o OUT.bin` compiles a score); `8E`-`90`
  are the sprites (a table drawn clipped at the screen edges, animated, collision-tested); `91`-`94`
  are the text window (frame, word wrap and paging, typewriter reveal, choice list, close). Each
  keeps its state in a block the game passes in. Each group has scenarios on a homebrew test cart
  of its own in `tests/homebrew/`: the text window's four (`textwin-*`, `textwin.s`), `mixer`
  (`mixtest.s`, with a tune `mixtest.txt` compiled by `obios music`) and `sprites` (`sprtest.s`,
  with a sheet drawn for it). `tools/carts.sh` builds them with the studio's `gcs` assembler;
  without `gcs` built, the carts are skipped and those scenarios can't run. `85`-`89` have
  one too, `ext-basic` (`exttest.s`: each answer kept in RAM and drawn), so the done-when ("each
  feature has a scenario") holds. Apps: Menu in the main menu (or `M APPS`) opens the apps
  screen, which holds six apps (see `docs/apps.md`): Mines (bank 9, a top 5 with initials),
  High scores (bank `0E`: the carts' score records, read as spec 1.7 describes, with the date
  each record last opened and the score it beat; and Mines' top 5) and Terminal (bank `0F`: a
  Hayes modem on the link port, 32 × 18 with a few ANSI codes and an on-screen keyboard; it
  answers the first log-in prompt of each call with your name when one is set), Clock (bank
  `11`, 2026-12-16: large seven-segment time, weekday and date, 24- or 12-hour kept at
  `FFF5`) and Calculator (bank `10`, 2026-12-16: ten digits with a point, + - x /, worked as
  keyed; 12-digit decimal arithmetic inside, E on overflow or /0; touch keypad or D-pad) and
  Board (2026-12-16: a bulletin board over the modem, sharing High scores' bank and link code:
  the newest four posts drawn as they arrive, a post typed on the Terminal's keyboard, now shared
  as `bios/keys.s`; our own `BOARD 1` / `READ` / `POST` protocol in `docs/apps.md`, served by
  `crates/online`, whose `online test` runs a board round trip; scenario `online-board-no-service`).
  High scores
  also has online scores: **A** dials a modem and uploads and downloads score
  lists with our own line protocol (`docs/apps.md`). `online test` (`crates/online`) runs that
  end to end against our score service: it boots the open BIOS, goes online, uploads and
  downloads, hangs up, and checks the lines, what was stored and the ranking. Scenarios in
  `tests/scenarios/open/` cover Mines and High scores (`apps-high-scores-mines`), the Terminal's
  log-in answer (`terminal-login`) and the greeting with your name (`name-greeting`). Online
  scores have one (`online-scores-no-service`, 2026-12-16): under the emulator's mock service,
  which doesn't speak our protocol, it checks the dial, the hello, the "No score service
  there" screen, the hang-up bytes and the way back; the protocol itself is `online test`'s.
  Clock and Calculator have `apps-clock` and `apps-calculator`. Every built feature has a test.
  Notes was dropped in favour of the board (the user's choice, 2026-12-16). The UART ring-buffer
  service was dropped too (2026-12-16: studio games drive the UART themselves, so they run on a
  stock console). Homebrew services are all in (see section 6, item 6), each group with
  scenarios (the text window four, the mixer and the sprites one each).

Open items:

- The test screen's link loopback (C) is built, but the emulator has no handshake model, so
  its DTR and RTS lines do not follow. Not verified beyond the no-cable case
  (`test-link-no-cable`).
- Your name (Settings), the greeting and the Terminal's log-in answer are built and have
  scenarios (`name-greeting`, `terminal-login`), but are not checked on hardware.
- Online scores pass `online test` against our score service. Nothing has been tried on a real
  modem. The Terminal's rate is an open question (spec section 7).
- Saves over the link (Saved games, C and D) pass `obios saves test` (eight cases, in parallel:
  a PC end, two consoles, lost and damaged bytes, a restart). Nothing has been tried on a real
  console or serial adapter. The link's real rate is an open question (spec section 7), and a USB
  adapter must allow the custom rate (5,208 baud).
- The cold-start store check (spec 1.7) is built (`bios/store.s`, called from `start` in
  `bios/power.s`): the console's store format on purpose (user-approved exception to the byte-string
  rule, for interop), a silent reformat of blank or damaged RAM (about 183,500 cycles to the
  init, as the console's), a keep-or-clear prompt of our own for a valid store (A keeps, B
  clears, nothing else counts), `00BC` bit 0 set only when reformatted, `FC60-FEE1` cleared
  after the init, and our score table (`FEE2-FFE5`) cleared with the reformat (name and
  settings kept). Tested by `obios cold` (`tests/cold.toml`; part of `tools/test.sh`).
  `BOOT_TICKS`/`BOOT_WAIT` were moved so the power-on tick restart stays at 41.29 million
  cycles. `00BC` bit 0 keeps the store check's result through a cart's launch (spec 1.7, answered
  2026-12-23; the start message no longer sets it), checked by two `obios cold` cases.
- `2F`: a due scan and a tick-posted event in the same tick. The build re-checks the due scan
  with interrupts masked, as noted in spec section 7. The spec room has not confirmed it, for
  the same reason as the power-on reformat.
- Click end level: our click ends at level `25` (`9d143bc`), the stop ramp matches probe `34`
  from levels 26, 80 and FF (`4754b8b`), and its early ticks are within 17 cycles of spec 2.5's.
- Full-queue posts: fixed in `8c7a07a`. The entry is written at the write pointer, and
  `2f-wrap` and `32-fullq` pass. `22FA` called directly, `A0` and `A5` are still unchecked
  (spec section 7).
- Step result 1 (spec 2.2): the open BIOS ignores `r1` and calls again with 1 until the spec
  answers.
- The console's longer launch (about 64 frames from the tap to the cart's first frame) is
  built in: the launch follows spec 2.5's schedule. `tools/profile.sh` and
  `tools/smoke-compare.sh` need no offset. The spec's Questions section no longer has an entry
  for it.
- `4C`: `probes/4c.toml` has no cycle budget (29,161 cycles on the console, 27,611 ours).
  The writes to the date table at `FEE2-FFE5` are checked by `ext-4c-dates`.
- `84`: `probes/84.toml` matches the console except for the call's cycles (354 against 435).
  The spec's 540 is a question. `84` with an odd frame address is also a question.
- Section 7 of `bios-spec.md` still holds these open questions, mostly hardware checks: the
  idle level of `P3` bits 2-3 (the emulator's port model says 1 with no cable), `6E` wake,
  the `81` layout (no coverage run has reached it), power-off during a sample, the DMA time of
  `76`/`77` and whether hardware applies `DMPL` to them, extended RAM as a DMA surface,
  overlapping copies in `20`/`5C`, the cold-start store check's hardware details,
  February, mode-1 glyph meanings, direct reads of the text state, sound rates, kernel samples
  reached other than through `33`, and `41` writing both lines.
- Timing from the 2026-12-10 spec round, to compare against (phase 5): `20` and `5C` have
  measured costs of about 455 and 253 cycles, to compare with ours.
  One pass of a pop-up's polling is slower on the console than in the open BIOS: before the
  first key scan the console made one dropping pass where ours makes two. The pass's length in
  cycles is still unmeasured.
- Code-review note, not changed: `00A8` bit 1 is cleared after `SGDA` = `88` rather than before
  `SGC` = `8B`. Carts cannot see the difference.
- Smoke against the dumps: 13 of 23 carts identical (Indy 500 left with the auto-off fix); Mortal Kombat Trilogy and Williams
  diverge in gameplay (phase 5).
- The smoke baseline `tests/smoke-open.tsv` was re-blessed on 2026-12-11 after `4754b8b`, and
  again after the start screen's early ticks and the timer pads (Indy 500 then ended as under the
  console's BIOS, until the auto-off fix of 2026-12-12). Six
  carts' final frames changed (Centipede, Frogger, Jeopardy!, The Lost World, Mortal Kombat
  Trilogy, Williams). All six differed from the console's BIOS before, Jeopardy! now matches it,
  and every final frame is ordinary gameplay or a menu. The rest moved by a frame or two in
  their distinct-frame count.

## 6. Better than the original

What can change and what can't:

- **Can't change**: anything a cart can see. Service behaviour, timing where carts depend on
  it, RAM layout, the save-record format and its ten slots at `FC60`. "Better" for services
  means correct and documented, not faster: a faster blit changes game speed. A "fast"
  option can come later, off by default, per game, like the emulator's enhancements.
- **Can change**: everything the BIOS shows and does on its own, and new services numbered
  after the last one (`85` up), which no commercial cart calls.
- **Changed on purpose, though a cart can see it**: the clock's power-on date is **1 January
  2026** (the console's is 10 October 1996, spec 3.3), the user's choice on 2026-12-16 ("nobody
  lives in 1996 anymore"). The same weekday (Thursday), so only the year, month and day move.
  A cart that prints the year as "19" and two digits would show it oddly: none known.
- **Kept on purpose, though the console doesn't** (2026-12-16): when timer 7's tick blinks the
  cursor in the middle of a drawing call (after it has set its DMA registers or `009A`, before
  its transfer), the console's blink leaves its own values there, so that call draws a wrong
  glyph (spec 3.2, "A call the expiry interrupts"). Ours puts `35-3D` and `009A` back (probe
  `ext-t7-keep`), so the call draws what it asked for. No cart is known to show or need the
  console's glitch. Ours also goes about 42 bytes deeper on the interrupted stack for a blink,
  where the console goes 21 (spec 3.2, "Stack"); no cart is known to run that close to the
  bottom of its stack.
- **Screens that don't flash** (2026-12-16): moving the selection in Saved games, Settings and
  the apps screen redraws only the `>` markers (and the help line when it changes), and
  changing a setting only that row's value, not the whole screen. The on-screen keyboard
  (Terminal, Board) redraws only the old and new key when its highlight moves.

Ideas, in rough order of value:

1. **Quick start**: no intro, or a one-second one. Straight to the menu, or straight to the
   cart in slot 1 (the current open BIOS's behaviour, as a setting).
   **A start-up voice and animation** (asked for 2026-12-16): a short opening animation of our
   own and a spoken line in a robot voice as the console comes on. Rules it must keep: the
   words are ours and never "Game.com" or "Tiger" (no branding, CLAUDE.md): the line is
   **"COMpletely reactivated"** (the user's choice, 2026-12-16; a play on COMplete, this
   project's own name, the emulator's, and since 2026-12-16 the BIOS's too: the title bar,
   the intro's wordmark and the kernel's name string say "COMplete"); the voice is recorded
   or synthesised from scratch (a voice we have the rights to, then our own robot effect), never
   sampled from or modelled on the console's. Size: the player's 4-bit ADPCM at about 8 kHz is
   about 4 KB a second, so a two-second line fits in one free kernel bank. Time: scenarios and
   smoke press keys from frame 300, so the intro and voice end within about 4 seconds of power-on
   (or the tests are re-timed); a key press skips it; and a setting turns it off (with Quick
   start). Only at power-on, not on the way back from a cart or an app.
   **Built (2026-12-16)**: `bios/intro.s` (kernel bank `12`; the voice in banks `13`-`14`), the
   voice made by `tools/voice.sh` (Flite voice `awb` through ffmpeg, our own robot effect) into
   `assets/voice.pcm`, encoded by `obios`. About 3.9 seconds to the menu, a key skips it, Settings
   has "Start-up intro" (`FFF6`). It keeps the cart-facing timeline: the power-on tick restart
   falls on the same cycle (41,285,783 against 41,285,788), the clock's seconds that come while
   the voice plays are made up through the clock handler, and the menu comes up a whole number of
   its refresh periods later, so the menu screens and scenario hashes are unchanged. Scenarios
   `intro`, `intro-skip`, `intro-off`; cold cases for the skip, short presses at ten moments, Power, the setting off and the clock and auto-off count. Accepted difference, only after a skip: stopping the voice restarts Timer1 at an arbitrary phase, so the power-on tick restart then comes from about half a tick early to under two late (a tick is 27,200 cycles; measured for keys at frames 20-140: -0.54 to +1.59 ticks; about 2.4 late in the voice's last tick), measured at `boot_irq.now`.
   **Menu music** (asked for 2026-12-16): calm, ambient background music on the shell's
   screens, in the spirit of a games console's relaxed menu music (the user's reference was the
   Wii's), but an **original tune**: no melody, chords or rhythm taken from that or any other
   piece, and nothing from the console's own BIOS. Two voices on the two tone generators with
   soft waveforms of our own (melody over a walking bass, or arpeggiated chords), through our
   tone sequencer; one loop of about 30-45 seconds that repeats without a seam. Plays on the
   menu, Saved games, Settings, the Test screen and the apps list, and inside every app;
   paused under the start-up voice; the key click plays under it (a noise burst, see below). Only
   a cart's launch and Power stop it: it stops before a cart launches and leaves the sound
   hardware as a cart expects at launch (spec 2: generators off, the power-on waveform in wave
   RAM), without moving the launch timing. A Settings row turns it off (on by default). To
   build after the start-up voice (both touch the sound code and Settings).
   **Built 2026-12-16** (`bios/music.s`, `bios/musicstub.s`, `assets/music/`, `crates/obios/src/music.rs`): four original tunes, one score file each in `assets/music/` (`1-ambient.txt`, the default: slow sine pads and glass bells, about a minute; `2-bossa.txt`: a bossa nova, about 38 seconds; `3-lullaby.txt`: a music-box waltz, about 29 seconds; `4-arcade.txt`: a chiptune, about 28 seconds). `assets/music/README.md` has the how-to. `crates/obios/src/music.rs` compiles every score into the music bank, with a header per tune and an overflow guard. A tick hook (`01AC`, one 5 ms tick at a time) steps the tune, which the player reads from `FFF7` on each tick (`tune_hdr`); an instrument may take `step 10|20|40` for slower envelopes. Settings > Music (`FFF7`): `00` the first tune (Ambient), `01` off, `02` and up the others. Left and Right step through them with off last (`music_step`), and the row shows the tune's name (`music_name`). The music's RAM is cart RAM at `0208-022B` (not the stack's `0380-03FF`, which Mines' deepest path nearly reaches), used by no shell screen or app: each app's RAM starts at `022C` or above, and its build stops if it does not. `menu_in` clears it on the way back from a cart, `apps_back` leaves it playing, and `power_off` runs `mus_stop` only when `ACTIVE_APP` is 0 or 1 (the shell or an app), so a cart (`ACTIVE_APP` = 4) leaves it alone. With the music armed, the key click is a short SG2 noise burst started by `music_click` and shaped by the tick hook (`click_tick`). It plays under the notes, with no duck, and the launch keeps its timing (measured within 1 to 3 cycles of before). The apps' key clicks (the Terminal's, online scores') and Saved games' take the same click while it plays. With the music off, the click is still the sample of `4E`, in the apps and on the Test screen too. Scenarios `music`, `music-off` (Left turns it off), `music-launch`, `music-click`, `music-click-launch`, `music-tunes`, `music-apps` (into the Calculator and back, with a Terminal key clicked on SG2), `music-saves` (on Saved games while the link waits for a hello). Smoke: Indy 500's distinct-frame count is 392 (was 393), final frame identical (halt-wake jitter at the launch, within the noise floor).
2. **A clean menu**: both slots with each cart's 64 × 64 icon (the header pointer at `600F`)
   and title; the clock; our own art in the four shades.
   **Built (2026-12-17)**: each slot shows the cart's 64 × 64 icon and title, and the clock is in
   the title bar. An empty slot shows our own picture of a blank cart (its shape only: body, label panel, notch; no marks), redrawn 2026-12-17 from a dashed cart with an arrow
   (`crates/obios/src/art.rs`, art sheet `05` at line 0, position 0), drawn from scratch. The
   menu's scenario hashes were re-blessed for it.
3. **Save manager**: the ten records at `FC60` by game, with how recently each was used.
   Delete one; see which game will lose its record next. Back up and restore a record over the
   link port.
   **Built (2026-12-17)**: the records, most recent first, with the inserted cart's title; the
   `<` mark on the record that goes next; delete with a confirm. Back up and restore over the
   link port (`bios/savelink.s`, kernel bank `15`):
   - **C**, then **C**, sends the selected record; **C**, then **A**, sends all; **D** takes
     them in.
   - The protocol is our own: hello `S V 1 n`; records `R k data[64] sum`; tagged `ACK k` /
     `NAK k'` (`FF` for the hello, `FE` for the end); `EOT`. It runs at 5,208 baud.
   - A record that comes in goes to the front, as a new save would.
   - `obios saves get|put FILE --port DEV` is the PC's end (the serialport crate, raw).
     `obios saves test` is a `tools/test.sh` stage: eight cases, run in parallel, against a PC
     end, two consoles, lost and damaged bytes, and a restart.
   - Documented in `docs/guide.md`, "Saves over the link".
   - Not tried on hardware. The real link rate is still the open spec section 7 question, and
     a USB adapter must allow a custom rate.
4. **Settings**, kept in battery RAM: auto-off time or off, key click on or off, start
   behaviour, date and time, and your name (the power-on greeting and the Terminal's log-in
   answer use it).
5. **Diagnostics**: button and touch test, a battery RAM viewer, a link-port loopback test (the
   test screen has one, on C).
   Useful on real hardware too.
6. **Homebrew services** (`85` up), documented in `docs/extensions.md`. Built (2026-12-17): the
   identify, random, decimal, number-drawing and tick-wait services (`85`-`89`); a sound mixer
   (`8A`-`8D`: a game's tune on the tone generators, with effects by priority); sprite helpers
   (`8E`-`90`: a table drawn clipped, animation, collision); and a text window (`91`-`94`: frame,
   word wrap and paging, typewriter reveal, choice list). Dropped: the UART ring-buffer service (2026-12-16; studio games drive the UART
   themselves, so they run on a stock console).
7. **Apps**, later and optional: a clock, a calculator, a bulletin board, a small game (an alarm was dropped, and notes in favour of the board, 2026-12-16). New
   designs, not copies of Tiger's apps.

Status (2026-12-17): the start screen (cart title and progress bar), the menu with saves (3),
settings with key click (4), a test screen with a link loopback (5), and the extension
services `85`-`94` (6) are in, the mixer, sprites and text window included. Our own art is drawn for the Lights Out screen, and the clean
menu's cart icons, titles, clock and empty-slot picture are in (2). The save manager's link
backup and restore are in (3). Apps (7):
the apps screen, Mines (top 5), High scores with online scores, and Terminal are in. Settings
has your name (kept in battery RAM, `FFE6-FFEF`), which the power-on greeting and the Terminal's
log-in answer use. Clock, Calculator and the Board are in (2026-12-16); notes was dropped in favour of the board.

It should run on real hardware too: no emulator-only hooks. Few people will reflash a
console's kernel ROM, but a hardware-honest BIOS keeps the emulator honest.
`docs/hardware-plan.md` (2026-12-16) sets out what putting it on a real console would take:
only the kernel chip changes (the CPU's own internal BIOS stays, and our kernel already meets
its checks, spec 1.8), on flash or an EPROM on an adapter; the first step is the emulator
run of our kernel with the console's internal BIOS.

## 7. Where it lives

| Repo | Holds |
|---|---|
| **This one** (`Game.com open BIOS`) | The plan, `bios-spec.md`, the provenance log, the probe carts, the `conform` tool and its cleaned results, and the full BIOS source and assets as it is built. No Tiger material |
| Emulator (COMplete) | `bios-map.md`, the spec room's notes. Its `demo/` holds the release images (v1.3.2: first v1.3.1 in COMplete PR #52, then v1.3.2 in #53, both merged 2026-12-23) |
| Studio (`gc-complete-studio`) | `gc-asm`, which builds the small open BIOS (`bios/bios.s`), still used by its emulator tests and `gcs bios`. Its Play runs the release images (v1.3.2: first v1.3.1 in studio PR #17, then v1.3.2 in #18, both merged 2026-12-23) |

The small open BIOS keeps working in the studio while this one grows. Once the full BIOS
passes phase 6 it replaces it. Decided 2026-12-16 (user):

- Images leave this repo only as tagged GitHub releases, made by `tools/release.sh`
  (`docs/guide.md#releases`). v1.0.0 is the first: `open-internal.bin`, `open-kernel.bin` and
  `SHA256SUMS`.
- The studio can't build this BIOS (`obios` needs `gc-asm` from the studio), so its Play vendors
  the release images. It runs the full BIOS with the 8 settings bytes that start slot 1 with the
  intro off: `FFF0` = `4F 42 01 00 00 00 01 00` (`docs/guide.md`). Done (2026-12-23, studio
  PR #17): v1.3.1's files in the studio's `bios/complete/` (with `SHA256SUMS`, `LICENSE`
  and `THIRD-PARTY-NOTICES`, which its portable zip ships), the preset written before power-on,
  and Play counting the cart as started at frame 242 (its start screen; the cart's first frame is
  243), pinned by a test. The small BIOS stays for the studio's emulator tests and `gcs bios`.
- The emulator's `demo/` takes the release images. Done (2026-12-23, COMplete PR #52):
  v1.3.1's images with `SHA256SUMS` and `THIRD-PARTY-NOTICES` replace the small BIOS. With no
  preset the BIOS boots to its menu, so `open-bios-demo` taps the demo cart there (the room and
  the walk hash as under the small BIOS), and the main README's contact sheet and GIF were remade
  with A on the menu (the cart starts 604 frames later). The ring demo (PR #51, merged after
  #52) runs on it too: its `link_ring` test presses A on the menu and boots 760 frames before
  the cable goes in.
- Both moved to v1.3.2 the same day (studio PR #18, COMplete PR #53). It changes only how
  `00BC` bit 0 reads after a kept store; both start from blank battery RAM, so Play's timing,
  `open-bios-demo`'s hashes and the ring tests are as with v1.3.1.
- The small BIOS's source does not move here. The studio keeps it, and gets this BIOS as images
  only. The source here is split into one file per service group under `bios/`
  (`docs/conformance.md`).

## 8. Risks and open questions

- **Carts that read kernel data directly.** If a cart blits the font sheet itself or passes a
  kernel sample address to `33`, our kernel must put *something* at that address. The layout
  is interoperability; the content is ours. Phase 1 lists every such case.
- **A string carts check for.** If any cart checks the kernel for `Tiger` text, we carry the
  bytes it needs (Accolade) and never display them. None is known.
- **The battery store's format (exception, user-approved 2026-12-16).** No cart reads the
  console's store at `E000-F3FF`, but we check and write it in the console's format (spec 1.7:
  signature `AA AA AA AA`, the `F0`/length chain) so a player's records survive moving a
  console between the two BIOSes. A data format for interoperability (Sega v. Accolade, the
  EU Software Directive), not code or branding; `bios/store.s` records it.
- **Timing.** The hardest part. Phase 5 may show that some games depend on the exact cycle cost
  of a blit; then that cost is part of the spec, measured black-box.
- **Clean-room discipline with one developer.** The two rooms are sessions, not people. The
  provenance log and the agent's restricted access are what make that credible.
- **Hasbro.** Unlikely to care about a 1997 handheld, but no Tiger marks, art or sound, and a
  name of our own (not "Game.com BIOS"), keep it well clear.
- **Open after phase 8**: the open items are listed in section 5, with section 7 of
  `bios-spec.md`.
- **The BIOS's name** is COMplete (2026-12-16, `06bb97e`).
- **Settled 2026-12-17**: CI (`.github/workflows/ci.yml`) builds the images and runs `obios
  conform` and `obios check` on every push to `main` and every pull request; no dumps needed.
  Scenarios and smoke need carts and stay local.
- **Settled 2026-12-16**: the studio's Play switches to the full BIOS (with the start-slot-1
  preset and the vendored release images, section 7). Done (studio PR #17, 2026-12-23).
