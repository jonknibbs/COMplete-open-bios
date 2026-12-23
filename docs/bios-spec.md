# Open BIOS: behaviour spec

What the console's BIOS does, as a cartridge sees it. This is the build room's only source on
the Tiger kernel (`docs/plan.md` section 3). It says **what** happens, never how the Tiger code
does it. Facts come from the spec room's notes, coverage runs over the 22 commercial carts,
traces of carts calling services, and RAM and register dumps taken while the real BIOS runs.

Conventions in this document:

- Numbers are hex unless they carry a unit. `rrN` is the register pair `rN:rN+1`, high byte
  in `rN`. "Word at X" means big-endian (X high, X+1 low), as the CPU stores words.
- "Register file" means the SM8521's banked registers: `r0`-`r15` are register-file bytes
  `(PS0 & F8) + n`. A cart running with `PS0 = 00` has `r0`-`r15` at register-file `00`-`0F`.
- Cycle counts are CPU cycles at 5.5296 MHz (about 92,570 per frame at 59.73 Hz), measured
  in the emulator with DMA completing instantly (its default). Interrupt handlers that ran
  during a call are **excluded**. Real DMA takes extra time on top of the figures given; it is
  not measured yet.
- "Carts" counts come from coverage runs of the 22 commercial carts (launch, then a few
  presses, 6000 frames). Deeper play would raise some of them.

---

## 1. Conventions

### 1.1 The system-call gate (`20F1`)

A cart calls service *N* through a stub that every commercial cart links:

1. the cart executes `call stub`;
2. the stub pushes `rr6`, loads `r7 = N`, and jumps to `20F1`.

The gate then runs service *N* with **every register exactly as the cart had it before the
stub** (`rr6` included: the pushed `rr6` is popped before the service starts). The service
returns with `ret` straight to the instruction after the cart's `call stub`. So on entry to
the service the stack holds only the cart's return address, and `rr6` can carry arguments like
any other register.

- **Clobbered by every call**: RAM `012A-012B` (the gate's dispatch word: the selected
  service's address, written on every pass). Carts must not keep data there.
- **The gate is not re-entrant** (spec room, 2026-12-16, traced under the console's BIOS).
  The gate leaves interrupts as the caller had them (enabled, for carts) for its whole pass;
  it does not hold them off. It records the selected service in `012A-012B` about 36-50
  cycles after its entry (entry = the first cycle after the stub's jump lands on `20F1`) and
  starts the service from that word about 77 cycles after its entry. If an interrupt is
  **taken after the word is written and before the service starts** (an interrupt request
  becoming pending from about 36 to about 62 cycles after the gate's entry; requests before
  that are harmless, because the foreground's own write comes after the handler's) and the
  handler itself calls a service through `20F1` (a cart Timer1 handler that re-enables
  interrupts, 3.1), then:
  - the handler's call runs normally;
  - when the handler returns, the interrupted foreground call runs **the service the handler
    last called**, not the one it asked for, with the foreground's registers exactly as they
    would have reached its own service (`rr6` restored), and returns to the foreground's
    return address. The requested service does not run at all: nothing of it happens (for
    `2F`: no key scan, no queue read, no event consumed), and the cart sees whatever the
    substituted service returns. For a service that preserves `r0`, `r1` (e.g. `52`), the
    cart gets back its **own `r0`, `r1` from before the call**;
  - the substituted service thus runs twice (once in the handler, once in the foreground).

  Observed case: Wheel of Fortune (its Timer1 handler calls `52`, 3.1) waiting in a no-wait
  `2F` loop on its title while its jingle plays. When a tick lands in the window of a `2F`
  call, that call runs `52` instead and returns `r0 = 01`, `r1 = 00` (the values the cart had
  in `r0`, `r1` from its preceding `30` call), which the cart reads as touch event `01`
  (cell 0, 0) and leaves its title. No event is posted: the queue is not written. With the
  launch tap of the conform run (`1200:30:40:60`) it fell at about frame 1986; the frame
  moves with anything that shifts the cart's timing against the tick, since only the
  cycle position of the tick inside one `2F` call decides it. A BIOS whose gate has no such
  window (or a window at other cycles) loses or moves this exit.
- **Numbers `85` and up** are not in the Tiger table; calling them is undefined under the
  Tiger BIOS (the open BIOS may define new services from `85`).
- **Gate cost**: the gate itself adds a fixed few dozen cycles; the per-service figures below
  are measured from the stub's jump to the service's `ret`, so they include it.

**Argument and result registers.** There is no single rule; each entry says which registers
it reads. Three patterns cover most services:

| Pattern | Arguments | Results | Registers preserved |
|---|---|---|---|
| **A**: "copying" services (most graphics and text services, e.g. `00`, `10`, `11`, `18`, `19`, `1B`, `20`, `23`, `2E`, `28`, `29`) | `r8`-`r15` | none in `r0`-`r7`; some leave values in `r8`-`r15` | `r0`-`r7` always. `r8`-`r15` may change (each entry says how) |
| **B**: register-bank services (`1D`, and `70/71` through it) | register-file bytes `08`-`0F` (that is, `r8`-`r15` when the caller runs with `PS0 = 00`) | none | `r0`-`r7`; `r8`-`r15` as the entry says; `PS0` restored |
| **C**: direct services (input, timers, sound, link, storage, system) | `r0`-`r3` (some `rr8`) | `r0`-`r3` and carry | as each entry says |

Carts call every service with `PS0 = 00`. A pattern-B service reads its arguments from
register-file `08`-`0F` whatever the caller's `PS0`, and while it runs it uses register-file
`08`-`17`.

**Carry**: where a service reports success or failure it uses carry; the meaning differs per
service (some set carry for "found", some for "error"). Where an entry does not mention carry,
it is undefined on return.

**Interrupts on return**: no service leaves the master interrupt enable (`PS1` I flag) different
from how the cart had it. Services that need exclusive access save `PS1`, disable interrupts and
restore `PS1`. Services that wait (blits, get-event) change `IE0`/`IE1` while waiting and put
the cart's values back before returning. A request that arrives while a source is masked stays
latched and is taken after the service returns.

**Banks on return**: `MMU1` is never changed (kernel bank 2 stays at `2000-3FFF` for the life
of the system). Services that need kernel code or data elsewhere map it into `MMU2`, `MMU3` or
`MMU4` and restore that register before returning. Exceptions, by design: `45` (maps a bank for
the cart), `72-75` (switch the selected cartridge slot), and the launch itself. `PS0` is
restored by every service that changes it.

**Stack**: services run on the cart's stack. Measured worst cases during the coverage runs
were about 30 bytes below the cart's `SP` for most services and up to 40 bytes for the large
copies (`56`) and the delay (`51`, which nests a timer start and polling). A cart should leave
at least 48 bytes free below its `SP` when calling a service.

### 1.2 The interrupt tail (`2142`)

A cart that replaces the Timer1 handler (vector `0102`) ends it with `jmp 2142`, not `iret`.
What `2142` does, as a handler sees it:

- it sets `MMU2` from **register `r14` of the register bank at `PS0 = 38`** (register-file
  byte `46`);
- it sets `PS0` from RAM `00A4`;
- it executes `iret`.

So the Timer1 contract (see 3.1) is: the handler is entered with `PS0 = 38`, `r14` holding
the interrupted code's `MMU2`, and `00A4` holding the interrupted code's `PS0`; it may use the
other registers of that bank freely; it must leave `r14` and `00A4` intact (or put them back)
and end with `jmp 2142` and `PS0 = 38`. Commercial carts that chain or replace the system tick
push `00A4` and `r14` on entry and pop them before the jump.

### 1.3 The event post (`22FA`)

`call 22FA` appends one event to the queue (section 4).

- **In**: `r0` = event code, `r1` = event parameter (usually 0).
- **Out**: carry clear = posted; carry set = queue full, the event is not queued (neither
  pointer moves). See 4.1: a failing post seen from the key scan still writes the code byte
  into the unused entry; not yet confirmed for a direct call.
- **Preserves** every register except the flags. Interrupts are disabled while the queue is
  updated and the caller's `PS1` (interrupt enable) is restored on return, so it is safe from
  both main code and handlers.
- Coverage: called directly by carts' own timer and sound code (Lights Out, Frogger and
  others).

### 1.4 RAM interrupt vectors (`0100-010F`) and bank bytes

Each hardware interrupt the BIOS routes goes through a 16-bit vector in RAM and a bank byte.
When the interrupt is taken, the BIOS saves `MMU2`, sets `MMU2` to the bank byte, and transfers
to the vector address. A cart retargets an interrupt by writing the vector (and, if its handler
is in the `4000-5FFF` window, the bank byte), with interrupts disabled.

| Vector | Source | Bank byte | Default bank | How the handler is entered | How it must end |
|---|---|---|---|---|---|
| `0100` | UART | `00A5` | `02` | called, cart's registers | `ret` |
| `0102` | Timer1 | `00A6` | `02` | **jumped to**, `PS0 = 38` (1.2) | `jmp 2142` |
| `0104` | PIO | `00A7` | `02` | called | `ret` |
| `0106` | Timer0 | `00A9` | `02` | called | `ret` |
| `0108` | Clock timer | `00AA` | `02` | called | `ret` |
| `010A` | External | `00AB` | `02` | called | `ret` |
| `010C` | NMI | `00B3` | `03` | called | `ret` |
| `010E` | Watchdog | `00B2` | `02` | called | `ret` |

The DMA and LCD interrupts are not routed through RAM: DMA completion only wakes a `halt`, and
the LCD interrupt is ignored.

- For "called" vectors the BIOS restores `MMU2` and executes `iret` after the handler's `ret`.
  These handlers run on the interrupted code's register bank and stack, so they must save any
  register they use.
- Defaults: UART, Timer1 and the clock timer have real handlers (sections 3.1-3.3). The PIO,
  Timer0, External, NMI and Watchdog defaults do nothing useful and the BIOS never enables
  those sources; a cart that enables one installs its own handler first.
- Carts read the default vectors to chain to them and write them back on exit (Lights Out,
  Frogger, Batman and others; 19 carts reference `0100`, 23 reference `0102`, 5 reference
  `0108`). **The default clock-timer handler must also be enterable at its vector address
  plus 4**: Lights Out saves `[0108] + 4`, installs its own clock handler, and has that handler
  jump to the saved address; it restores `[0108]` from the saved value minus 4 and sets
  `00AA = 02` when it gets its exit message. Entering at +4 must perform the clock update
  unconditionally (it skips only the "sample playing" check described in 3.3) and end with
  `ret`. The default handler must live in `2000-3FFF`, because carts restore its bank byte to
  `02` and expect it to work with any `MMU2`.
- **The default UART handler must also be enterable at its vector address plus 8** (11 carts
  do this; the contract is in 3.5, "Entering at + 8"). It too must live in `2000-3FFF`: the
  carts set `00A5` to their own bank, so the BIOS enters their handler, and they jump on to
  `[0100] + 8`, with `MMU2` = the cart's bank.
- Service `6F` writes a vector (slot `r0` < 6, address `rr2` → `0100 + 2*r0`) but not the
  bank byte.

### 1.5 Register banks used by the BIOS

The BIOS's handlers switch the register bank so they do not disturb the interrupted code.
Carts must not keep data in these register-file bytes while interrupts can run:

| Register file | Used by |
|---|---|
| `08`-`17` | pattern-B services (`1D`) while they run |
| `18`-`27` | the clock-timer handler (which re-enables interrupts while it runs) |
| `28`-`2F` | the default UART handler (its `r0`-`r7`, not saved; 3.5), while the UART interrupt is enabled |
| `30`-`37` | **carts**, not the UART handler: carts that chain to the UART handler keep the saved `[00A5]` in `31` and the saved `[0100]` in `32`-`33` (bank-28 `r9`, `r10:r11`) from installing their handler to restoring the default, across interrupts and service calls (3.5). The open BIOS must never write `31`-`33`; leaving all of `30`-`37` alone is simplest |
| `38`-`47` | the Timer1 entry bank (1.2); `r14` here (`46`) carries the saved `MMU2`. While the BIOS sample player runs (or between `33` and its start), the whole bank holds the player state (section 6, Sound, "The BIOS sample player") |
| `48`-`57` | the system tick |

A cart's own Timer1 handler may use the `38` bank, except `r14`, as long as no BIOS sample is
loaded or playing (carts that run their own sample player use this bank with the BIOS
player's layout).

### 1.6 Kernel RAM as carts see it

On-chip RAM is `0000-03FF`; `0010-007F` are hardware registers. Carts own `00C0-00FF`
(cleared by the BIOS at power-on), `01B0-01E7`, `0208-03BF` (above the stack's reach) and the
extended RAM below `F800`. `0198-01A7` was not seen in BIOS use; the open BIOS should leave it
alone too. Everything below is the BIOS's, and the open BIOS must give each byte the same
meaning, because carts read and write them directly: several carts carry their own copies of
the system tick, the tone sequencer and the sample player and run them on these bytes.

"Carts" here is from a static scan of all 24 cart images for absolute references (approximate:
it counts carts with three or more references).

| Address | Meaning as observed | Carts |
|---|---|---|
| `0080-0081` | Text cursor in **cells** (not pixels): column, row, counted from the window origin (service `10`; section 6, Text). The character services advance it | many (through services) |
| `0082-0085` | Text window in **pixels**: origin column (x), origin row (y), width, height (service `11`; `00` sets 0,0,C8,A0) | |
| `0087-008A` | Metrics of the current font mode (service `18`, section 6, Text): `0087` cell width in pixels (screen columns), `0088` cell height in pixels (screen rows), `0089` font sheet bank (a `DMBR` value; also the source bank of `60/61`), `008A` base offset of the font on its sheet (a sheet line for modes 0-2, a sheet position for modes 3 and up; section 6, Text, "Font sheets") | |
| `008B-0090` | Scratch: the window and cursor saved while `03`, `04`, `09`-`0C` draw (restored before they return) | |
| `0091-0092` | Blit-core scratch (section 6, Graphics, "Common facts"): after `1D`, `1C`, `26`, `27` and the fills, `0091` = the value `0089` had and `0092` = the `DMPL` the blit started from; `22` leaves `0091` = `DMPL`. Not meaningful to carts | |
| `0093` | Default DMA control byte for blits (service `2C` sets/clears bit 0, transparency); `00` sets `83` | |
| `0094` | Shown page: 0 = page 0 (`A000`), 1 = page 1 (`C000`). Kept equal to `LCDC` bit 6 by `00`, `54`, `55`, `57`, `5B` | |
| `0095-0099` | Scratch of the character and tiling services; values left behind are not meaningful. Measured: `01` changes `0095` and `0096` (`0096 = 01`); `02` changes `0095` and `0097`; `03` changes `0095` and `0098`; `04` changes `0095` and `0099`; `2B` changes `0095` and `0096`. `1C` uses `0095` (flags) and `0097-0099` (window bounds). The blit core leaves `0096` = `01` after `1D`, `00` after the other blit-core services | |
| `009A-009B` | Scratch, not colours. `009A` holds the cell height (`0088`) after a glyph is drawn at the cursor; after `03`, `04`, `09`-`0C`, `009A-009B` hold the cell (column, row) after the last character drawn (section 6, Text). `1C` leaves `009A` = the tile width; the clears `12`-`17`, `23`, `69`, `6A` and `5B` leave `009A` = the saved `DMPL` | |
| `009C` | Text colours: bits 6-7 = the colour (0-3) drawn for glyph **pen 3** ("foreground", service `19`); bits 0-1 = the colour drawn for glyph **pen 0** ("background", service `2D`); bits 2-5 unused (keep 0). `00` sets `C0` (foreground 3, background 0). See section 6, Text "Colours" | |
| `009D` | Text flags (section 6, Text "Cursor"). Bit 7: cursor style, set = underscore, clear = block (service `0F`). Bit 6: cursor-blink phase ("cursor glyph drawn"); also set on entry by most pattern-A graphics and text services and cleared by character output and `10`. Bit 5: cursor enabled (`0D` sets, `0E` clears). `00` sets `00` | |
| `009E` | Font mode (service `18`): 0, 1, 2 built in; 3-10 from the `1A` table | |
| `009F` | Characters left to draw in the current string service (`FF` = until the terminator) | |
| `00A0-00A3` | UART receive buffer write and read pointers | |
| `00A4` | `PS0` of the code interrupted by Timer1 (1.2) | carts with their own tick |
| `00A5-00AB`, `00B2-00B3` | Interrupt bank bytes (1.4) | |
| `00A8` | System flags. Bit 0: a sample is playing (set by `33`, cleared when it ends). Bit 1: sample paused/looping control (service `34`). Bit 3: set by `82`, cleared by `83`. Bit 4 or bit 7: the system tick skips the tick counter and software timers. Bit 5: auto-power-off disabled (`7D` sets, `7C` clears) | carts with their own tick |
| `00AC` | Sample player: Timer1 interrupt divider (counts 3 interrupts per sample; set to 3 by `34`'s start). Carts' own players use it with the same meaning (section 6, Sound, "The BIOS sample player") | carts with their own player |
| `00AD` | Sample player: system-tick divider (counts samples between ticks; 118 after a start, then 40) | carts with their own player |
| `00AE-00AF`, `011E-011F` | UART transmit buffer pointers | |
| `00B0` | Sample player: the current output level *V* (`80` at a start) | carts with their own player |
| `00B1` | Link configuration bits (service `3D`; bits 0-1 the enables, bit 3 / bit 4 set = the transmit / receive ring has a cart-set base, which `3E` resets to; 3.5) | |
| `00B4` | Tick divider for software timers: counts 10 ticks down, reloads with 10 | carts with their own tick |
| `00B5` | Tick divider for the key scan: counts 4 ticks down, reloads with 4 | carts with their own tick |
| `00B6` | Key auto-repeat counter (counts scans of the same held key) | |
| `00B7` | Code of the key or touch cell seen at the last scan (0 = none) | |
| `00B8-00B9` | Event queue read pointer (word; `0130`-`014E`) | |
| `00BA-00BB` | Event queue write pointer (word) | |
| `00BC` | System flags 2. Bit 2: auto-off period long (150 instead of 90 counts). Bit 3: toggles every clock second (auto-off counts on every other second). Bit 4: tick hook runs even when bit 4/7 of `00A8` stop the timers. Bit 6: a sample stream owns Timer1 | |
| `00BD` | Input flags. Bit 0: don't scan the touch grid. Bit 1: don't scan the buttons. Bit 2: get-event (`2F`) does not wait. Bit 3: a key scan is due (set every 4 ticks, cleared by the scan). Bit 4: auto-repeat enabled. Bit 5: auto-repeat hold-off running. Bit 6: touch lock-out running. Bit 7: the last event was a repeat | carts with their own tick |
| `0100-010F` | RAM interrupt vectors (1.4) | 23 |
| `0110-0111` | Set to `FF`, `F0` at power-on; meaning not identified | 10 |
| `0112` | Tick counter: +1 every system tick (about 203.4 Hz), wraps at 256. `00` from reset; the BIOS never resets it after that, and it keeps counting while the BIOS's own samples play (at their slower tick rate, 3.1). Its value at the start message: 2.5, "The tick at the start message" | 19 |
| `0120-0123` | BIOS warm-start marker. Not for carts | |
| `0124-0129` | Real-time clock: year, month, day, hours, minutes, seconds (3.3) | 2-5 |
| `012A-012B` | Gate scratch (1.1) | |
| `012D` | Entry bank of the cart being launched (copied from its header) | |
| `012F` | Auto-off countdown (3.4) | |
| `0130-014F` | Event queue (section 4) | 2-7 |
| `0150-0167` | Eight software timers, 3 bytes each: state (0 free, 1 running, 2 paused), then a 16-bit count (word). Timer *n* is at `0150 + 3n`. Timer 7 (`0165-0167`) is the system's (3.2) | 11 |
| `0168` | Active BIOS application (4 = cartridge while a cart runs) | |
| `0169` | System and sequencer flags. Bits 0 and 4: call the tick hook at `01AC` on every tick. Bits 1-2 and 5-6: tone sequencer channel state (services `48`/`49`). Cleared by `6E` | 17 |
| `016A-016F` | Tone sequencer: channel 0 and 1 data addresses (words at `016A`, `016C`) and banks (`016E`, `016F`) (service `48`) | 17 |
| `0171-0176` | Tone sequencer state | 17 |
| `0179` | BIOS screen state: the menu's animation state, and the state of the `79`/`81` dialogs while they run (blink timer number in bits 0-3, blink phase bit 4, selection bit 5; section 6, System). Put back by the `78` pop-ups; left changed by `79`/`81` | |
| `017A-017B` | Entry address of the cart being launched (word, from its header `+02`; e.g. `40 2F` for Centipede) | |
| `017C` | Cart presence (2.1, 2.7). Bit 0: a cart **runnable** from slot 1 (present, and header `+04` bit 0 set). Bit 1: runnable from slot 2 (`+04` bit 1). Bit 2: the cart to launch is in slot 2: set at detection when slot 2's cart is the only runnable one, and set or cleared by the two-cart chooser to the user's pick (so `07` after slot 2 is picked). Bits 3/4: header `+04` bit 2 of the slot 1/slot 2 cart, written only when that cart is runnable (otherwise left as they were; `0` from power-on). A present cart that is not runnable leaves its bits clear; its header bank is still in `017D`/`017E` | |
| `017D`, `017E` | Header bank of the cart in slot 1 / slot 2 (0 = none) | |
| `017F` | Countdown for the touch lock-out and repeat hold-off (in key-scan periods) | 23 |
| `0180-0197` | UART ring buffers and their bounds | 6 |
| `01A8-01AB` | Tone sequencer state | 17 |
| `01AC-01AD` | Tick hook address (word), called when `0169` bit 0 or 4 is set. Defaults to the BIOS's tone sequencer | |
| `01B8-01BF` | In the cart area, but written once by the BIOS at power-on, just after the power-on init (3) of the carts returns and before the system tick starts, with or without a cart: `01B8-01BB = 00`, `01BC-01BE = 01`, `01BF = 00`. Not written at the launch, at the start or at the wake. Meaning not identified (Lights Out writes the same `01 01 01` itself at its start). A cart's power-on init therefore sees `00` there, and its launch init and start see `01 01 01` unless it wrote them | |
| `01E8-01FF` | Font descriptor table (service `1A`): 8 entries of 3 bytes for font modes 3-10; entry *m* at `01E8 + 3(m-3)`: descriptor address (word), then the bank that was in `MMU2` when `1A` registered it. Not cleared by `00` or `6E` | |
| `0200` | First character code of the current font when its mode is 3 or up (byte 4 of the descriptor, copied by `18`). Modes 0-2 ignore it and do not change it | 6 |
| `0201` | Set while a `5E` delay waits; cleared when system timer 7 expires | |
| `0202-0203` | Display state, cleared by `00` | |
| `0204` | Set to 1 while service `12` scrolls, 0 after | |
| `0206` | Shown-page bookkeeping: 0 or 1 (`57`, `6C`, `6D`). Also the page the character services draw on (section 6, Text) | |
| `0207` | Cross-slot drawing armed for the next blit (service `73`; cleared by that blit and by `00`) | |
| `03C0-03FF` | BIOS stack area. At launch `SP` is `03FD` (section 2) | |

### 1.7 Battery RAM that carts depend on

Extended RAM `E000-FFFF` keeps its contents while the console is off. The BIOS uses the top
2 KiB:

| Range | Use |
|---|---|
| `F800-FBFF` | The **big save slots** of service `80`: slot A `F800-F9FF`, slot B `FA00-FBFF`, 512 bytes each (id byte, second id byte, 510 data bytes). Written only by carts (Indy 500), never by the BIOS (section 6, System) |
| `FC00-FC27` | Scratch, nothing persistent: `76`/`77` stage through `FC00-FC01`, `56` decodes each column into `FC00` onwards (to `FC27` for a 160-row image) and leaves its last column there |
| `FC20-FC5F` | Scratch: overwritten by service `4C` whenever it reorders records (overlaps the end of `56`'s buffer) |
| `FC60-FEDF` | **Ten save records** of 64 (`40`) bytes, in most-recently-used order (`FC60` is the newest). These are the console's **high-score store** (below) |
| `FEE0-FEE1` | The BIOS's own Solitaire best score (word, high byte first). Only the BIOS reads or writes it; carts never do |
| `E000-F3FF` | The BIOS's phone book, with its signature at `F3FC-F3FF`. Checked at every cold start (below, "The store check at a cold start"); carts never use it |
| `FEE2-FEE7` | The BIOS Calendar's remembered page (BIOS only; reset by the store check's reformat) |
| `FEE8-FFFF` | Not seen in use |

A save record: bytes `+0-1` the game id (word, high byte first; `0000` = free), byte `+2` a
byte the cart gave when the record was created, bytes `+3` to `+3F` (61 bytes) the cart's data.
Service `4C` (section 6) is the only way commercial carts reach them; they read and write the
data through the pointer it returns.

#### High scores

The console's BIOS **does** have a high-score feature, and these ten records are it. There is
no score service beyond `4C` (`4D` is unusable, section 6): carts write their score text into
their own record, and the BIOS's **High Score application** (an icon on the main menu) reads
the records and lists them. The BIOS never writes score data into a record.

**Display convention (cart-visible; the open BIOS must read it the same way).** A record is
listed when its id is not `0000` **and** its byte `+2` is `00`. A record with `+2` ≠ `00` is
a private save that the list skips (Castlevania keeps one with `+2 = 01` beside its listed
one). The records are taken in store order from `FC60` and the list **stops at the first free
record** (id `0000`); records after a free one are not listed. For a listed record, the data
is read as text in the BIOS font's character codes:

| Field | Where | Ends at |
|---|---|---|
| Game name | From `+3` | The first byte `01` (the separator) or `00` |
| Score | After the first `01` found in `+3` to `+0E` (the first 12 data bytes); if there is none there, from `+0F` | The first `00`, and never more than **9 characters** |

So a cart writes: name (at most 11 characters), `01`, score text (at most 9 characters), `00`.
The score is **free text, pre-formatted by the cart**: carts pad it themselves with leading
spaces or zeros, and some use non-digits (`%`, `:`, `_`, letters, e.g. a lap time or a level).
The BIOS shows the score text as given, aligned so that score columns line up (it does not
parse or compare numbers). A listed record whose name and score are empty (data starting with
`00`) shows as an entry with no text. Bytes after the `00` that ends the score are the cart's
own save data and are ignored by the list.

**Carts known to use it** (black box: each cart launched from the menu under the console's
BIOS with a few presses of A, then `FC60-FEDF` read): 22 of the 24 dumps create a listed
record by their title screen, each with its name and an initial score (zeros, spaces or a
placeholder): Batman and Robin, Castlevania (prototype), Centipede, Duke Nukem 3D, Fighters
MegaMix, Frogger, Game.com Internet, Indy 500, Jeopardy!, Lights Out, The Lost World,
Monopoly, Mortal Kombat Trilogy, Quiz Wiz, Resident Evil 2, Scrabble, Sonic Jam (three
records, one per game in it), Tiger Casino, Wheel of Fortune, Wheel of Fortune 2 and Williams
Arcade Classics (two records, one of them created empty). Henry and Tiger Web Link created no
record in that run. Every observed record uses `+2 = 00` for its listed record and the
name / `01` / score / `00` layout; some keep extra save bytes after the score's `00`.

**Clearing.** The list offers no way to delete or edit entries. The only clearing is the
**store check at a cold start**, described next. A cart's record otherwise survives until `4C`
recycles its slot for an eleventh game. A cart that overwrites `E000-F3FF` (for example
through service `63`) can therefore cost every game its record at the next cold start.

#### The store check at a cold start

Measured black box (2026-12-16): power-on from save states whose extended RAM was prepared
with records at `FC60`, a Solitaire score, marker bytes everywhere else, and the variations
below; then `E000-FFFF` compared after 200 frames.

**When.** Only at a **cold start** (CPU reset, as when the console first gets power), in
frame 0, before any cart is sent its power-on init. It is **not** repeated when the console
wakes from `6E` (Power): the wake does not run it, and the wake clears `00BC`, so bit 0 below
reads 0 after any wake. (The wake part is from reading; the emulator does not wake from `6E`.)

**The store** is the BIOS's phone book, kept in `E000-F3FF`:

- `F3FC-F3FF`: the signature, four bytes each `AA`.
- From `E000`: a chain of entries, each one byte `F0`, one length byte *n*, then *n* + 1 more
  bytes (so an entry takes *n* + 3 bytes and the next one starts right after it). The chain
  ends at a byte `FF` where an entry would start. An empty store is one entry with *n* = 0
  followed by the end: `E000-E003` = `F0 00 00 FF`. A lone `FF` at `E000` (no entries) is
  also accepted.
- Bytes after the `FF` up to `F3FB` are not checked.

**Unformatted** means either: (1) any of `F3FC-F3FF` is not `AA`; or (2) the signature is
right but walking the chain from `E000` meets a byte other than `F0` or `FF` where an entry
should start. Blank (all-`00`) extended RAM fails both. The console does not check that the
chain stays inside `E000-F3FB`; the open BIOS should treat a chain that runs past `F3FB` as
unformatted (the console's result then depends on whatever bytes follow).

**Unformatted: silent reformat.** No screen, no key needed. Results (all observed):

| Range | After the reformat |
|---|---|
| `E000-E003` | `F0 00 00 FF` (one empty entry, then the end) |
| `E004-F3FB` | `00`, every byte |
| `F3FC-F3FF` | `AA AA AA AA` |
| `F400-FBFF` | Untouched (both `80` big save slots kept) |
| `FC00-FC5F` | Untouched by the reformat (`FC00-FC27` changes anyway: the intro's `56` decode, 1.7 table) |
| `FC60-FEDF` | `00`, **every byte** (ids, the `+2` byte and all data), not only the ids |
| `FEE0-FEE1` | `0000` (Solitaire best score) |
| `FEE2-FEE7` | Reset to the BIOS Calendar's default page (the year and month it shows first; only the BIOS reads these six bytes) |
| `FEE8-FFFF` | Untouched |

The order matters slightly to carts: `E000-F3FF` and `FEE2-FEE7` are written before the cart's
power-on init message, but `FC60-FEDF` and `FEE0-FEE1` only **after** it returns, so a cart
reading records during its power-on init would still see the old ones. The reformat of
`E000-F3FB` is slow: it takes about 154,000 cycles of frame 0, which is why the power-on init
comes about 183,500 cycles after reset on a blank console (2.3).

**Formatted: the "data found" prompt.** When the store passes, the console does not go
straight on: it enables interrupts, starts the system tick and turns the LCD on with a prompt
screen: a box with three lines saying that data was found, that A keeps it and that B
clears it. It then waits, with no time limit, for a key event: **A** (`8B`) keeps everything
(nothing in `E000-FFFF` is written); **B** (`8C`) clears exactly as the silent reformat above
(observed byte for byte identical). Every other key, Power, Menu, Pause, and touches are
ignored. In both cases the boot then continues (the next frame after the key, the cart gets its
power-on init). On a real console this is what the player sees after a cold start with the
backup battery still holding the store, for example after changing the main batteries. The
wording and look are user-visible and ours to choose; the choice (keep or clear, nothing else)
and what each choice writes are what must match.

**`00BC` bit 0** is set when the store was reformatted at this cold start (silently or by B)
and clear when it was kept. It stays as set until `6E` clears `00BC`: nothing between the
store check and a cart's launch sets or clears it, whatever the check's outcome (the menu, the
Cartridge application, its start screen and the launch messages leave it alone). Measured
black box (2026-12-23) with a store left signed by an earlier run, power-on, A at the prompt
(frame 60), the Cartridge icon touched at frame 1250 (Lights Out in slot 1): `00BC` reads `00`
at the launch init (message 3, frame 1266) and `08` at the start message (frame 1504), bit 0
clear at both and at every frame sampled in between; the store and its signature unchanged.
With blank RAM (a silent reformat) the same points read bit 0 set (2.4, 2.5). The other bits
of `00BC` are as in 2.4 and 2.5 in both cases (bit 3 is the clock second's phase). The BIOS's own
applications use it to clear their battery data (the records, the Solitaire score, the
Calendar page) at their power-on init. Whether any cart reads it is not known (Questions).

**State at the cart's power-on init after the prompt.** Because the prompt ran the tick, a cart
whose power-on init follows a kept or cleared prompt does not see 2.3's state exactly. Observed
with Lights Out, A pressed at frame 60, init at frame 61: interrupts disabled again but
`IE1 = 50` and the Timer1 tick programmed and counting (`TM1C = 81`); the LCD on
(`LCDC = B0`); the tick counter `0112` and the clock advanced by the time the prompt was up;
`00BC = 08` (bit 0 clear, bit 3 toggling); text state in `0080-00BF` set up; the A event's
entry left in the queue's storage at `0130` (the queue itself empty); software timer 7 in
use. Cart RAM `00C0-00FF` is `00` as in 2.3. The open BIOS should give a cart the same kind
of state (tick running, interrupts disabled at the entry) after its own prompt; no cart is
known to depend on either version.

**A different signature in the open BIOS.** No cart reads `E000-F3FF` or the signature: no
cart calls `62`/`63`, and in a launch run of every dump (Cartridge touched at frame 1200, A
pressed ten times from frame 2500, 4,800 frames) none changed a byte of `E000-F3FF`. So no
cart-visible behaviour depends on the signature's bytes or the chain format. What a different
choice changes is only which records survive a cold start:

- If the open BIOS accepts the console's store (signature `AA AA AA AA` and a valid chain as
  above), a console moved from the console's BIOS keeps its records, and the player is asked
  keep or clear as on the console's BIOS.
- If it accepts only its own signature, the first cold start under it wipes `FC60-FEDF` on
  every console moved to it, silently.
- In the other direction, the console's BIOS accepts the store only if the signature and
  chain above are intact, so an open BIOS that writes `E000-F3FF` in another format (its own
  phone book, its own signature) costs every record at the first cold start after moving back.
  Keeping `E000-F3FF` in the console's format, or not writing it except when reformatting, avoids
  that.
- `FEE2-FEE7` hold the console's Calendar page, which only the BIOS reads. A console moved
  either way will find the other BIOS's bytes there; each BIOS should accept or reset what it
  finds there without harm. No cart reads them.

**What the player sees (user-visible; ours to redesign).** From the main menu the player opens
a High Score screen that lists, first, the BIOS's own Solitaire best score (always present,
shown as an unsigned decimal number, `0` when none), then one entry per listed record in
most-recently-played order (so at most 11 entries), each showing the game name and its score
text. When the entries do not all fit, the list scrolls by touching up/down controls, which
are shown only when there is more to see (the D-pad does not scroll). Leaving is by a touch
control or the Menu key, which asks for confirmation (the BIOS's usual exit question); no
other actions exist (no clearing, sorting, per-game detail or name entry). The open BIOS may
present this however it likes, as long as it reads the records by the convention above and
does not write them.

Services `62`/`63` use `E000-FBFF` as their save area (`63` writes it, `62` reads it), which
includes both `80` big save slots but none of the scratch at `FC00` or the save records; no
cart calls them (section 6, Graphics).

### 1.8 Kernel image requirements set by the console's internal ROM

The 4 KiB internal ROM is part of the CPU. If the open BIOS ships its own internal-ROM image
for emulators, nothing here applies to it. To run on a real console, the external kernel image
must satisfy the console's internal ROM, which (as observed) does this at reset: maps kernel
banks 2, 4 and 3 into `MMU1`, `MMU2` and `MMU4`, sets `SP = 03C0` and `SYS = 46`, clears
`IE0`/`IE1`, and then

- requires the 9 ASCII bytes `Tiger DMG` at CPU `202F` (kernel bank 2), and
- requires the byte at CPU `20F0` + the byte at CPU `2580` (both bank 2) + the first byte of
  kernel bank 4 to be `00` modulo 256,

and on success jumps to `2054` with interrupts disabled; on failure it locks up. It routes the
hardware interrupts to fixed kernel entry points, 3 bytes apart: Timer0 `2039`, External
`203C`, UART `203F`, LCD `2042`, Timer1 `2045`, Clock timer `2048`, PIO `204B`, Watchdog
`204E`, NMI `2051`. The DMA vector and the unused ones return immediately inside the internal
ROM. The string is carried only because the internal ROM checks for it, and is never displayed.

**Timing and state at kernel entry** (measured in the emulator, 2026-12-17; cycles as gc-core
counts them, with the console's internal ROM and an external kernel that passes both checks):

- **Reset to `2054`**: the first kernel instruction at `2054` starts on **cycle 484** after reset
  (reset itself is cycle 0). The count does not depend on the kernel's contents as long as both
  checks pass; a failing kernel never arrives. Nothing runs between reset and `2054` but the
  internal ROM, and it takes no interrupt (they are disabled throughout).
- **State at `2054`**, beyond what is listed above: interrupts disabled (`PS1` bit I clear),
  `PS0 = 00`, `P0C = 00`, `IE0 = IE1 = 00`, `SP = 03C0` with nothing pushed. Flag Z is set; C
  and H are whatever the checksum addition left and so depend on the kernel's bytes. `r0 = 00`,
  `r1 = 00`, `rr4 = 2038` (the address just past the signature); `rr2` holds a value inside the
  internal ROM. A kernel should not rely on any general register, flag or other I/O register at
  entry (on hardware, registers the internal ROM does not write are not known to start at `00`).
- **Interrupt routing cost**: for every routed source (Timer0, External, UART, LCD, Timer1,
  Clock timer, PIO, Watchdog, NMI) the first instruction at the source's kernel entry point
  starts **6 cycles** after the interrupt is taken, i.e. after the CPU has pushed the return
  address and `PS1` and fetched the vector. The 6 cycles are the same for every source; the
  routing changes no register, flag, `PS0`, `MMU` or stack contents. Measured for Timer1 (`2045`) and the Clock timer (`2048`); the build room's black
  box measurement agrees for Timer1 and UART (`203F`). A kernel whose CPU vectors pointed
  straight at its entry points would therefore see each handler 6 cycles early.
- **DMA and the unused vectors**: the interrupt is taken and returned from at once, with nothing
  else run; the interrupted code resumes 12 cycles after the interrupt is taken (in gc-core, with
  the 16-bit stack that `SYS = 46` selects). No kernel code runs, so a kernel cannot hook DMA
  completion through the internal ROM; the interrupt only ends a `halt`.
- In gc-core the CPU's interrupt entry (pushes and vector fetch) takes no cycles of its own, so
  the 6-cycle figure is the whole difference between the two routings there; on hardware the
  entry cost is the CPU's and is the same with either routing.

---

## 2. Machine state at cart launch

### 2.1 Header checks (which carts the BIOS will run)

The BIOS looks for a cart header at the start of cart bank `20`, then `40`, then `80` (MMU
values; bank `20` is the first 8 KiB of the cart). The header bank is the first of those
whose bytes `+05` to `+0D` are the ASCII string `TigerDMGC`. Header fields the BIOS uses
(offsets from the start of the header bank):

| Offset | Size | Use |
|---|---|---|
| `+01` | 1 | Entry bank (MMU value), loaded into `MMU2` at every call to the cart |
| `+02` | 2 | Entry address (word, high byte at `+02`), called for every message (2.2). Most carts have `4020`; **Batman and Robin, Centipede and Frogger have `402F`**, and Batman and Robin has no code at `4020`, so the BIOS must call the address in the header |
| `+04` | 1 | Flags: bit 0 = may run from slot 1, bit 1 = may run from slot 2, bit 2 = copied to `017C` bit 3/4, bits 3-4 = the chooser icon's form (below) |
| `+05` | 9 | `TigerDMGC` |
| `+0E` | 1 | Chooser icon bank; `00` = no icon |
| `+0F`, `+10` | 1 each | Chooser icon location: with `+04` bit 3 clear, the sheet line and the position along the line (as `1D`'s `r10`, `r11`); with bit 3 set, an address (word, high byte at `+0F`) |
| `+11` | 9 | The cart's name (ASCII), shown by the chooser when `+0E` is `00` |
| `+1A`, `+1B`, `+1C` | 1 each | Header checksum: `([+1A] + [+1B]) XOR A5` must equal `[+1C]` |

The chooser icon (2.7) is 64 × 64 pixels, read from the cart's own slot. `+04` bit 3 clear: a
rectangle of a 256 × 256 sheet, drawn as `1D` draws it (bank `[+0E]` in `1D`'s 16 KiB units,
sheet line `[+0F]`, position `[+10]`, opaque). `+04` bit 3 set: a compressed image in the
format of `56` (bank `[+0E]` as `56`'s `r11`, address at `+0F`, 64 rows by 64 columns), drawn
transparent when `+04` bit 4 is set, opaque otherwise.

A cart passes when the string matches, the checksum holds, and a second test passes: the low
four bits of `[+1C]` select one of 16 sets of three cart locations (each a bank in the same
256 KiB block as the header bank and an address in `6000-7FFF`), and the three bytes there
must add up to `5A` modulo 256. The location sets are Tiger data and are not reproduced here;
every commercial cart passes. **The open BIOS need not apply this second test** (a permissive
BIOS runs every cart the Tiger one runs). A cart that fails any check is treated as absent.

A cart that passes is "present" (its header bank goes in `017D`/`017E`) and receives init
messages; it is "runnable" from a slot only if the matching flag bit (`+04` bit 0 or 1) is set.
A present cart that is not runnable from its slot:

- still gets every init message (power-on, Cartridge start, wake), with its own header
  copies in `017A`/`012D` and its slot selected, like any present cart;
- is not counted in `017C` (its runnable bit, and its bit 3/4, stay clear) and is never
  offered: it is left out of the two-cart chooser, gets no start message, and nothing on
  screen mentions it. The user cannot launch it from that slot.

So the Cartridge application counts only runnable carts:

| Runnable carts | What the Cartridge application does |
|---|---|
| Two (one per slot) | Shows the chooser (2.7); the start goes to the cart picked |
| One | Launches it at once, with no chooser, whatever is in the other slot (Lights Out in slot 1 with Centipede in slot 2 launches Lights Out; Centipede in slot 1 with any cart in slot 2 gets the chooser) |
| None (no cart, or only carts not runnable where they are) | The same as with no cart: a box asking for a cartridge over the menu (the open BIOS words and draws its own) for about 117 frames (observed frames 1266-1383 after a touch at 1200), then the menu again. The present cart still got its init (3) |

Header `+04` values of the commercial carts: `03` (both slots) for all but three. **Centipede
has `11`: slot 1 only.** Game.com Internet has `1B` and Tiger Web Link `0B`: both slots, with a
compressed icon. No commercial cart sets `+04` bit 2.

### 2.2 The message protocol

The BIOS calls the cart's entry (`[+02]` in bank `[+01]`, via `MMU2`) with a message in `r2`,
like one of its own applications. Each call is a `call`; the cart returns with `ret` and a
result in `r0`.

| `r2` | When | What the BIOS does with the result |
|---|---|---|
| `3` | **Init.** At power-on (frame 1, before the intro), to every present cart, slot 1 first. Again to every present cart when the user starts the Cartridge application. Again after waking from power-off (`6E`) | Ignored |
| `0` | **Start.** Once, after the second init, to the cart being launched | `r0 = 0`: the cart is then called with message 1. Anything else: the cart gets message 2 and the BIOS returns to its menu |
| `1` | **Step.** Repeatedly, as long as the cart returns from each call | `1`: the BIOS handles the event code in `r1` as a menu event (it may start a BIOS application), then calls again with 1. `2` or `3`: message 2, then back to the menu. Any other value (`0`, `4` and up): call again with 1 |
| `2` | **Exit.** When the cart asks to stop (above), and from `6E` (power off) | Ignored |

Most commercial carts stay in their own loop after message 0 and never return. **The three
`402F` carts (2.1) return `r0 = 0` from message 0 and run their game from message 1**:
Centipede and Frogger return at once (message 1 arrives in the same frame as the start, frame
1504 for a touch at 1200), Batman and Robin after its opening (message 1 observed at frame
1693). Message 2 comes from `6E` and from carts that return on purpose. Carts restore what
they changed (vectors, bank bytes) when they get message 2.

On every call: `MMU2` = entry bank, the cart's slot is selected in `P3` (bit 6 set and bit 7
clear for slot 1; bit 7 set and bit 6 clear for slot 2; the slot selection changes only bits
6-7, the rest of `P3` is kept as read), `PS0 = 00`, and only `r2` is meaningful among the
registers.

### 2.3 State at the power-on init message (frame 1)

Measured with Lights Out in slot 1 (about 183,500 cycles after reset):

- Interrupts **disabled** (`PS1` I clear), `IE0 = IE1 = 00`; the system tick is not running
  yet (`TM1C = 00`); `CLKT = 80`.
- `SP = 03F4` at the entry (the return address is on the stack), `PS0 = 00`.
- `MMU1 = 02`, `MMU2` = entry bank, `MMU3` = header bank, `MMU4 = 03` (kernel).
- `P0C = 00`, `P1C = FC`, `P2C = FF`, `P3C = A2`, `SYS = 46`, `CKC = A3`.
- `P3` reads `7F`: slot 1 selected, bits 0-1 (DTR, RTS) high from the reset value `33`, bits
  2-3 the far end's lines (inputs; 1 with no cable). `P3C` is never changed after reset.
  Section 6, "The link lines".
- The LCD has not been set up (`LCDC = 00`); carts call service `00` here themselves.
- Kernel RAM: vectors and bank bytes at their defaults; the event queue empty; `00BC = 01`
  (bit 0: the store was just reformatted, 1.7), `00BD`, `00A8` both `00`; the clock at its
  power-on default (3.3).
- All of the above is for blank extended RAM, where the store check reformats silently (most
  of the 183,500 cycles is that reformat). When the store is valid the console first shows its
  keep-or-clear prompt, and the init then sees the tick running, `IE1 = 50`, the LCD on and
  `00BC` bit 0 clear unless B was chosen (1.7, "The store check at a cold start").

### 2.4 State at the start message

Measured with Lights Out in slot 1, the Cartridge icon touched at frame 1200 and held for 60
frames:

| Frame | What happens |
|---|---|
| 1265 | The Cartridge application starts: carts are re-detected, init (3) sent to each present cart |
| 1265-1504 | The BIOS's cartridge-start screen and jingle (about 240 frames, the same as service `6B`) |
| 1504 | Start message (0) |

With a runnable cart in each slot (2.1), a chooser screen (2.7) comes between the init and the
start screen, and the start goes to the chosen cart. After the chooser, `00BD` differs from the
list below: bits 0-2 and 4 are clear (get-event **waits**, both scanned, no auto-repeat;
observed `00` in the chooser and `08`, a scan due, after the start), and `017C` bit 2 holds the
pick. A cart that never sets its own input mode (Centipede) therefore gets a waiting get-event
when launched through the chooser, and a non-waiting one when launched alone.

At the start message:

- Interrupts **enabled**. `IE0 = 00`, `IE1 = 50` (Timer1 and clock timer). The system tick runs
  (`TM1C = 81`, `TM1D = 18`) and the clock timer runs.
- `SP = 03FD` (one return address, back to the BIOS, at `03FE-03FF`). `PS0 = 00`.
- `MMU1 = 02`, `MMU2` = entry bank, `MMU3` not meaningful (observed `00`), `MMU4 = 03`.
- `P3` selects the cart's slot (Lights Out in slot 1: `P3 = 7F`; bits 2-3 are the far end's
  lines, 1 with no cable; section 6, "The link lines"). `P0C/P1C/P2C/P3C` as at init.
- LCD: `LCDC = B0` (page 0 shown), `LCH = 07`, `LCV = 27`, `DMPL = E4`. VRAM holds the last
  frame of the cartridge-start screen; page 0 is shown.
- Sound generators silent (`SGC = 00`). The sound wave RAM (`0060-007F`) holds the waveform the
  BIOS loaded at power-on, the same single-cycle sine-like wave in both generators. Carts do
  need it: Centipede's music plays on it without loading its own (section 6, Sound, "Tone
  sequencer"), so the open BIOS loads a waveform of that kind (its own) at power-on.
- `00BD = 04`: get-event does **not** wait, buttons and touch both scanned, no auto-repeat.
  Carts set their own mode with service `30` (19 carts do).
- `00BC` bit 0 as the cold-start store check left it: set after a reformat (blank RAM, as
  measured here, or B at the prompt), **clear** after a kept store (A at the prompt); the start
  does not change it (1.7). Bit 3 toggles every second (3.4). `00A8 = 00`; the auto-off countdown
  `012F` running (3.4); system timer 7 running; the event queue **empty** (read and write
  pointers equal, but not reset to `0130`: they are wherever the BIOS's own screens left them,
  and the ring still holds the old entries, mostly `90`, behind them). Carts must not read the
  ring's bytes directly at start.
- Header copies: `017A-017B` = entry address, `012D` = entry bank, `017C-017E` per 1.6.

### 2.5 What else init and start handlers can observe

Measured with Lights Out in slot 1: power-on, the Cartridge icon touched at frame 1200, and
(separately) Power pressed at frame 2000 to power off and again at frame 2300 to wake.

**The three kinds of init message differ.** A cart's init handler must work in all three:

| | Power-on init | Init when the Cartridge application starts | Init after waking (`6E`) |
|---|---|---|---|
| When | Frame 1 (2.6) | Just before the cartridge-start screen (2.6) | In the frame Power is pressed to wake, before the BIOS replays its intro |
| `SP` at the entry | `03F4` | `03F3` | `03F6` |
| Interrupts | Disabled, `IE0 = IE1 = 00`, tick not running | Enabled, `IE1 = 50`, tick and clock running | Enabled, `IE1 = 50` (with both requests raised, so a tick and a clock second are taken as soon as interrupts allow), tick and clock running |
| LCD and VRAM | `LCDC = 00`; VRAM as at reset | The BIOS menu on screen (observed on page 1, `LCDC = F0`) | `00` has just run: `LCDC = B0`, both pages cleared, `DMPL = E4`, text state reset |
| `0168` | `04` | `04` | **`00`** |
| Bank bytes `00A5-00AB`, `00B2-00B3` | Defaults (`02`; `00B3 = 03`) | Defaults | **All `00`**: the wake clears `0080-00FF` and does not restore them. The default handlers still work, because they live in `2000-3FFF` (1.4) |
| Vectors `0100-010F`, tick hook `01AC` | Defaults | As the BIOS left them (defaults) | **Kept** from before power-off: a cart that did not put them back on message 2 still owns them |
| `00BC` / `00BD` / `00A8` | `01` / `00` / `00` (bit 0 clear, and bit 3 possibly set, after a kept store: 1.7) | `01` with blank RAM; bit 0 is the store check's result, so `00` (bit 3 aside) after a kept store (1.7) / as the menu left it (observed `24`) / `00` | Cleared at the wake; `00BC` bit 3 then toggles each second / `00` / `00` |
| Cart RAM `00C0-00FF` | `00` | As the cart left it | **`00`** (cleared at the wake) |
| Cart RAM `01B0-01E7`, `0208-03BF` | `00` (`0198-03FF` cleared at reset). Just **after** the power-on init returns (before the tick starts) the BIOS writes `01B8-01BB = 00`, `01BC-01BE = 01`, `01BF = 00` (1.6) | As the cart left it (`01BC-01BE = 01` unless the cart changed them) | As it was before power-off (not rewritten at the wake) |
| Extended RAM `E000-FFFF` | Battery-backed; kept, except as the cold-start store check leaves it (1.7, "The store check at a cold start"): on a reformat, `E000-F3FF` and `FEE2-FEE7` are already rewritten at this message, while `FC60-FEDF` and `FEE0-FEE1` are cleared only after it returns | Same, never touched | Kept: the wake does not repeat the store check |
| Tick counter `0112` | `00` | Running, never reset since power-on (standard run: `B1`) | Kept, running |
| Tick dividers `00B4`/`00B5` | `00`/`00` (loaded when the tick starts) | Just reloaded (`0A`/`04`): the Timer1 tick is restarted about 2,200 cycles before this init (below) | Reloaded (`0A`/`04`) |
| Clock `0124-0129` | Power-on default (3.3) | Running | Kept; it did **not** advance while the console was off (3.3) |
| Auto-off `012F` | `5A` | Counting (reloaded by the touch that launched) | Kept; not reloaded by the wake |
| Event queue | Empty, pointers `0130` | Empty, pointers wherever the menu left them | Empty, pointers `0130` |
| Software timers `0150-0167` | All free (`00`) | Timer 7 running; 0-6 as the BIOS left them (observed free) | All cleared, then timer 7 restarted by `00` |
| `0169` | `00` | `00` | `00` |
| `MMU3` | Header bank | Header bank | Header bank |
| UART | `URTT = FF`, `URTS = 42`, `URTC = 00`; ring bounds at `0190-0197` set to the default rings (`0180`, `0188`, 8 bytes each) | Same | Ring bounds reset to the defaults |

At every init: `MMU1 = 02`, `MMU2` = entry bank, `MMU4 = 03`, `PS0 = 00`, `P3` selects the slot
of the cart being called (each present cart is called in turn, slot 1 first), `017A-017B` and
`012D` hold the header copies **of the cart being called**, and `017C-017E` are already filled
in for both slots. Registers other than `r2` hold leftovers (not meaningful). The result in
`r0` is ignored.

**After an init, before the start message**, the BIOS draws its cartridge-start screen and
plays its own samples for about 239 frames (2.6). During that time the clock pauses for the
samples (3.3), VRAM is overwritten, the DMA registers and `0091-009D` are changed by the BIOS's
drawing, and `0179` (BIOS screen state) is changed. Anything a cart set up in its init beyond
its own RAM must be set up again at start. What carts set in their init and still see at
start: their own RAM, and their vectors and bank bytes (the BIOS's sample player borrows the
Timer1 vector while its samples play and puts back what it found). `0169` and `01AC` were
observed unchanged.

**At the start message**, in addition to 2.4: the call is made by a **jump** from inside the
BIOS's Cartridge application, so the only return address on the stack (`03FE-03FF`) leads back
to the BIOS's main loop, which applies the result rules of 2.2. Registers other than `r2` hold
leftovers. `IR0` bit 0 (LCD) is pending (the BIOS never enables it). `0094 = 00`, `0093 = 83`,
`009C = C0` and `009D` bit 6 set, left by the start screen's drawing. The clock reads about
6 seconds less than the time since power-on at a launch from frame 1200 (paused during the
BIOS's samples).

**The tick at the start message.** Carts that seed random choices from `0112` at or after the
start (Centipede, Mortal Kombat Trilogy) see the values below, so the whole system-tick
schedule from power-on to the start is given here. Measured with Tiger Casino in slot 1,
power-on, `--tap 1200:30:40:60` (the smoke input; "standard run") and, for comparison, taps at
1215, 1230 and 1250 (held 60 frames) and 1300 (held 5); up to the menu going idle also with no
cart and with Lights Out. Cycles are counted from reset; a frame number is the frame in
progress (frame *n* ends at vblank *n* + 1, as in 2.4). *P* is one regular tick period,
**27,179.09 cycles** (24 Timer1 counts of 1,132.46 cycles under the emulator's timer model,
3.1).

*Rules* (they hold for every segment below):

1. **Restart.** `TM1D = 18`, then `TM1C = 81` (the Timer1 count goes back to 0, so the partial
   period is lost), then `00B5 = 04`, `00B4 = 0A`. Regular tick requests then come at the
   restart + *k* × *P* (*k* = 1, 2, ...). Unless interrupts are masked, each is taken at the
   next instruction boundary, and `0112` is written about 95-110 cycles after the request. There is a restart at the tick's
   start at power-on, at every sample end, and at the launch.
2. **`0112`** counts every tick from the first. The BIOS **never resets it**, and it **keeps
   counting while the BIOS's own samples own Timer1** (intro, menu, the touch click, the
   start-screen jingle).
3. **Dividers and `TM1D`.** After *n* ticks since the last restart, `00B5` = 4 - (*n* mod 4)
   and `00B4` = 10 - (*n* mod 10), where 4 (or 10) means the divider ran out at the last tick
   and was reloaded (for `00B4`: the software timers counted at that tick). At cycle *C*,
   `TM1D` = floor((*C* - restart) / 1,132.46) mod 24.
4. **During a sample** (`TM1D = D0`, `TM1C = 80` written at its start; 3.1) the tick comes
   from the player: counting the sample's codes from 1, a tick runs after code 118 and after
   every 40th code from there (158, 198, ...), so a sample of *N* codes has
   1 + floor((*N* - 119) / 40) ticks before its end. *N* = 2 × *L* for a sample of size *L*
   (section 6, "Sample data format").
5. **At a sample's end** the restart is made while the last code is handled. If
   *N* - 118 is a multiple of 40, the tick due after code *N* runs just after the restart.
   Then **one more tick** follows as soon as the stop returns (a Timer1 request raised at the
   player's rate before the restart is still pending). So a sample end is followed by **one
   early tick**, or **two** (about 190 cycles apart) when *N* - 118 is a multiple of 40,
   1,500-5,800 cycles after the restart: the delay is the stop's `SGDA` ramp (`34` mode 0).
   Both count toward the dividers of rule 3. The **launch restart** has no sample and no
   early tick: its first tick comes one full *P* after it.
6. **At a sample's start**, interrupts are masked from about 68 cycles before its
   `TM1C = 80` write. A regular tick whose request comes after that is not taken: the count
   restarts and that tick is lost.
7. **Sample lengths in cycles** (from the `TM1C = 80` write to the restart) come to about
   3,650 cycles (the start's ramp-up, `34` mode 1) plus about 692 cycles a code: the
   player's nominal period is 690.1 cycles (3 interrupts of 230.04), stretched by passes
   that lose Timer1 requests (section 6, "The BIOS sample player", timing and lost
   requests: about 1.9 per 10 ticks with only timer 7 running). The tables give the
   measured lengths.

**Power-on to the menu going idle.** The tick starts (`TM1C = 81`, restart) right after the
power-on init of the carts and of the BIOS's own applications (2.6): at **206,823** with Tiger
Casino, 205,681 with no cart and 209,840 with Lights Out. Everything up to the menu going idle
then comes at fixed offsets from that start (*T*0), whatever the cart. At the start the BIOS
writes `IE1 = 50` and also `IR1 = 50` (Timer1 and clock-timer requests raised) before enabling
interrupts, so **one tick is taken at once** (`0112 = 01` 206 cycles after the restart) and the
clock counts its first second at once too.

| Segment (standard run) | Cycles | From *T*0 | *N* codes | Ticks in it | `0112` at its end |
|---|---|---|---|---|---|
| Tick start (restart) to the intro | 206,823-1,540,755 | 0 | | 1 at once + 49 regular | `32` |
| Intro sample (frames 16-201) | 1,540,755-18,609,600 | +1,333,932 | 24,678 | 614 | `98` |
| Gap | 18,609,600-24,274,195 | +18,402,777 | | 2 early (+4,548, +4,734) + 208 regular | `6A` |
| Menu sample 1 (frames 262-323) | 24,274,195-29,903,811 | +24,067,372 | 8,136 | 201 | `33` |
| Gap | 29,903,811-30,974,353 | +29,696,988 | | 1 early (+4,571) + 39 regular | `5B` |
| Menu sample 2 (frames 334-363) | 30,974,353-33,645,763 | +30,767,530 | 3,860 | 94 | `B9` |
| Gap | 33,645,763-33,651,142 | +33,438,940 | | 1 early (+4,571) | `BA` |
| Menu sample 3 (frames 363-408) | 33,651,142-37,840,770 | +33,444,319 | 6,056 | 149 | `4F` |
| Gap | 37,840,770-37,847,578 | +37,633,947 | | 1 early (+5,755) | `50` |
| Menu sample 4, the last (frames 408-445) | 37,847,578-**41,286,372** | +37,640,755 | 4,970 | 122 | **`CA`** |

The early ticks are given in cycles after the restart that precedes them. 1,482 ticks have run
at the last restart (`0112 = CA`, `00B5 = 04`, `00B4 = 0A`, `TM1D = 00`). Its early tick comes
4,923 cycles after it (41,291,295: `0112 = CB`, `00B5 = 03`, `00B4 = 09`). From then on, while
the menu is idle, only regular ticks run, at 41,286,372 + *k* × *P*: with no touch, after *k*
of them `0112` = `CB` + *k* (mod 256) and the dividers follow rule 3 with *n* = *k* + 1. (Standard
run: 2,617 regular ticks before the click starts, `0112 = 04`.) The menu takes the
Cartridge touch from about frame 433 (2.6), before this sample ends; a touch taken before
frame 445 was not measured.

**The launch** (the Cartridge touch taken, in the five runs; pressing A at frame 1200 started
nothing):

| Step | Standard run | Range in the five runs |
|---|---|---|
| Touch taken: event `1C` posted, software timer 1 started with 20 counts (`0153-0155`) | 111,745,977 (frame 1207; stylus down from frame 1200) | Taken 0-7 frames after the stylus goes down (1200 → 1207, 1215 → 1221, 1230 → 1236, 1300 → 1300) |
| Click sample starts (`TM1C = 80`) | 112,428,259 (frame 1214), 682,282 after the touch | 681,961-682,282 after the touch |
| Click: the kernel click (*N* = 638, *L* = 319, as `4E`), 13 ticks | Ends 112,873,434 (frame 1219), 445,175 long | 444,249-445,175 long |
| Early ticks after the click's end (rule 5: 638 - 118 = 13 × 40) | 2, at +1,572 and +1,758 | Same |
| Regular ticks after the click's end | 158 | 158 |
| The 160th tick after the click's end is timer 1's 20th count: it expires and `91` is posted | 117,168,146 | |
| **Launch restart** (the Cartridge application starts; no sample) | **117,177,337** (frame 1265), 4,303,903 after the click's end (158.35 *P*), `0112 = B1` | 4,296,932-4,304,065 after the click's end (158.10-158.36 *P*); 2,470-9,604 cycles after the 160th tick |
| Launch init (3) to the cart | 117,179,546, about 2,200 after the launch restart | |

From the touch being taken to the launch restart: 5,430,300-5,431,600 cycles (about 58.7
frames) in all five runs. On screen, nothing changes between the touch and the click's start;
in the click's first frame the menu screen is redrawn and in the next frame the touched icon's
area (about 50 × 30 pixels) changes once; after that the screen is **static** (nothing
blinks) until the frame after the launch restart, when the cartridge-start screen begins.

**The start message**, in cycles from the launch restart:

| Step | Standard run | Range in the five runs | Ticks | `0112` at its end (standard run) |
|---|---|---|---|---|
| Launch restart to the first start-screen sample | 7,157,584 = 263 *P* + 9,483 | 263 *P* + 9,343 to + 9,781 | 263 regular | `B8` |
| Start-screen sample 1 (frames 1343-1412): *N* = 9,322 (*L* = 4,661) | 6,448,071 long, ends 130,782,992 | 6,448,071-6,448,761 | 231 | `9F` |
| Gap | 2,337,851 = 86 *P* + 449 | 86 *P* - 35 to + 449 | 1 early (+3,099) + 86 regular (85 in the other four runs) | `F6` |
| Start-screen sample 2, the last (frames 1438-1490): *N* = 6,970 (*L* = 3,485) | 4,821,974 long, ends **137,942,817** (the **last restart**), 20,765,480 after the launch restart | 4,821,974-4,822,209; last restart 20,764,861-20,765,891 after the launch restart | 172 | `A2` |
| Last restart to the cart's entry (start message, frame 1504) | **1,341,822** = 49 *P* + 10,047 (139,284,639) | 1,341,726-1,341,822 | 1 early (+3,419; 3,419-3,440) + 49 regular | **`D4`** |

- **Ticks from the launch restart to the entry: 803** in the standard run (`B1` → `D4`), **802**
  in the four other runs (with the tap at 1230: launch restart at frame 1295, 119,891,557,
  `0112 = 15`; start at 141,998,603 with `0112 = 37`). The difference is rule 6 in the gap
  between the two start-screen samples: the 86th period ends 86 *P* = 2,337,402 cycles after
  the first sample's end, and the second sample's start comes 2,337,367-2,337,454 cycles
  after it in four runs (tick lost) and 2,337,851 in the standard run (tick taken, 348 cycles
  before the start). So whether a run gets 802 or 803 depends on a few hundred cycles of
  drawing time in that gap. With the mask of rule 6, the tick is taken when the second
  sample's `TM1C = 80` write comes more than about 86 *P* + 68 = 2,337,470 cycles after the
  first sample's end, and lost when it comes earlier; the open BIOS reproduces the standard
  run (803) only on the far side of that line, with a margin of tens of cycles at best, and
  the other four runs (802) only on the near side.
- The value at the entry is therefore `0112` at the launch restart + 803 (or 802), mod 256;
  `0112` at the launch restart follows from the menu tables above and the tap time.
- **Phase at the entry.** 50 ticks have run since the last restart (the early one and 49
  regular): the last about 9,950 cycles before the entry, the next about 17,200 after it.
  `TM1D` reads `08`, `00B4 = 0A` (it ran out at the last tick, so the software timers had
  just counted, and was reloaded) and `00B5 = 02`. This phase is the same in every run.

### 2.6 Shell timing that carts can see

Frames are counted from power-on, as by the emulator's `--frames`; one frame is about 92,570
cycles.

| Event | When |
|---|---|
| Power-on init (3) to each present cart | About 183,500 cycles after reset (during frame 1), before the intro starts. Right after the carts' inits the BIOS sets up its own applications' state (`01BC-01BE = 01`, 1.6), then starts the system tick: at 205,681 cycles with no cart, 206,823 with Tiger Casino, 209,840 with Lights Out (2.5, "The tick at the start message"). The intro and menu samples then follow at fixed offsets from the tick's start |
| The menu starts accepting the Cartridge touch | About frame 433. Touches before that are ignored, but a touch still held then is taken |
| Touch taken → Cartridge application starts, init (3) to each present cart | The touch is taken (event `1C`) 0-7 frames after the stylus goes down (observed); the click sample starts about 682,000 cycles later, and the launch restart comes 5,430,300-5,431,600 cycles (about 58.7 frames) after the touch is taken, the launch init about 2,200 cycles after that. The screen does not blink meanwhile. So the launch comes 59-66 frames after the stylus goes down; details in 2.5. Earliest observed: frame 511 |
| Init → start message (0), one runnable cart | 239 frames (the cartridge-start screen and its jingle, as `6B`). Earliest observed start: **frame 750** (touch held from before frame 433). A touch at frame 1200 gives the start at frame 1504; in general the start comes 297-310 frames after the touch |
| Timer1 tick restarts before the start | The Cartridge application restarts the tick (`TM1C = 81`, `TM1D = 18`, dividers `04`/`0A`) about 2,200 cycles before the launch init, and the end of the start screen's last sample restarts it again 1,341,726-1,341,822 cycles (about 14.5 frames) before the start message. Every sample end in between is a restart too. `0112` runs through all of them and is never reset; the full schedule, values and phase in 2.5, "The tick at the start message" |
| Two runnable carts | The chooser (2.7) appears in the frame the init is sent (frame 1266-1270 for a touch at 1200) and waits for the user; the start screen (239 frames) follows the pick |
| Power pressed under a cart that passes `88` to `78` (or calls `6E`) | Message 2 within about a frame; the LCD goes off about 8 frames after the call, or when Power is released if that is later (`6E` entry) |
| Power pressed again (wake) | Init (3) in the same frame, then the BIOS's intro and menu again; the cart does not get a start message until the user launches it again |

Carts that depend on this: none was seen to depend on the exact frame of the start message.
They do depend on the order (power-on init, launch init, start) and on the start-screen time
passing between the launch init and the start (timers, the clock and the queue move on in
between; 2.5). An open BIOS that launches faster is expected to work; matching the 239 frames
is only needed for frame-exact comparisons.

### 2.7 Slot 2 and cross-slot services

- Every commercial cart's header allows both slots **except Centipede**, which allows slot 1
  only (2.1). Any other cart can be launched from slot 2, through the chooser or alone; it then
  runs with `P3` bit 7 set and bit 6 clear. Centipede in slot 2 is present but never offered
  (2.1). Centipede with Quiz Wiz in slot 2 is the emulator's two-cart scenario.
- **The chooser** is shown only when both slots hold a runnable cart. It draws, on a plain
  screen, each cart's 64 × 64 icon (2.1; slot 1's on the left at column 20, row 38, slot 2's on
  the right at column 117, row 38, both on the shown page). A cart whose `+0E` is `00` gets a
  box in its icon's place with its 9-character name (`+11`) in it instead. An icon is drawn
  from whatever the header points at, unchecked: Centipede's fields do not point at an icon
  (bank `72` is beyond its 256 KiB) and it shows as noise under the console's BIOS. Then it waits for events (get-event waiting):
  - a touch in cells columns 1-4, rows 3-6 (4.2; the left icon) picks slot 1; columns 7-10,
    rows 3-6 (the right icon) picks slot 2. The pick sets `017C` bit 2 (slot 2) or clears it
    (slot 1) and loads that cart's header copies (`017A`, `012D`); then the start screen and
    the start message follow (2.4);
  - Menu (`87`) leaves the chooser and goes back to the BIOS menu; no cart is started;
  - Power powers off as anywhere in the BIOS;
  - other keys and touches elsewhere are ignored.
- **No commercial cart calls `70`-`75`**: none was seen in the coverage runs, and a static
  search of all cart images found no call to their stubs (the apparent matches are data or
  unrelated code). Nine carts link stubs for them as part of the full stub library (Batman and
  Robin, Duke Nukem 3D, Game.com Internet, Lights Out, Monopoly, Quiz Wiz, Wheel of Fortune 1
  and 2, Williams Arcade Classics).
- The chooser reads each cart's icon (2.1, `+0E`-`+10`) from that cart's slot; that is the
  only cross-slot read the BIOS makes on a cart's behalf in normal use.

---

## 3. Interrupts under the BIOS

### 3.1 System tick (Timer1)

Timer1 is programmed with `TM1C = 81`, `TM1D = 18`, giving **about 203.4 ticks per second**
(one every 27,180 cycles, about 3.4 per frame). On each tick, unless a cart has replaced the
vector:

1. **Every 4th tick** (`00B5`): set `00BD` bit 3 ("key scan due"), and run the touch and
   repeat timers: if `00BD` bit 5 is set, count `017F` down and clear bit 5 at zero; if bit 6
   (touch lock-out) is set, count `017F` down and at zero clear bit 6, set bit 5 and load
   `017F = 28` (40 scan periods of repeat hold-off). The two checks are independent and run
   in that order in the same period, on the one counter: when bits 5 and 6 are both set,
   `017F` drops by 2 per period (4.3).
2. If `00A8` bit 4 or bit 7 is set, skip to step 5.
3. `0112` += 1.
4. **Every 10th tick** (`00B4`, so about 20.3 times a second, 49.2 ms): every software timer
   whose state is 1 (running) counts down by 1. When timer *n* (0-6) reaches 0 the BIOS posts
   event `90 + n` and frees the timer (state 0); if the queue is full it leaves the count at 1
   and retries at the next period. When timer 7 reaches 0 no event is posted; the system
   restarts it at 10 counts, then ends any `5E` wait or, with no wait pending, blinks the
   cursor if it is on (3.2, "Timer 7's expiry"). This makes that tick about **385 cycles**
   longer than a count that does not expire, more with a blink; it comes after the same
   tick's `90`-`96` posts (timers are taken in order 0-7).
5. **Tick hook**: if `0169` bit 0 or bit 4 is set, call the routine at `[01AC]` (by default the
   BIOS tone sequencer, used by services `48`/`49`). When step 2 skipped the timers, the hook
   still runs if `00BC` bit 4 is set.

Keys are **not** scanned in the interrupt: the tick only marks a scan due, and the scan runs
inside service `2F` (section 6).

**While a sample plays** (started by `34` with `r0` bits 0-1 = 1, after `33` loaded it; see
"Sound and link" in section 6) Timer1 belongs to the BIOS sample player: `TM1C = 80`,
`TM1D = D0`, about **24,038 interrupts per second**, and `00BC` bit 6 is set. The player
outputs one sample every 3rd interrupt (about 8,013 Hz) and runs the system tick above (steps
1-5, unchanged) once every 40 samples, so the tick keeps going at about **200.3 Hz** (1.5%
slower than normal; the first tick comes 118 samples after the start). The tick counter,
software timers, key-scan flag and tick hook therefore keep advancing during samples; only the
clock and auto-off stop (3.3). When the sample ends or is stopped, `TM1C = 81`, `TM1D = 18`,
the dividers restart (`00B5 = 4`, `00B4 = 10`) and the Timer1 vector and bank byte are
restored from where the start saved them (see the `34` entry). When a sample **ends by
itself**, one tick (two when the tick after the last code is due) follows the restart within a
few thousand cycles; the exact rules are in 2.5, "The tick at the start message".

**While a `84` stream plays**, Timer1 runs at `TM1C = 81`, `TM1D = 15` (about 232.5 interrupts
per second) and every interrupt runs the system tick after the stream step, so the tick
counter, timers and key-scan flag run about 14% fast for the duration.

### 3.2 Software timers

Eight timers at `0150-0167` (1.6). Timers 0-6 are for carts (services `31`, `32`, `50`, `51`);
timer 7 is the system's: it runs from service `00` on as a free-running 10-count (about 0.49 s)
period, and services `52`, `5D` and `5E` restart it (section 5). One count is 10 system ticks
(49.2 ms, about 2.94 frames).

**Timer 7's expiry** (spec room, 2026-12-16; measured under the console's BIOS). While timer 7
is running (state 1 at `0165`), it expires on the 10th count step after its last restart
(`00`, `52`, `5D`, or its own previous expiry; after `5E`, the step its count runs out), so
once every 100 ticks (about 0.49 s) when nothing restarts it. Count steps are the ticks on
which `00B4` runs out (3.1 step 4), so which tick that is follows `00B4` as well as the count
at `0166-0167`. On the expiring tick, in this order:

1. Timer 7 is restarted: state 1, count 10.
2. If a `5E` wait is pending (`0201` non-zero), `0201` is cleared and the wait ends (the `5E`
   entry). Nothing else happens (no blink on that expiry).
3. Otherwise, if the cursor is on (`009D` bit 5 set), the cursor **blinks exactly as service
   `5A` would** at that moment (section 6, Text, "Cursor"): bit 6 is toggled; when it becomes
   set the cell under the text cursor is saved and the cursor glyph drawn, when it becomes clear
   the cell is restored. It uses the text cursor, font, page and colours as they stand when
   the tick is taken. With the cursor off (bit 5 clear) nothing is drawn and `009D` is not
   changed.

So a cart that turns the cursor on with `0D` and never calls `5A` still sees it blink, at
0.49 s per phase, in step with timer 7 (a cart that also calls `5A` adds its own toggles).

**Timing**: the expiring tick is longer than the same tick with timer 7 counting without
expiring by **385 cycles** when there is no wait and the cursor is off (the common case).
With the cursor on, the blink adds on top of that (measured with the font and cell the menu
leaves at a cart's launch): **+1,574** when it draws a block cursor (bit 7 clear), **+1,331**
an underscore cursor (bit 7 set), **+521** when it restores the cell. When the expiry **ends a
`5E` wait** it is **+287** (98 under the plain expiry; measured with the cursor on, which then
neither blinks nor changes `009D`; probe `t7-tick`). These cycles are part of whatever the tick
interrupted, so a service call (a waiting `2F`, for instance) that the expiring tick lands in or
ends is 385 cycles longer.

**State a blink leaves** (measured, probes `t7-blink`, `t7-off` and spec-room runs): after a
blink the DMA registers `35-3D` hold the values the blink's own copies and draw left, not what
they held before the tick; a blink that **draws** the cursor also changes `009A` (a restore
does not). Nothing else in `0080-00A0` or `0200-0207` changes except `009D` bit 6.

**A call the expiry interrupts** (spec room, 2026-12-16; measured under the console by moving a
`5A` call against the tick in steps of about 10 cycles). The console does **not** hold the tick
off while a call prepares a DMA: only the transfer itself is protected. So a blink that lands
inside a drawing call, after the call has set some DMA registers (or `009A`) and before its
transfer, replaces them, and that transfer uses the blink's values. Nor is `009D` bit 6 kept
consistent with the save area against the tick. What a cart sees, with the cursor on (block
style, 8 x 8 font):

- `5A` that **draws** (bit 6 was clear), the save area holding an older cell than the one now
  under the cursor:
  - tick before `5A` toggles bit 6, or after it finishes: harmless (two toggles in a row).
  - tick in a window of about **300 cycles** after the toggle, before the cell save: the blink
    restores the **stale** save area onto the cell, `5A` then saves that and draws the cursor.
    The next restore puts back the stale cell, not what was there: the text under the cursor
    reverts to an older character.
  - tick in a window of about **650 cycles** while `5A` draws the glyph: the glyph is drawn with
    the blink's DMA settings, at the wrong size or place (seen: a block 16 pixels wide spilling
    into the next cell, a partial block). The next restore covers only the cell, so stray pixels
    stay on screen until the cart redraws them.
  - tick at the very end: in a few placings bit 6 ends set with no cursor shown, so one phase
    of the blink is lost; nothing is left on screen.
- `5A` that **restores** (bit 6 was set, cursor shown), tick in a window of about **300 cycles**
  after the toggle, before the restore: the blink saves the cell **with the cursor in it** and
  draws again, `5A` restores that. The save area now holds the cursor image, so every later
  restore leaves the cursor glyph in the cell: a cursor stuck on screen until the cart redraws
  the cell (and while the cursor stays at that cell, it never appears to blink off).
- Other drawing calls (text, `1C`, `1D` and the rest) are exposed the same way while the cursor
  is on; not measured call by call.

No cart is known to show any of this: the windows are a few hundred cycles in each 0.49 s
phase, and only while the cursor is on (few carts use it).

**Stack**: the tick runs on the interrupted stack. Measured with a halted `2F` called at SP
`03FD` and the stack below pre-filled: the deepest byte written is `03E7` for a plain tick that
posts a timer event or an expiry that ends a `5E` wait, `03E4` for an expiry with the cursor
off, and `03D2` for an expiry that blinks (draw or restore, either style): a blink goes
**21 bytes** deeper than a plain posting tick, **18** deeper than a cursor-off expiry. With
the tick inside a `5A` (whose own deepest byte is `03E1`) the two together reached `03C4`.

*Black-box note* (the build room's `2f-*` probes): the probe runner's starting state has
timer 7 running with count 1 (`0165-0167 = 01 00 01`, `00B4 = 0A`). A case that writes
`00B4 = 01` makes the first tick a count step, and that step is timer 7's expiry: this is the
"first tick about 384 cycles long" seen when a setup call syncs on a timer of count 1. Syncing
on count 2 lands 10 ticks later, after the restart, and the measured call's own tick then
finds timer 7 at 9 or 8. It is not specific to the first tick or to launch; it recurs every 10
count steps. Under another BIOS the probe start has timer 7 at whatever count that BIOS left,
so to compare the two a probe should set `0165-0167` itself (for example `01 00 0A` to keep
the expiry out of the next 10 count steps, or `01 00 01` to put it on the next one).

### 3.3 Real-time clock (clock timer)

The clock timer interrupts once a second (`CLKT = 80`). The default handler:

- does nothing at all while a sample is playing (`00A8` bit 0), so **the clock stops and the
  auto-off countdown pauses during samples**. The +4 entry (1.4) skips only this check;
- otherwise runs the auto-off step (3.4) and then advances the clock by one second (below);
- re-enables interrupts while it runs (on register bank `18`, 1.5).

The clock bytes (all binary, not BCD): `0124` year, `0125` month, `0126` day, `0127` hours,
`0128` minutes, `0129` seconds. **One second's step**, as observed (black-box probes under the
console's BIOS, setting the bytes and reading them back with `36`/`35` a few seconds later):

- Seconds count 0-59, minutes 0-59, hours 0-23; each wraps to 0 and carries into the next
  field. A field already at or above its limit (possible only by writing the byte directly, or
  through `37`'s loose check, section 6) is incremented and **also carries every second** until
  it wraps past 255.
- **The day rolls over one day early**: when the incremented day reaches the month's length
  *N* (or is above it), the day becomes 1 and the month carries. So the day shown runs 1 to
  *N* - 1 and the last day of every month is never shown: January 30 is followed by February 1,
  April 29 by May 1, December 30 by January 1 of the next year. A day set to *N* or more (with
  `38` or directly) becomes 1 of the next month at the next midnight.
- **February has *N* = 28 in every year** under the emulator: February 27 is followed by
  March 1 in 1996 and in 1997 alike, so there is never a February 28 or 29. On real hardware
  the length used in non-leap years depends on processor state the BIOS never initialises, so it
  is not reliable; carts cannot depend on it either way. (The month lengths otherwise are the
  usual 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31.)
- Month counts 1-12; after 12 it becomes 1 and the year carries. A month of 0 or above 12
  (only by direct writes or `38`'s loose check) gives undefined day lengths.
- **Year base**: the year byte is the year minus **1980** (`10` = 1996). The BIOS's leap-year
  rule is the Gregorian one for 1980 + year (2000 leap; 2100 and 2200 not), which fixes the
  base even though (above) it has no visible effect. The year wraps from `FF` to `00`.

**Power-on default**: at every reset the clock is set to year `10`, month `0A`, day `0A`,
00:00:00, that is **10 October 1996, midnight** (the warm-start marker at `0120-0123` does not
preserve the clock across a reset). It then runs from the first clock interrupt.

**Lost time**: the clock does not advance while a sample plays (above; the missed seconds are
not made up: about 6 seconds are lost by the time a cart launched at frame 1200 starts) or
while the console is powered off by `6E` (the clock interrupt is disabled until the wake).
Waking keeps the value the clock had when it powered off.

### 3.4 Auto power-off

Driven by the clock interrupt, unless `00A8` bit 5 is set (service `7D`):

- `00BC` bit 3 toggles every second; on every other second `012F` counts down by 1.
- When `012F` reaches 0 the BIOS posts event **`88`** (the same code as the Power button) and
  reloads `012F` with `5A` (90, about 3 minutes) or, if `00BC` bit 2 is set, `96` (150, about
  5 minutes).
- When the new value is below 15 and odd, the BIOS posts event **`A8`** (a warning; about
  every 4 seconds in the last half-minute).
- `012F` is reloaded (90 or 150) by every key or touch event the scan posts, and by `7C`/`7F`.

The BIOS itself powers off only when the code handling event `88` does so (the menu does; a
cart does it by calling `6E`). A cart that ignores `88` keeps running.

Further observed facts:

- Which seconds count (build room, black box, probe `auto-off-parity`, 2026-12-12): `012F`
  counts down on the second that sets `00BC` bit 3, not on the one that clears it. With bit 3
  clear at the start, the 1st, 3rd, 5th... seconds count.
- The countdown is part of the clock step, so it stops whenever the clock stops (during
  samples, and while powered off; 3.3). It does **not** stop during the `79`/`81` dialogs or
  the Sound and Pause pop-ups of `78`, which keep calling the key scan and so reload it on
  every key.
- **Most carts pass `88` and `A8` to service `78`** with every event they get (Lights Out and
  others: 20 of the 24 cart images call `78`'s stub; 3 carts called it in the coverage runs).
  `78` turns `88` into a power-off (`6E`) and `A8` into a
  short warning tone (section 6, `78`). A cart that does not call `78` and ignores `88` never
  powers off by itself.
- The power-on value is `5A` (90 counts, about 3 minutes). Waking from `6E` does **not**
  reload `012F`: it keeps the value it had at power-off, and the BIOS's menu reloads it on the
  next touch.
- `00BC` bit 2 (the long period) is not set by any service; only one of the BIOS's own
  applications sets or clears it. It is `0` after reset and after a wake, so a cart sees it
  set only if the user changed that setting in the BIOS since then.

### 3.5 UART

The default UART handler (vector `0100`, entered by a call with `MMU2 = [00A5]`, section 1.4)
moves bytes between the UART and the two ring buffers that service `3D` sets up. It works on
**register bank `28`** (register-file bytes `28`-`2F`, its `r0`-`r7`) and does not save
them, so carts must not keep data there while the UART interrupt is enabled. It restores
`PS0`. On each interrupt:

1. Read `URTS` once (call the value *s*). If *s* bits 0-4 are all clear, return.
2. If *s* bits 0 and 1 are both set, clear `IR0` bit 3 (the pending UART request: both causes
   are served by this run).
3. **Receive** (*s* bit 0, receive buffer full): if the receive ring has room (advancing its
   write pointer would not make it equal to the read pointer), read `URTR`, store the byte at
   the write pointer and advance it (wrapping at base + size). If the ring is full, read
   `URTR` and drop the byte; nothing is reported.
4. **Transmit** (*s* bit 1, transmitter empty): if the transmit ring is not empty, write its
   oldest byte to `URTT` and advance the read pointer. If it is empty, nothing.
5. **Errors** (*s* bits 2-4: parity, framing, overrun): post event **`A5`** with parameter 0
   (lost if the queue is full). `A5` therefore means "link error", not "byte received";
   carts poll service `40` for data.

Ring state in RAM (set by `3D`, reset by `3E`): receive ring read pointer `00A0-00A1`, write
pointer `00A2-00A3`, base `0192-0193`, size `0196-0197`; transmit ring read pointer
`00AE-00AF`, write pointer `011E-011F`, base `0190-0191`, size `0194-0195`. All are words.
Equal pointers mean empty; a ring holds at most size - 1 bytes. Default buffers: transmit
`0180-0187`, receive `0188-018F` (8 bytes each). The BIOS sets these defaults before any cart
runs (observed at frame 300: bases `0180`/`0188`, sizes 8/8), so a cart may enable the link
with `3D` `r0 = 03` and reset with `3E` without setting up rings. `00B1` holds the link
configuration bits (see `3D`).

#### Entering at + 8 (carts that chain to the default handler)

Eleven carts put their own UART handler in front of the default one and continue into the
default at **`[0100]` + 8**: Castlevania SotN (prototype), Centipede, Duke Nukem 3D, Fighters
MegaMix, Frogger, Jeopardy!, Mortal Kombat Trilogy, Resident Evil 2, Scrabble, Tiger Web Link
and Williams Arcade Classics. If + 8 is not the continuation described here, these carts
receive nothing over the link (seen with Mortal Kombat Trilogy's VS KOMBAT under `gc-cli
link`: every interrupt dismissed).

What the carts do:

- **Install** (interrupts disabled; Mortal Kombat Trilogy does it after `3C`, before `3D`):
  push `PS0`, set the register pointer to bank `28` keeping `PS0` bits 0-2, save `[0100]` in
  bank-28 `r10:r11` and `[00A5]` in bank-28 `r9`, write their handler's address to `0100` and
  their current `MMU2` to `00A5`, pop `PS0`. **Remove**: the same, writing `r9` back to `00A5`
  and `r10:r11` back to `0100`. Between the two, bank-28 `r9`-`r11` (register file `31`-`33`)
  must survive every interrupt and service call (1.5).
- **Their handler** (entered by the BIOS's normal UART dispatch, by a call, `MMU2` = the
  cart's bank): push `PS0`; set the register pointer to bank `28` keeping `PS0` bits 0-2; read
  `URTS` once into bank-28 `r7`; optionally store it or call their own code (stack left
  balanced); load `rr2` = `r10:r11` + 8 and jump there.

So the default handler must meet this contract:

- **Its start** performs exactly those three steps (push `PS0`; register pointer = bank `28`
  with `PS0` bits 0-2 kept; *s* = `URTS`, read once, into bank-28 `r7`) and then is in the
  state below at + 8. Only the effect matters, not the bytes, but + 8 must be the first byte
  of an instruction. The carts' own prologue does the three steps in 8 bytes (2 + 4 + 2: the
  push of `PS0`, the masked move into `PS0` with mask `07` and value `28`, the move from
  `URTS` into `r7`), so the open BIOS can simply begin with those three instructions.
- **State at + 8**: on the stack, the interrupted code's `PS0` (one byte) above the return
  address into the BIOS's UART dispatch; register pointer = bank `28`, `PS0` bits 0-2 as on
  entry; bank-28 `r7` = *s*, the only `URTS` read of this interrupt; bank-28 `r2:r3` = the
  + 8 address, `r0`, `r1`, `r4`-`r6` and the flags undefined; interrupts still disabled (as
  the dispatch entered the handler); **`MMU2` = any value** (the cart's bank when chained).
- **From + 8 on** it must: take *s* from `r7` and **not read `URTS` again** (reading `URTS`
  clears its error bits 2-4, so a second read loses the error report and may disagree with
  *s*); do steps 2-5 above with *s*; work with whatever `MMU2` holds (so the code from + 8,
  like the start, is in `2000-3FFF`; anything it needs from `4000-5FFF` it maps itself and it
  puts `MMU2` back before returning); not write bank-28 `r8`-`r15`; end by popping `PS0` and
  returning with `ret` to the BIOS's dispatch, which restores `MMU2` and executes `iret`.
- `[0100]` must hold the default handler's start from before any cart runs (carts read it at
  install time and write it back on removal, with `00A5 = 02` back from their saved copy).

---

## 4. Events

### 4.1 The queue

`0130-014F` is a ring of **16 two-byte entries**: byte 0 the event code, byte 1 its parameter.
`00B8` is the read pointer and `00BA` the write pointer (words holding addresses
`0130`-`014E`); equal pointers mean empty. One entry is always left unused, so the queue holds
at most **15** events. A post when 15 are waiting fails with carry set (1.3) and neither
pointer moves, but it is not free of side effects: for the key scan in `2F` (probe `2f-wrap`)
the failing post still writes the event code into the unused entry at the write pointer
(`014E`, or `014A` with the queue wrapped). Whether the parameter byte is written too, and
whether the other posting paths do the same, is open (section 7). The queue is
emptied (both pointers set to `0130`) at power-on and on waking from `6E`, but not at launch.

Some services remove specific events from the middle of the queue, keeping the others in
order: starting a timer (`31`) removes any stale `90+n` for that timer, `50` removes the
`90+n` it reports, `32` (stop) removes it, and `4F` removes `A0`.

### 4.2 Event codes

| Code | Meaning | Posted by |
|---|---|---|
| `01`-`82` | Touch: cell (column *c* 0-12, row *r* 0-9) gives `01 + c + 13*r`. Columns run left to right across the 200-pixel width, rows top to bottom across the 160-pixel height | Key scan in `2F` |
| `83` | Up | Key scan |
| `84` | Down | Key scan |
| `85` | Left | Key scan |
| `86` | Right | Key scan |
| `87` | Menu | Key scan |
| `88` | Power button, **or** auto-off expiry (3.4) | Key scan, clock |
| `89` | Sound | Key scan |
| `8A` | Pause | Key scan |
| `8B` | A | Key scan |
| `8C` | B | Key scan |
| `8D` | C | Key scan |
| `8E` | D | Key scan |
| `90`-`96` | Software timer 0-6 expired | System tick |
| `A0` | Sample finished | Sample player (`33`) |
| `A5` | UART (link port) | UART handler |
| `A8` | Auto-off warning | Clock |

Key and touch events have parameter 0. Codes above were confirmed by pressing each button and
touching three cells under the real BIOS (Power by the scan layout only).

### 4.3 How the key scan generates events

The scan runs only inside service `2F`, only when a scan is due (every 4 ticks, about every
19.7 ms), and not while the touch lock-out (`00BD` bit 6) runs. It reads the touch grid (unless
`00BD` bit 0) and the buttons (unless `00BD` bit 1) and takes the **first** pressed position in
this order: touch columns 0-12 (each from row 0), then Up, Down, Left, Right, Menu, Pause,
Sound, A, B, C, then Power, D. A position counts only if at least two of three quick reads of
it agree. A scan that falls due with the same tick as a timer event does not always come
before that event: a tick taken between `2F`'s "scan due" test and its queue read returns the
event at once and leaves the scan for the next `2F` call (`2F` entry, "A tick between the
test and the read"). Then:

- **Nothing pressed**: forget the last key (`00B7 = 0`). No release events exist.
- **Same position as the last scan**: no event, unless auto-repeat is on (`00BD` bit 4) and the
  hold-off (bit 5) is not running; then every 10th scan of the same held position (about every
  197 ms) posts the code again and marks it as a repeat (`00BD` bit 7).
- **New position**: remember it, and post its code. For a **touch** code that is not a repeat,
  start the touch lock-out: no scans for 16 scan periods (about 315 ms), then 40 periods
  (about 787 ms) in which held touches do not repeat. Starting the lock-out sets bit 6 and
  `017F = 10` but does **not** clear bit 5: a new touch cell scanned while the hold-off of an
  earlier touch still runs leaves both bits set, so both countdowns of 3.1 take `017F` down
  each period. From 16 the lock-out then ends after **8** scan periods (about 157 ms), not 16;
  bit 5 is never cleared on the way (the hold-off step never sees `017F = 1`), and at the end
  bit 6 clears and the hold-off restarts with `017F = 28` as usual. A button (code `83` and
  above) or a repeat never starts the lock-out and leaves bits 5, 6 and `017F` alone.
- Every posted key or touch event reloads the auto-off countdown (3.4).

With nothing pressed the scan posts nothing (no release, timeout or "stale touch" event; in
the Wheel of Fortune run below, the queue was not written between the launch tap's own event
and the cart leaving its title, other than by timer events). A "touch" code returned by `2F` with
nothing pressed and nothing posted to the queue is not from the scan: it is a `2F` call that
ran another service in its place because an interrupt handler's own service call landed in
the gate's dispatch window (1.1, "The gate is not re-entrant"); the cart then sees its own
`r0`, `r1` from before the call.

---

## 5. Service index

✓ = behaviour known (full entry in section 6, or the line here is enough to implement);
~ = partly known; ? = not known. "Carts" = number of the 22 carts that called it in the
coverage runs (a range is for the group); "-" = none called it (125 of the 133 numbers do
appear in some cart's stubs; only `39-3B` and `60-64` appear in none).

### Graphics: screen, pages, blits

| # | Name | Behaviour | In / out | Carts |
|---|---|---|---|---|
| `00` | Graphics init | ✓ Full entry, section 6 | pattern A | 22 |
| `01`, `02` | Put character | ✓ Text entry, section 6: character `r10` at the text cursor, then advance; `02` inverse | pattern A | 1 |
| `2B` | Skip cell | ✓ Text entry: advance the text cursor one cell without drawing | pattern A | - |
| `03`, `04` | Put character at cell | ✓ Text entry: character `r10` at screen cell (`r8`, `r9`), text cursor unchanged; `04` inverse | pattern A | 4 |
| `05`, `07` | Draw string | ✓ Text entry: zero-terminated string at `rr12`, at the text cursor; `07` inverse | pattern A | 2, 1 |
| `06`, `08` | Draw string n | ✓ Text entry: as `05`/`07`, at most `r14` characters | pattern A | 1, 0 |
| `09`-`0C` | Draw string at cell | ✓ Text entry: string at `rr12` from screen cell (`r8`, `r9`), text cursor unchanged; `0A`/`0C` with a length in `r14`; `0B`/`0C` inverse | pattern A | 4, 2, 0, 0 |
| `0D`, `0E` | Cursor on/off | ✓ Text entry ("Cursor") | pattern A | 1, 3 |
| `0F` | Cursor style | ✓ `r8 ≠ 0` sets `009D` bit 7 (underscore cursor), `r8 = 0` clears it (block cursor). Nothing else | in `r8` | - |
| `10` | Cursor position | ✓ `0080 = r8` (column), `0081 = r9` (row), in cells; clears `009D` bit 6. All registers preserved | in `r8,r9` | 5 |
| `11` | Text window | ✓ `0082-0085 = r8, r9, r10, r11` (pixels: x, y, width, height). The cursor is not moved | pattern A | 5 |
| `12` | Scroll window | ✓ Text entry | pattern A | - |
| `13`-`16` | Clear text areas | ✓ Text entry: `13` one text row, `14` to end of row, `15` whole window, `16` to end of window | pattern A | 0, 0, 1, 0 |
| `17` | Clear shown page | ✓ Fill the whole **shown** page (`0094`) with colour 0, as `28`/`29`. Arguments ignored, registers preserved | pattern A | 6 |
| `18` | Font mode | ✓ Text entry. `009E = r8`; modes 0-2 built in, 3-10 from the `1A` table | pattern A | 12 |
| `19` | Foreground colour | ✓ `009C` bits 6-7 = `r8` bits 0-1 (the colour of glyph pen 3) | pattern A | 9 |
| `1A` | Register font | ✓ Text entry: descriptor for font mode `r8` (3-10) at `rr10` | pattern A | 5 |
| `1B` | Fill screen | ✓ Fill a whole page (200 × 160) with solid colour `r8` bits 0-3 (0-3); `r8` bit 4 selects page 1. Waits for the DMA | pattern A | 6 |
| `1C` | Tile window | ✓ Graphics entry: tile an image (as `1D`, flags in `r8`) over the text window, clipped to it | pattern A | 2 |
| `26`, `27` | Fill rectangle | ✓ Graphics entry: solid colour `r11` at (`r8`, `r9`), page `r13`; `27` `r10` wide × `r12` high, `26` `r12` wide × `r10` high | pattern A | 5, 6 |
| `1D` | Draw image | ✓ Full entry, section 6 | pattern B | 22 |
| `1E`, `1F` | Timed wipe | ~ A fill, then a delay of about 5 timer counts (through `5E`) | | - |
| `20` | Copy within page | ✓ Graphics entry: VRAM-to-VRAM copy on the **shown** page: source column `r8`, row `r9`, width `r10`, height `r11`, destination column `r12`, row `r13`. Opaque, through `DMPL` | pattern A | 0 |
| `21`, `24`, `25` | Solid palette | ✓ Set `DMPL` so every pen draws colour `r3`: 0 → `00`, 1 → `55`, 2 → `AA`, other → `FF` | in `r3` | - |
| `22` | Invert rectangle | ✓ Graphics entry: rectangle `r8`, `r9`, `r10` × `r11` of the shown page shown in negative, via the hidden page | pattern A | 1 |
| `23` | Clear rectangle | ✓ If `r10` and `r11` are both non-zero, fill the rectangle at column `r8`, row `r9`, `r10` wide, `r11` high, on the **shown** page, with pen 0 | pattern A | 1-6 |
| `28` | Clear page 0 | ✓ Fill all of page 0 (200 × 160) with pen 0. Arguments ignored | pattern A | 7-8 |
| `29` | Clear page 1 | ✓ As `28` for page 1 | pattern A | 7-8 |
| `2A` | Draw character at pixel | ✓ Text entry: character `r10` at screen column `r8`, row `r9` (pixels) on the shown page | pattern A | 3 |
| `2C` | Transparency | ✓ `r8 = 0`: set `0093` bit 0; `r8 ≠ 0`: clear it. (Does not affect `1D`, which chooses per call) | in `r8` | 11 |
| `2D` | Background colour | ✓ `009C = (009C AND FC) OR r8`: `r8` is not masked, so it must be 0-3 (higher bits would land in `009C` bits 2-7). Sets the colour of glyph pen 0. Does not touch `009D`; registers preserved | in `r8` | 2 |
| `2E` | Fill rectangle | ✓ Fill the rectangle at column `r8`, row `r9`, `r10` wide, `r11` high with solid colour `r12` bits 0-3; `r12` bit 4 selects page 1 (else page 0) | pattern A | 1-6 |
| `53` | Reset palette | ✓ `DMPL = E4` | none | - |
| `54` | Show page 1 | ✓ `0094 = 1`, `LCDC = F0` | none | 3-5 |
| `55` | Show page 0 | ✓ `0094 = 0`, `LCDC = B0` | none | 3-5 |
| `56` | Draw compressed image | ✓ Graphics entry (with the data format): `r8` height, `r9` columns, `r10` flags, `r11` bank, `rr12` address, `r14`/`r15` destination column/row. Decodes through `FC00`. About 542,000 cycles for a full screen | pattern A registers | 6 |
| `57` | Flip page | ✓ Full entry, section 6 | pattern C | 18 |
| `58` | Copy between pages | ✓ Graphics entry: opaque VRAM copy, pages from `r15` bits 0-1, mirror/flip, optional palette rotation | pattern A | 7 |
| `59` | Cell to pixel | ✓ Converts the text cursor to pixels (8-bit arithmetic, wraps): `r1 = 0080 × 0087 + 0082` (column), `r0 = 0081 × 0088 + 0083` (row). Also changes `r6` (high byte of `0081 × 0088`) and `r7` (= the new `r0`); other registers and `009D` unchanged | out `r0,r1` | - |
| `5A` | Cursor blink | ✓ Text entry ("Cursor") | pattern A | - |
| `5B` | Page refresh | ✓ Graphics entry: clears the hidden page, copies a rectangle (`r0`-`r5` as `5C`) from the shown page into it, and shows it (`0206` not updated). Returns `r2`, `r3` decremented | in `r0`-`r5` | - |
| `5C` | Raw VRAM copy | ✓ Graphics entry: as `20` but with arguments in `r0`-`r5` (source column `r0`, row `r1`, width `r2`, height `r3`, destination column `r4`, row `r5`) and the pages taken from `DMVP` as the cart left it. Returns `r2`, `r3` decremented | in `r0`-`r5` | - |
| `5F` | Mode-2 code | ✓ If the font mode (`009E`) is 2, replaces `r2` (a character code) with its mode-2 glyph index (Text entry, "Font sheets"); otherwise `r2` unchanged. Only `r2` and flags change | in/out `r2` | - |
| `60`, `61` | Raw blit | ✓ Start a DMA from the current DMA registers (`61` first sets `DMVP` from the shown page) with interrupts other than DMA masked, and wait for it. Destination from `r0` (`DMX2`) and `r1` (`DMY2`); `DMBR` from `0089`, `DMC` from `0093`. Graphics entry | in `r0`, `r1` | - |
| `62`, `63` | Page 1 save / restore | ✓ Graphics entry: `63` saves most of page 1 as 8 × 8 tiles into extended RAM `E000-FBFF` (over the `80` big save slots), `62` restores it | none | - |
| `64` | Blit core | ✓ Graphics entry: as `1D` but arguments in `r0`-`r7` instead of `r8`-`r15`, without the register-bank switch | in `r0`-`r7` | - |
| `69`, `6A` | Clear to cursor | ✓ Graphics entry: clear (colour 0, shown page) the text rows above the cursor and the cursor's row up to the cursor (`69`), or only the latter (`6A`) | none | - |
| `65` | (unusable) | Calling it corrupts the stack (it is an internal epilogue) | | - |
| `66` | (helper) | ✓ Sets `009D` bit 6 only | | - |
| `67`, `68` | Cursor cell restore / save | ✓ Text entry ("Cursor"): `68` saves the cell under the text cursor (page 0) to page 1's save area; `67` copies it back | pattern A | - |
| `6B` | Cartridge-start screen | ✓ Clears the screen (as `00`), then plays the BIOS's cartridge-start animation and jingle, about 240 frames; the BIOS runs it before every start message. Not called by carts. Graphics entry (what a cart can observe) | | - |
| `6C`, `6D` | Page bookkeeping | ✓ `0206 = 0` / `1` | none | 4 |
| `70`, `71` | Other-slot images | ✓ `56` / `1D` with the image read from the **other** cartridge slot (switches slots around the blit). Full entry with `72`-`75`, section 6 (System) | as `56`/`1D` | - |
| `72` | Swap slot | ✓ If `P3` bit 6 is set: clear it and set bit 7 (slot 2); otherwise clear bit 7 and set bit 6 (slot 1). Cart code in banks `20` and up disappears with the slot | | - |
| `73` | Cross-slot mode | ✓ `0207 = 1`: the **next** `1D` or `56` call switches to the other slot for its blit, switches back and clears `0207` (one blit only) | | - |
| `74`, `75` | Slot in/out | ✓ If `0207 ≠ 0`: `74` swaps slots (as `72`); `75` clears `0207` and swaps back | | - |

### Input and events

| # | Name | Behaviour | In / out | Carts |
|---|---|---|---|---|
| `2F` | Get event | ✓ Full entry, section 6 | out `r0,r1` | 23 |
| `30` | Input mode | ✓ Sets `00BD` from `r0`: bit 0 → bit 2 (don't wait), bit 1 → bit 0 (no touch), bit 2 → bit 1 (no buttons), bit 3 → bit 4 (auto-repeat). Other `00BD` bits unchanged | in `r0` | 19 |
| `4F` | Sample done? | ✓ While a sample plays (`00A8` bit 0): carry clear. Otherwise: removes the oldest queued `A0` event, if any, and returns carry set. Full entry under "Sound and link", section 6 | out carry | 6 |
| `78` | System keys | ✓ Full entry, section 6 (System). Handles a system event in `r0`: `88` powers off, `89` Sound pop-up, `8A` Pause pop-up (if `82`), `A8` warning tone; others: nothing | in `r0` | 3 |
| `7A` | Select key lines | ✓ Full entry, section 6 (System). Drives the key-matrix select lines (`P1`, `P2`, `P3` bit 4) from `r1:r0`; reads nothing (use `7B` after it) | in `r0,r1` | 6 |
| `7B` | Raw port read | ✓ `r0 = NOT P0`, `r1 = NOT P1` (whatever the input mux currently selects) | out `r0,r1` | 6 |
| `22FA` | Post event | ✓ Section 1.3 | in `r0,r1`, out carry | direct |

### Timers, clock, power

| # | Name | Behaviour | In / out | Carts |
|---|---|---|---|---|
| `31` | Start timer | ✓ Allocates the first timer 0-6 whose state is free and whose old expiry event is not still queued; sets its count to `rr0` (in units of 10 ticks) and starts it; removes any queued event for it. Returns `r0` = timer number, or `r0 = FF` if none is free. Interrupts are disabled while it runs and restored. About 570 cycles | in `rr0`, out `r0` | 11 |
| `32` | Timer control | ✓ `r1` = timer (≥ 8: carry set, error). `r0 = 0`: read. `1`: pause (only if running). `2`: stop (only if running; removes its queued event). `3`: resume (only if paused). On success carry clear and `rr0` = remaining count; if the timer is not in the required state, carry set | in `r0,r1`, out `rr0`, carry | 5 |
| `50` | Timer expired? | ✓ `r1` = timer. If its state is not free: carry clear. If free: removes its queued `90+r1` event and returns carry set. About 250 cycles | in `r1`, out carry | 7 |
| `51` | Delay | ✓ Starts a timer with count `rr0` and polls `50` until it expires. Preserves `r0`-`r3`. Delay is `rr0` × 10 ticks (49.2 ms each) | in `rr0` | 16 |
| `35` | Get time | ✓ Full entry, section 6 (System). `r0` = hours, `r1` = minutes, `r2` = seconds | out | 2 |
| `36` | Get date | ✓ Full entry, section 6 (System). `r0` = year (since 1980), `r1` = month, `r2` = day | out | 2 |
| `37` | Set time | ✓ Full entry, section 6 (System). Stores `r0`-`r2` as hours, minutes, seconds, carry clear; carry set and nothing stored if a value is out of range (signed check: values `98`-`FF` / `BC`-`FF` pass) | in, carry | - |
| `38` | Set date | ✓ Full entry, section 6 (System). **Unusable: never returns** to the caller (it stores a valid date, then returns to an address made from the caller's `r4`/`r5`). Not called by carts | | - |
| `39`-`3B` | (none) | ✓ Return immediately | | - |
| `52` | Restart system timer | ✓ Restarts timer 7 at 10 counts and ends any `5E` wait. Does **not** reset the auto-off countdown | none | 20 |
| `5D` | Restart system timer | ✓ Restarts timer 7 at 10 counts | none | - |
| `5E` | System delay | ✓ Sets timer 7's count to `r1:r0` (r1 high), sets `0201`, and waits until timer 7 expires | in `r0,r1` | - |
| `7C` | Auto-off on | ✓ If auto-off was disabled: enable it and reload the countdown | none | 1-3 |
| `7D` | Auto-off off | ✓ Sets `00A8` bit 5 | none | 1-3 |
| `7F` | Auto-off reset | ✓ Reloads `012F` (90, or 150 with `00BC` bit 2) | none | 1-3 |
| `82`, `83` | Pause pop-up on / off | ✓ Full entry, section 6 (System). Set / clear `00A8` bit 3, which allows `78` to show the Pause pop-up for `8A` | none | 4-15 |
| `84` | Wave stream | ✓ A sound service: see the Sound group and its full entry in section 6. Not used inside `33` | in `rr2,r4,rr6` | - |

### Sound

| # | Name | Behaviour | In / out | Carts |
|---|---|---|---|---|
| `33` | Load sample | ✓ Full entry, section 6. Reads an ADPCM sample's header at 24-bit address `r1:rr2` and loads the player registers (bank `38`); does **not** start playback (`34` does). `r0` ignored | in `r1,rr2`, out `r4` | 19 |
| `34` | Sound control | ✓ Full entry, section 6. `r0` bits 0-1: 0 stop and restore the tick, 1 start/resume the BIOS player, 2 stop without restoring, 3 nothing; `r0` bit 2 → `00A8` bit 1 | in `r0`, out `r0` (`r0:r1` in modes 1, 2) | 7 |
| `48` | Set tone sequence | ✓ Full entry, section 6. Stops channel `r0`, sets its instrument (`r1`) and sequence address (`r4:rr2`); does not start it | in `r0,r1,r4,rr2` | 1 |
| `49` | Tone control | ✓ Full entry, section 6. `r1` = 0 stop channel `r0`, 1 play the entry at channel `r0`'s pointer, 3 mute, 4 unmute, others refresh `SGC` bit 7 | in `r0,r1` | 2 |
| `4A`, `4B` | Tone channel done? | ✓ Full entry, section 6 (channel 0 / 1; the same numbers as the "Query flags" row of the System group) | out carry | - |
| `4E` | Click | ✓ Full entry, section 6. Plays the click sample at kernel `03:FDC6` and waits until it ends | none | 5 |
| `4F` | Sample done? | ✓ Full entry, section 6 (listed under Input and events) | out carry | 6 |
| `84` | Wave stream | ✓ Full entry, section 6. Streams 34-byte frames into the tone generators' wave RAM from a Timer1 handler at about 232.5 Hz | in `rr2,r4,rr6` | - |

### Link port (UART)

| # | Name | Behaviour | In / out | Carts |
|---|---|---|---|---|
| `3C` | UART init | ✓ Full entry, section 6. Rate index `r0` bits 0-2 (Timer0), frame format `r0` bits 3-5 (`URTC`); leaves transmit and receive disabled | in `r0` | 6 |
| `3D` | Open | ✓ Full entry, section 6. Sets up the transmit/receive rings, enables transmit/receive and the UART interrupt, optionally installs a cart UART handler | in `r0,rr2,rr4,rr8,rr10` | 6 |
| `3E` | Reset rings | ✓ Full entry, section 6. Empties **both** rings | none | 6 |
| `3F` | Send byte | ✓ Full entry, section 6. Sends `r0` at once if the UART is idle, else queues it; carry set if the ring is full | in `r0`, out carry | 1 |
| `40` | Receive byte | ✓ Full entry, section 6. `r0` = oldest received byte, carry clear; carry set if none. Never waits | out `r0`, carry | 2 |
| `41` | Write control lines | ✓ `P3` bit 0 = `r0` bit 0 (DTR), `P3` bit 1 = `r0` bit 1 (RTS); other `P3` bits and all registers unchanged. See "The link lines" in section 6 | in `r0` | - |
| `42` | Read status lines | ✓ `r0` bit 0 = `P3` bit 2 (far end's DTR), `r0` bit 1 = `P3` bit 3 (far end's RTS); `r0` bits 2-7 keep their input value; other registers unchanged. With no cable both read 1 (section 6, "The link lines") | in/out `r0` | - |

### System, banks, storage

| # | Name | Behaviour | In / out | Carts |
|---|---|---|---|---|
| `43`, `46` | Far read | ✓ Full entry, section 6 (System). `r0` = byte at address `rr8` with bank `r10` mapped in the window that holds `rr8` | in `r10,rr8`, out `r0` | 1 |
| `47` | Far copy | ✓ Full entry, section 6 (System). Copies `r11` bytes (0 = 256) from bank `r10`, address `rr8` to `rr2`, moving to the next bank at the window's end | in `r10,rr8,r11,rr2` | - |
| `44` | Far call | ✓ Does nothing (returns with registers unchanged): its window test can never match | | - |
| `45` | Map bank | ✓ `r0 = 2`, `3` or `4`: `MMU2`, `MMU3` or `MMU4` = `r2`. Other `r0`: nothing. All registers preserved (section 6, System) | in `r0,r2` | 6 |
| `4A`, `4B` | Tone channel done? | ✓ The same services as in the Sound group: full entry under "Sound and link", section 6 | out carry | - |
| `4C` | Save record | ✓ Full entry, section 6 | in `rr0,r2`, out `rr0`, carry | 20 |
| `4D` | New record | ✓ Unusable: calling it corrupts the stack. Never called by carts | | - |
| `6E` | Power off | ✓ Full entry, section 6 (System). Message 2 to the cart, sound off, LCD off, CPU stopped until Power; then the BIOS restarts (init to the carts, intro, menu). Does not return | none | - |
| `6F` | Set vector | ✓ `r0 < 6`: word `0100 + 2×r0` = `rr2`. Bank byte not set. `r0 ≥ 6`: nothing. All registers preserved | in `r0,rr2` | - |
| `76` | Read VRAM byte | ✓ Full entry, section 6 (System). `r11` = the VRAM byte at `rr8`, copied by DMA through `FC00-FC01` | in `rr8`, out `r11` | - |
| `77` | Write VRAM byte | ✓ Full entry, section 6 (System). VRAM byte at `rr8` = `r10` (and `rr8 + 1` = the byte at `FC01`), by DMA through `FC00-FC01` | in `rr8,r10` | - |
| `79` | Exit dialog | ✓ Full entry, section 6 (System). Asks whether to exit, with a yes and a no choice; `r2` = 0 draw, 1 run, other: close. Returns the answer, or passes other events back | in `r2`, out `r0`, carry | 1 |
| `7E` | Call application | ✓ Full entry, section 6 (System). Calls the active BIOS application with message `r2`; under a cart that is the Cartridge application, which calls the cart. Not usable by carts | in `r2` | - |
| `80` | Big save slot | ✓ Full entry, section 6 (System). Finds or picks one of two 512-byte battery slots at `F800`/`FA00` by an id byte in `r0`; returns its data address in `rr0`, carry clear = found | in `r0`, out `rr0`, carry | 1 |
| `81` | Yes/no choice | ✓ Full entry, section 6 (System). The choices and confirm label of `79` without the box and question, two text rows lower; `r2` = 0 draw, 1 run, 2 close | in `r2`, out `r0`, carry | 1 |

---

## 6. Full entries

### `00` Graphics init

Resets the display and the BIOS drawing state. Called by every cart, once, in its init handler.

- **In**: nothing.
- **Out**: `r0`-`r7` preserved. `rr8 = 0000`, `rr10 = C8A0` (left from setting the text
  window); `r12`-`r15` preserved. Carry undefined.
- **Hardware registers**: `LCH = 07`, `LCV = 27`, `DMPL = E4`, `LCDC = B0` (LCD on, page 0
  shown). The DMA registers are left as the last fill set them.
- **VRAM**: both pages' screen areas (200 columns × 160 rows each: `A000-BF3F` and
  `C000-DF3F`) are filled with pen 0 (all bytes `00`). Bytes past the screen area in each
  8 KiB page are not touched.
- **RAM**: `0093 = 83`, `0094 = 00`, text window `0082-0085 = 00 00 C8 A0`, cursor
  `0080-0081 = 00 00`, font mode 0 (as service `18` with `r8 = 0`: `0087 = 08`, `0088 = 08`,
  `0089 = 06`, `008A = 00`, `009E = 00`), `009C = C0`, `009D = 00`, `0201`, `0202`, `0203`,
  `0206`, `0207` = 0. System timer 7 restarted (state 1, count 10).
- **Interrupts**: masked except DMA during each of the two fills (as for `1D`), restored.
  Interrupt enable restored.
- **Events**: none.
- **Timing**: 2,574 cycles (Lights Out at power-on), DMA instant. Two full-page fills are
  included; on hardware each adds its DMA time.
- **Errors**: none.

### `1D` Draw image

Copies a rectangle of 2-bit pixels from a 256 × 256 source sheet (a 16 KiB bank of cart or
kernel ROM) to VRAM by DMA, and waits for it to finish. The main blit of every cart.

- **In** (pattern B: register-file `08`-`0F`, i.e. `r8`-`r15` with `PS0 = 00`):

  | Register | Meaning | Hardware register it sets |
  |---|---|---|
  | `r8` | Destination screen column (x, 0-199) | `DMY2` |
  | `r9` | Destination screen row (y, 0-159) | `DMX2` |
  | `r10` | Source sheet line (the sheet axis that runs along screen columns) | `DMY1` |
  | `r11` | Source position along the line | `DMX1` |
  | `r12` | Width in screen columns (1-200) | `DMDY = r12 - 1` |
  | `r13` | Height in screen rows (1-160) | `DMDX = r13 - 1` |
  | `r14` | Source bank: 16 KiB unit, as `DMBR` | `DMBR` |
  | `r15` | Flags, below | |

  Flags in `r15`:

  | Bit | Meaning |
  |---|---|
  | 0 | Transparent: source pixels of value 0 are not drawn (otherwise opaque) |
  | 1 | Draw to page 1 (when bit 2 is clear); clear = page 0 |
  | 2 | Draw to the **shown** page (`0094`), ignoring bit 1 |
  | 3 | Silhouette: transparent, and every other pixel drawn as pen 0 (`DMPL = 00` for the blit) |
  | 4-5 | Palette rotation: the current `DMPL` shifted left by 2 bits this many times for this blit |
  | 6 | Mirror horizontally: the source is read from line `r10 + r12 - 1` backwards |
  | 7 | Flip vertically: the source is read from position `r11 + r13 - 1` backwards |

  The transparency set by `2C` does not apply; `1D` decides per call from bits 0 and 3. If
  cross-slot drawing is armed (`0207`, service `73`), the other slot is selected for the blit,
  the original slot reselected after, and `0207` cleared.
- **Out**: `r0`-`r7` preserved; `r8`, `r9`, `r12`, `r13`, `r14` preserved. `r15` = input
  `r15` AND `C0`. `r10` = `r10 + r12 - 1` if bit 6 was set, else unchanged; `r11` =
  `r11 + r13 - 1` if bit 7 was set, else unchanged. `PS0` restored. Carry undefined.
- **Hardware registers**: `DMC` started with `83` (opaque) or `82` (transparent), plus `10`
  for bit 6 and `08` for bit 7; `DMVP` = `00` (page 0) or `03` (page 1). `DMPL` is put back
  to its value before the call. Other DMA registers keep the values written.
- **RAM**: `0089`, `0093`, `0096` used during the call and restored (`0096` is left `01`);
  `009D` bit 6 set.
- **Interrupts**: while the DMA runs, every interrupt except DMA is masked (`IE0 = 80`,
  `IE1 = 00`) and the CPU halts until DMA completion; then `IE0`/`IE1` and the interrupt enable
  are restored and latched requests are taken. Ticks that fall due during a blit are delayed,
  not lost.
- **Events**: none.
- **Timing**: 769-808 cycles, median 789 (Lights Out, 1,036 calls), DMA instant. On hardware
  add the DMA transfer time, during which the tick is held off (`plan.md` phase 5).
- **Errors**: none detected; out-of-range rectangles are passed to the DMA as given.

### `2F` Get event

Runs the key scan if one is due, then returns the oldest queued event; if the queue is empty it
either waits for one or returns 0, depending on the input mode (`30`).

- **In**: nothing (mode from `00BD`, set by `30`).
- **Out**: `r0` = event code, `r1` = parameter (section 4). With no event in no-wait mode:
  `r0 = r1 = 0` (zero flag set, carry clear). Otherwise carry undefined. `r8`-`r15` always
  preserved. The other registers depend on whether a scan ran in this call and what it found:

  | Case | `r2`, `r3` | `r4`, `r5` | `r6`, `r7` |
  |---|---|---|---|
  | No scan ran (none due, or the touch lock-out running) | preserved | preserved | preserved |
  | An event is returned (whether the scan posted it or it was queued before), in either mode | **preserved** | as the scan left them (rows below) | as the scan left them |
  | No-wait, queue empty, scan found a position (held, no event: same position without a repeat due) | `r2:r3` = position index (below): `r2 = 00`, `r3` = index | the found position's line read (below) | `r6 = 00`, `r7` = row within its column (0-9) |
  | No-wait, queue empty, scan found nothing | `r2` preserved; `r3 = 0F` (buttons scanned) or `0D` (buttons not scanned, `00BD` bit 1) | `r4 = r5 = FF` (unchanged if neither touch nor buttons is scanned) | preserved |

  When the scan finds a position, `r4`-`r7` are left as in the "found a position" row even if
  an event is then returned; when it finds nothing they are as in the "found nothing" row
  (`r6`, `r7` preserved). In wait mode `2F` returns only with an event, so `r2`, `r3` are
  always preserved there.

  *Position index*: the scan reads 15 columns of up to 10 lines each, in the order of 4.3:
  touch columns 0-12 (lines = rows 0-9), then column 13 = Up, Down, Left, Right, Menu, Pause,
  Sound, A, B, C (lines 0-9), then column 14 = Power, D (lines 0, 1). The index is
  `10 * column + line` (touch cell (*c*, *r*) = `10c + r`; Up = `82`, A = `89`, Power = `8C`).

  *Line read*: lines 0-7 of the found column are one byte and lines 8-9 a second byte (bits
  0-1, bits 2-7 read as 1); a pressed line reads 0. If the position is on lines 0-7, `r4` is the
  first byte rotated right by (line + 1) and `r5` is the second byte; if it is on line 8 or 9,
  `r4 = FF` and `r5` is the second byte rotated right by (line - 7). With only that one
  position pressed in its column, the byte holding it ends as `7F` and the other as `FF`
  (conform: Up held and A pressed both give `r4 = 7F`, `r5 = FF`). If the three reads of the
  column did not agree two ways, the column counts as `FF FF` (nothing pressed).
- **Behaviour**:
  1. If a scan is due (`00BD` bit 3) and the touch lock-out is not running, clear bit 3 and
     scan (4.3), possibly posting one event.
  2. If the queue is not empty, remove the oldest entry and return it.
  3. If it is empty and `00BD` bit 2 is set (no-wait), return `r0 = r1 = 0`, leaving `r2`,
     `r3` as the scan of step 1 left them (table above).
  4. Otherwise wait: while a sample plays (`00A8` bit 0), loop back to step 1 without halting;
     else halt with only Timer1 and the clock timer enabled (`IE0 = 00`, `IE1 = 50`), restore
     `IE0`, `IR0`, `IE1`, `IR1` to their values before the halt, and loop back to step 1. So in
     wait mode a key can arrive no sooner than the next due scan.
- **Interrupts**: `2F` never masks interrupts. They stay as the caller had them (enabled, for
  carts) across the "scan due" test of step 1, the queue read of step 2 and everything
  between; only the halt of step 4 changes `IE0`/`IE1`. A tick can therefore be taken between
  the test and the read, and nothing re-checks "scan due" before the read.
- **A tick between the test and the read** (spec room, 2026-12-16). The system tick can, in
  one interrupt, set "scan due" (every 4th tick) and post an event (a software timer's `90`-`96`,
  3.1). What the cart gets depends only on where in the call that tick's interrupt is taken.
  Positions are cycles from the gate's entry (1.1: the first cycle after the stub's jump lands
  on `20F1`), interrupt handlers excluded; the `conform` probes' `cycles` count 45 more (a plain
  no-wait call with nothing due is 241 here, 286 there). Interrupts are taken between
  instructions; the instruction edges inside the window are at 149 and 159.
  - **No-wait mode**, nothing queued before:
    - taken at or before 143 (the start of the test; a request pending by then): the scan runs
      first, then the event is returned. `00BD` bit 3 clear on return.
    - **taken at 149 or 159** (a request becoming pending after 143 and by 159, a 16-cycle
      window): the event is **returned at once, without the scan**; `00BD` bit 3 is still set
      on return (and `r2`-`r7` are as in the "no scan ran" row), so the scan runs at the start
      of the next `2F` call.
    - taken at 168 or at any later edge before the call returns (it returns at 241): the call
      returns `r0 = r1 = 0` (the queue had already been seen empty), bit 3 set and the event
      left queued; the next call scans, then returns it.
    - after the call: the next call scans, then returns it.
  - **Wait mode while a sample plays** (no halt): the first pass has the same positions as
    no-wait mode up to the read. A pass that finds the queue empty goes on to the mode and
    sample tests and starts the next pass with the same test; passes repeat every **61 cycles**
    (pass *k* = 0, 1, 2, ... has its test starting at 143 + 61*k*). In every pass the window is
    the same: an interrupt taken at 149 + 61*k* or 159 + 61*k* returns the event at once
    without the scan (bit 3 still set on return); one taken anywhere else in the pass is
    followed by the next pass's test, so the scan runs first, then the event is returned.
    Because the tick comes with one of the sample player's interrupts (3.1, about every 230
    cycles), where it falls in the pass is set by that rhythm against the pass rather than by
    when the call started: probe `2f-race` (one sample, 50 starts 8 cycles apart) never hit
    the window, while Williams Arcade Classics under the console's BIOS (launch tap
    `1200:30:40:60`, frames 1700-2088) got 2 of its 10 timer `90` events at once, the scan
    still due (frames about 1832 and 1951), and the other 8 after the scan, about 20,000
    cycles later.
  - **Wait mode, no sample playing**: the first pass, before any halt, has the same window
    (149, 159: event at once, scan still due). A tick taken after the read (168) and before
    the halt (about 250) does not stop the halt: the call halts with the event queued and
    comes back only after the next Timer1 or clock-timer interrupt ends the halt (up to one
    tick, 27,180 cycles, later), and that pass scans first, then returns the event. A tick that
    ends a halt is taken before the next pass's test, so after a halt the scan always runs
    first.
  - A BIOS that re-checks "scan due" with interrupts masked before the read, or masks across
    the test and the read, never returns such an event at once and so differs from the
    console in the window.
  - Black-box agreement: probe `2f-race-nowait` (no-wait, starts 29 cycles apart) shows all four
    outcomes, in this order as the start moves later against the tick: `r0 = 0` with the event
    left (1,218 probe cycles, the 932-cycle tick handler included), the event at once (1,244),
    scan then event (9,476 with the handler, 8,544 when the tick came before the call), then a
    plain 286 when the tick lands after the call. The edges above fit all of its starts.
- **Hardware registers**: during a scan, the input mux (`P1`, `P2`, `P3` bit 4) is driven
  column by column and left at `P1 = P2 = FF`, `P3` bit 4 set. `IE0/IE1/IR0/IR1` as above.
- **RAM**: queue pointers, `00B6`, `00B7`, `00BD`, `017F`; `012F` on a posted key.
- **Events**: consumes one; the scan may post one key or touch event.
- **Hijacked calls**: like every service, a `2F` call can be replaced by the service an
  interrupt handler calls during the call's pass through the gate (1.1, "The gate is not
  re-entrant"); the cart then gets its own `r0`, `r1` back as the "event" when the substitute
  preserves them (Wheel of Fortune's phantom `01` on its title).
- **Timing** (no-wait mode, queue empty, Lights Out): 231-249 cycles when no scan is due;
  about 8,700-8,840 cycles when a scan runs and nothing is pressed (about 1.6 ms, once every
  4 ticks). Returning a queued event: about 270-290 cycles when no scan is due. A scan that
  stops at a held position reads fewer columns (conform, console BIOS: Up held, no event,
  7,989 cycles; A newly pressed, event posted and returned, 8,416 cycles).
  From the gate's entry, handlers excluded (spec room, 2026-12-16; add 45 for the probes'
  count): no-wait, nothing due, queue empty: **241**; a queued event returned with no scan
  (including one posted by a tick in the window above): **267**; a scan with nothing pressed
  (both scans on), then a queued event returned: **8,499** (probe 8,544). In wait mode, each
  pass that finds the queue empty before the returning one adds **61** cycles to these (plus
  any halt), handlers excluded.
  Handlers included, a call that a tick interrupts or that a tick ends is longer by that
  tick's own cost (3.1), which varies by tick; in particular a tick on which system timer 7
  expires is **385 cycles** longer than its neighbours (more if the cursor is on; 3.2,
  "Timer 7's expiry"). That expiry, not anything about the first tick of a run, is what makes
  a waiting `2F` that ends on the first count step of the probe runner's start state about
  384 cycles longer.
- **Errors**: none.

### `4C` Save record

Finds this game's save record in battery RAM, or creates one, and moves it to the front.

- **In**: `rr0` = game id (word, non-zero; each cart uses a fixed id, e.g. Lights Out `0917`),
  `r2` = a byte stored at `+2` of a **new** record only.
- **Out**: `rr0 = FC63` always (the data of the first record, which is now this game's).
  Carry **clear** = an existing record was found; carry **set** = a new record was created.
  `r2`-`r5` preserved; other registers preserved.
- **Behaviour**:
  - Search the ten records `FC60`, `FCA0`, ... `FEA0` for one whose first word equals `rr0`.
  - **Found**: if it is not already first, it becomes first and the records before it move
    down one place (order is most recently used first). Its contents, including byte `+2`, are
    unchanged.
  - **Not found**: use the first free record (word `0000`); if none is free, the last record
    (`FEA0`, the least recently used game) is replaced. That slot becomes first and the
    records before it move down. The new first record gets `+0-1 = rr0` and `+2 = r2`. Its
    other 61 bytes are **not cleared**: if the slot had to move to the front they hold the
    leftover contents of the scratch area `FC20-FC5F`; if it was already first they keep
    their old contents. Carts initialise the data themselves when carry is set.
- **RAM**: `FC20-FC5F` overwritten whenever records move; `FC60-FEDF` as above. No on-chip RAM
  beyond the stack and the gate scratch.
- **Interrupts**: not disabled; carts call it from main code.
- **Events**: none.
- **Timing**: 800 cycles for a new record in an empty store (Lights Out). Moving records costs
  more, in proportion to how far down the record was (up to 576 bytes moved).
- **Errors**: none reported. An id of `0000` matches a free slot and so "finds" a free record.
- **High scores**: these records are what the BIOS's High Score application lists. A record
  created with `r2 = 00` is listed, with its data read as name / `01` / score / `00`; any other
  `r2` makes a private save the list skips (1.7, High scores). 22 of the 24 cart dumps call
  `4C` by their title screen, nearly all with `r2 = 00`.

### `57` Flip page

Swaps which VRAM page the LCD shows, and reports the new state.

- **In**: nothing.
- **Out**: `r0` = page now **shown** (0 or 1). `r10` = `DMVP` value that draws to the page now
  **hidden**: `03` (page 1) when page 0 is shown, `00` (page 0) when page 1 is shown. All other
  registers preserved. Carry undefined.
- **Hardware registers**: `LCDC` bit 6 toggled (set = page 1 shown); other `LCDC` bits
  unchanged. It does not wait for the LCD's frame: the switch takes effect wherever the LCD is.
- **RAM**: `0094` and `0206` = the page now shown.
- **Interrupts**: unchanged.
- **Events**: none.
- **Timing**: 169-181 cycles (Lights Out).
- **Errors**: none.

### Graphics

Blits, copies, fills and the compressed-image decoder: `1C`, `20`, `22`, `26`, `27`, `56`,
`58`, `5B`, `5C`, `60`-`64`, `69`, `6A`, `6B` (`00`, `1D` and `57` above; the character
services `01`-`04`, `2B` are in "Text" below). The common rules come first.

Carts in the coverage runs (22 carts, launch and a few presses, 6000 frames): `58` 7 carts,
`56` 6 (Batman, the Internet cart, Indy 500, Lights Out, Quiz Wiz, Web Link), `27` 6, `26` 5,
`1C` 2 (Batman, Indy 500), `22` 1 (Quiz Wiz). Every `56` call seen passed a **cart** bank in
`r11` and `r14 = r15 = 0`.

#### Common facts

- **VRAM geometry.** The screen is 200 columns × 160 rows. A page stores the screen column by
  column: screen column *x* is VRAM line *x* (40 bytes at `A000 + 40x` for page 0,
  `C000 + 40x` for page 1), holding that column's 160 pixels, 4 per byte, the topmost pixel
  in bits 7-6. In the DMA registers the "line" axis (`DMY1`, `DMY2`, `DMDY`) runs along screen
  columns and the "position" axis (`DMX1`, `DMX2`, `DMDX`) along screen rows.
- **DMA registers as used below** (the console's blitter): `DMC` bit 7 starts the transfer
  (the hardware clears it when done); bit 0 = opaque (clear: source pixels of value 0 are not
  written); bits 1-2 = mode: `0` VRAM to VRAM, `2` ROM sheet (`DMBR`) to VRAM, `4` extended
  RAM to VRAM, `6` VRAM to extended RAM; bit 3 = read each source line backwards along the
  position axis (vertical flip on screen); bit 4 = step through the source lines backwards
  (horizontal mirror on screen). `DMVP` bit 0 = the VRAM **source** is page 1, bit 1 = the VRAM
  **destination** is page 1. Every pixel written goes through `DMPL` (pen *p* is written as
  colour `(DMPL >> 2p) & 3`), VRAM-to-VRAM copies included. As a DMA surface, extended RAM is
  64 bytes (256 pixels) per line with line 0 at `E000` (as the emulator models it; see
  Questions).
- **One DMA wait.** Every service here starts its DMAs the same way: save `PS1`, `IE0`, `IE1`;
  mask every interrupt except DMA (`IE0 = 80`, `IE1 = 00`); start; halt until DMA completion;
  clear the DMA request; restore `IE0`, `IE1`, `PS1`. Interrupts that fell due are taken after
  the restore (delayed, not lost). Services that run several DMAs restore between them, so
  interrupts (the tick, the clock) run between two tiles, columns or copies.
- **The blit core.** `64` is `1D`'s blit without the register-bank switch; `1C`, `26`, `27`
  and the fills `1B`, `23`, `28`, `29`, `2E` are built on it. All of them, `1D` included, leave
  `0091` = the value `0089` had and `0092` = the `DMPL` value the blit started from (after any
  change the calling service made), and `0096` (`1D`: `01`; the others `00`). One quirk: after
  the DMA, if cross-slot drawing is armed (`0207 ≠ 0`, service `73`), they clear `0207` and swap
  the selected slot (`P3` bits 6 and 7). Only `1D` and `56` also swap **before** their blit, so
  every other blit-core service called while `0207` is armed draws from the current slot and
  then **leaves the other slot selected**. A service that blits several times swaps once (the
  first blit clears `0207`).
- **Solid fills.** The fills (`1B`, `23`, `26`, `27`, `28`, `29`, `2E`, and `00`) are opaque ROM
  blits from kernel sheet `DMBR = 04` at the destination's own coordinates, with `DMPL` set so
  every pen gives the one colour; the sheet's content never shows. They leave `DMBR = 04`,
  which two carts reuse for their own fills (see "Other kernel images blitted by carts" in
  Text).
- **`009D` bit 6**: set by `1C`, `20`, `22`, `26`, `27`, `58`, `5B`, `69`, `6A` and left set;
  `56`, `5C`, `60`-`64` do not touch it.

#### `1C` Tile image over the text window

Fills the text window with copies of one image, left to right in bands from the top,
clipping the last tile of each band and the last band to the window.

- **In** (pattern A): `r8` = flags (as `1D`'s `r15`), `r10` = source line, `r11` = source
  position, `r12` = tile width, `r13` = tile height, `r14` = source bank (`DMBR`). `r9`, `r15`
  not used. The window `0082`-`0085` (x, y, width, height).
- **Behaviour**: the tile width is limited to the window width (`0084`) and the height to
  `0085`. Each tile is drawn as `1D` would with the same flags (transparency, page, silhouette,
  palette rotation). Tiles start at (`0082`, `0083`) and step right by the tile width; the last
  tile of a band is narrowed to end exactly at column `0082 + 0084`. Bands step down by the
  tile height; the last band is shortened to end at row `0083 + 0085`. Flag bits 6 and 7
  (mirror, flip) must not be used: their source adjustment accumulates from tile to tile.
- **Out**: every register preserved. Carry undefined.
- **Hardware registers**: as `1D`, per tile; `DMPL` restored.
- **RAM**: **`009A` = the (limited) tile width** (it is used as scratch). Scratch: `0095` =
  flags, `0097`-`0099` = window bounds; blit-core `0091`, `0092`, `0096 = 00`. Blit-core slot
  quirk.
- **Interrupts**: one DMA wait per tile.
- **Events**: none.
- **Timing**: about 5,500 cycles for 9 tiles of 80 × 66 (Indy 500), so about 600 per tile,
  DMA instant.
- **Errors**: a tile width or height of 0 never finishes (the console hangs).

#### `26`, `27` Fill rectangle with a colour

Carts draw boxes and lines with them: `27` with a height of 1-3 for horizontal lines, `26`
with a width of 1 for vertical ones (Batman, Duke Nukem 3D, Mortal Kombat, the Internet cart).

- **In** (pattern A): `r8` = column, `r9` = row, `r11` = colour (0 → `DMPL = 00`, 1 → `55`,
  2 → `AA`, any other → `FF`, as `21`), `r13` = page (0: page 0; non-zero: page 1, whatever is
  shown). Size: **`27`**: width `r10`, height `r12`. **`26`**: width `r12`, height `r10`.
- **Behaviour**: an opaque solid fill of the rectangle (see "Solid fills").
- **Out**: every register preserved. Carry undefined.
- **Hardware registers**: `DMPL` restored to its value before the call. Left: `DMBR = 04`,
  `DMVP` = `00` or `03`, `DMC = 83` (bit 7 cleared by the hardware).
- **RAM**: blit-core scratch (`0092` = the solid `DMPL`); `009D` bit 6 set; slot quirk.
- **Interrupts**: one DMA wait.
- **Events**: none.
- **Timing**: about 800 cycles for a 9 × 1 line (Duke Nukem 3D), DMA instant.
- **Errors**: a width or height of 0 is passed to the DMA as 256.

#### `20` Copy within the shown page, `5C` Raw VRAM copy

- **In**: `20` (pattern A): `r8` source column, `r9` source row, `r10` width, `r11` height,
  `r12` destination column, `r13` destination row. `5C`: the same in `r0`-`r5`.
- **Behaviour**: one opaque VRAM-to-VRAM DMA. `20` makes source and destination the shown page
  (`DMVP = 00` or `03` from `0094`, whatever the cart left in `DMVP`); `5C` uses `DMVP` as
  the cart left it and does not consult the shown page (`DMVP = 01` with page 1 shown copies
  page 1 to page 0; `02` copies page 0 to page 1). Pixels go through
  the current `DMPL` (with the default `E4` they are unchanged). Overlap is not handled as a
  move: the DMA copies source columns in order from the first, each top to bottom.
- **Out**: `20`: every register preserved. `5C`: **`r2` and `r3` come back decremented by
  one** (modulo 256: a width of 0 comes back `FF`); the rest preserved. Carry undefined
  (the probes returned it clear).
- **Hardware registers**: `DMC = 81` written (reads back `01` once the hardware has cleared
  bit 7), `DMX1` = source row, `DMY1` = source column, `DMDX` = height − 1, `DMDY` =
  width − 1, `DMX2`/`DMY2` = destination row/column; `20` also leaves `DMVP` = `00` or `03`.
- **RAM**: `20` sets `009D` bit 6; `5C` touches no RAM (`0091`-`0096` and `009D` unchanged).
- **Interrupts**: one DMA wait.
- **Events**: none.
- **Timing** (console, conform probes `20`, `5C`, DMA instant): `20` about 455 cycles, `5C`
  about 253, independent of the rectangle's size.
- **Errors**: none; a width or height of 0 copies 256.

#### `22` Invert rectangle

Shows a rectangle of the shown page in negative (Quiz Wiz highlights answers with it), using
the hidden page as the intermediate.

- **In** (pattern A): `r8` column, `r9` row, `r10` width, `r11` height.
- **Behaviour**: two opaque VRAM-to-VRAM copies at the same screen position:
  1. shown page → hidden page, `r10` × `r11`, with `DMPL` replaced for this copy by its
     pen-reversed form (pen *p* gets the colour that pen 3 − *p* had);
  2. hidden page → shown page with the original `DMPL`, of a rectangle **one column narrower
     and one row shorter** (`r10 − 1` × `r11 − 1`, same origin).
  With `DMPL = E4` each pixel *v* of the rectangle becomes 3 − *v* on the hidden page, and on
  the shown page except in the rectangle's last column and last row, which keep their pixels.
  A second identical call puts the shown page back (outside that edge).
- **Out**: every register preserved. Carry undefined.
- **Hardware registers**: `DMPL` restored. `DMC = 81`; `DMVP` left at the second copy's value
  (`01` when page 0 is shown, `02` when page 1 is shown).
- **RAM**: `0091` = `DMPL`; `009D` bit 6 set. The hidden page's rectangle is overwritten.
- **Interrupts**: two DMA waits.
- **Events**: none.
- **Timing**: about 580 cycles for 48 × 32 (Quiz Wiz), DMA instant.
- **Errors**: a width or height of 1 makes the second copy 256 wide or high; carts pass at
  least 2.

#### `56` Draw compressed image

Decodes a run-length-compressed image, one screen column at a time, into extended RAM and
copies each column to VRAM by DMA. Carts use it for full-screen pictures (`r8 = A0`,
`r9 = C8`).

- **In** (registers `r8`-`r15`, read in place):

  | Register | Meaning |
  |---|---|
  | `r8` | Height in rows (pixels per column), 1-160 |
  | `r9` | Width in columns (0 means 256) |
  | `r10` | Flags, below |
  | `r11` | Source bank: an 8 KiB bank number as written to `MMU3` (cart banks `20` and up; the BIOS's own pictures use kernel banks). Bank `r11` is mapped at `6000-7FFF` and bank `r11 + 1` at `8000-9FFF` for the call |
  | `rr12` | Source address in `6000-9FFF` |
  | `r14` | Destination column of the image's left edge |
  | `r15` | Destination row of the image's top edge |

  Flags in `r10`:

  | Bit | Meaning |
  |---|---|
  | 0 | Draw to page 1 (clear: page 0). The shown page is not consulted |
  | 1 | Transparent: decoded pixels of value 0 are not written |
  | 2 | Silhouette: transparent, and every other pixel drawn in colour 0 (`DMPL = 00` for the call). Bits 4-7 are then ignored |
  | 3 | Raw: the data is not compressed (every byte is image data) |
  | 4-7 | Palette shift *k*: `DMPL` is shifted left by 2*k* bits for the call, so pen *p* is drawn in the colour pen *p* − *k* had and pens below *k* in colour 0 (*k* ≥ 4: everything colour 0). Used to fade a picture in or out by drawing it repeatedly |

  Bits 4-7 were seen only as 0 in carts; raw mode (`08`, `09`) is used by Indy 500, Quiz Wiz
  and Web Link.
- **Data format.** No header and no terminator. The picture is `r9` columns, left column first;
  each column is `ceil(r8 / 4)` bytes, top to bottom, 4 pixels per byte with the top pixel in
  bits 7-6 (the packing of a VRAM line); pixels beyond `r8` in a column's last byte are
  ignored. In raw mode the data is exactly these `r9 × ceil(r8 / 4)` bytes. Otherwise the data
  is a stream of codes that produces those bytes:

  | Code | Meaning |
  |---|---|
  | `00`-`BF` | One byte: itself |
  | `C1`-`FF` *v* | Byte *v*, `(code & 3F)` times (1-63) |
  | `C0` *lo* *hi* *v* | Byte *v*, *hi*:*lo* times (16-bit count, low byte first; `0000` means 65536) |

  A byte of value `C0` or above must be coded as a run (`C1` *v*). Runs **continue across
  column boundaries**: the stream is one sequence of bytes cut into columns. The decoder stops
  when the last column is complete, abandoning any rest of a run. The stream is read by the
  CPU through `MMU3`/`MMU4`, so it must lie within `6000-9FFF` from `rr12` (at most 16 KiB
  less the start offset); it may cross from bank `r11` into `r11 + 1`.
- **Out**: `r0`-`r7` preserved. `r8`, `r9` and `r11` = `(r14 + r9)` mod 256 (the column after
  the image); `r12` = the input `r8`; `r10`, `r13`, `r14`, `r15` preserved. Carry undefined.
- **Hardware registers**: `MMU3`, `MMU4`, `DMPL` restored. Left from the last column: `DMC` =
  `85` (opaque) or `84` (transparent, bit 7 cleared by the hardware), `DMVP` = `00` or `03`,
  `DMX1 = 00`, `DMY1 = F0` (extended-RAM line 240, which with the 8 KiB wrap is `FC00`),
  `DMX2 = r15`, `DMY2` = the last column, `DMDX` = height − 1, `DMDY = 00`.
- **Extended RAM**: each column is decoded into `FC00` onward (`ceil(r8 / 4)` bytes: `FC00`-
  `FC27` for 160 rows) and copied from there. **The last column's bytes are left at `FC00`**;
  nothing else in extended RAM changes. This overwrites the start of the BIOS settings block
  (1.7) on every call; the save records from `FC60` are not reached by any height of 1-255.
- **RAM**: none (`009D` unchanged). Cross-slot drawing (`0207`, service `73`): if armed, the
  other slot is selected for the whole call (the CPU reads of the stream and the DMA) and
  reselected after, and `0207` is cleared.
- **Interrupts**: one DMA wait per column.
- **Events**: none.
- **Timing**: about 542,000 cycles (5.9 frames) for a compressed full screen (Lights Out),
  interrupts excluded, DMA instant: about 2,700 per column. Ticks run during the call.
- **Errors**: none detected. `r8 = 0` decodes 256 bytes per column into `FC00-FCFF` (over the
  first save records) and copies 256-pixel columns; carts never do it.

#### `58` Copy rectangle between pages

- **In** (pattern A): `r8` source column, `r9` source row, `r10` width, `r11` height, `r12`
  destination column, `r13` destination row, `r14` palette rotation (0: none; non-zero: `DMPL`
  shifted left 2 bits, once, for the copy), `r15` flags: bit 0 = source is page 1, bit 1 =
  destination is page 1, bit 2 = mirror horizontally (source columns read from
  `r8 + r10 − 1` backwards), bit 3 = flip vertically (source rows read from `r9 + r11 − 1`
  upwards). Carts mostly copy the full screen (`r8`-`r13` = `00 00 C8 A0 00 00`, `r15` = `01`
  page 1 → page 0, or `02`).
- **Behaviour**: one **opaque** VRAM-to-VRAM DMA (the transparency in `0093` is not used).
- **Out**: every register preserved. Carry undefined.
- **Hardware registers**: `DMVP = r15 & 3`; `DMC = 81` plus `10` (mirror) and `08` (flip);
  `DMPL` restored; other DMA registers as for `20`.
- **RAM**: `0093` used during the call and restored. `009D` bit 6 set.
- **Interrupts**: one DMA wait.
- **Events**: none.
- **Timing**: about 320 cycles (Duke Nukem 3D, full screen), DMA instant.
- **Errors**: none; a size of 0 copies 256.

#### `5B` Copy to the hidden page and show it

- **In** (registers as `5C`): `r0` source column, `r1` source row, `r2` width, `r3` height,
  `r4` destination column, `r5` destination row.
- **Behaviour**: clears the whole hidden page to colour 0 (as `28`/`29`), copies the rectangle
  opaquely from the shown page to the hidden page through the current `DMPL`, then shows the
  hidden page (`LCDC` bit 6 and `0094` toggled).
- **Out**: **`r2` and `r3` come back decremented by one**; the rest preserved (`r6`-`r15`
  included). Carry undefined (the probes returned it clear).
- **Hardware registers**: `LCDC` bit 6 toggled, without waiting for the LCD frame; `DMVP` =
  `01` (page 1 was shown) or `02`; `DMC = 81` (reads back `01`); `DMBR = 04` (from the
  clear); the other DMA registers as for `5C`.
- **RAM**: `0094` toggled; **`0206` is not updated** (unlike `57`). `009A` = `DMPL` and
  `009D` bit 6 set (from the clear); blit-core scratch and slot quirk (from the clear).
- **Interrupts**: two DMA waits.
- **Events**: none.
- **Timing**: about 1,100 cycles (console, conform probe `5B`: 1,093 with page 0 shown,
  1,103 with page 1 shown), DMA instant.
- **Errors**: none.

#### `60`, `61` Raw blit

Start a DMA with the DMA registers as the cart left them, and wait.

- **In**: `r0` → `DMX2` (destination row), `r1` → `DMY2` (destination column). `DMBR` ←
  `0089` and `DMC` ← `0093`; every other DMA register as the cart set it. `61` first sets
  `DMVP` = `00` or `03` from the shown page (`0094`), overriding what the cart left there;
  `60` keeps `DMVP` and does not consult the shown page.
- **Out**: every register preserved. Carry undefined (the probes returned it clear).
- **Hardware registers**: `DMC` reads back `0093` with bit 7 cleared; `DMBR` = `0089`;
  `DMX2`/`DMY2` = `r0`/`r1`; `61` also `DMVP`. The rest as the cart set them.
- **RAM**: none.
- **Interrupts**: one DMA wait.
- **Events**: none.
- **Timing** (console, conform probes `60`, `61`, DMA instant): `60` 235 cycles, `61` about
  255, independent of the transfer's size.
- **Errors**: `0093` bit 7 must be set (the default `83` is). If it is clear no transfer
  starts, and the CPU halts with only the DMA interrupt enabled: the console hangs.

#### `62` Restore page 1 from extended RAM, `63` Save page 1 to extended RAM

A pair that saves most of page 1 into extended RAM and puts it back. No cart calls them.

- **In**: nothing.
- **Behaviour**: page 1 is moved as **448** tiles of 8 × 8 pixels: all of screen columns
  0-175 (22 bands of 20 tiles, each band top to bottom) and the top 8 tiles (rows 0-63) of
  columns 176-183, in that order. In extended RAM (as a DMA surface, 64 bytes = 256 pixels per
  line, line 0 at `E000`, addresses wrapping at 8 KiB) the tiles are laid out in bands of 8
  lines, 32 tiles across: tile *t* of the sequence is at surface line `80` + 8 × (*t* div 32),
  position 8 × (*t* mod 32). With the wrap, line `80` is `E000`, so the 14 bands fill
  **`E000`-`FBFF`** completely (tile 0 at `E000`-`E001`, `E040`-`E041`, ...; the last band
  ends at `FBFF`). That **includes battery RAM `F800`-`FBFF`** (the `80` big save slots, 1.7);
  the scratch from `FC00` and the save records are not touched. `63` copies page 1 to extended
  RAM (opaque, through `DMPL`); `62` copies it back to page 1. `63` also sets `0203 = 0`.
- **Out**: every register preserved (`r0`-`r15`). Carry undefined (both probes returned it
  clear).
- **Hardware registers**: both leave `DMVP = 03` and the DMA registers as the last tile's
  transfer set them (for `63` the extended-RAM side is line `E8`, position `F8`; for `62` the
  page-1 side is column 176, row 56).
- **Interrupts**: 448 DMA waits.
- **Events**: none.
- **Timing**: about 81,900 cycles each (console, conform probes `62`/`63`: 81,909 and 81,856).
- **For the open BIOS**: the probes show the layout above, and the open BIOS follows it. No
  cart is known to read the save area.

#### `64` Blit core

`1D` without the register-bank switch: the same blit with the arguments in `r0`-`r7`.

- **In**: `r0` destination column, `r1` destination row, `r2` source line, `r3` source
  position, `r4` width, `r5` height, `r6` source bank (`DMBR`), `r7` flags (as `1D`'s `r15`).
- **Out**: `r7` = flags AND `C0`; `r2` = `r2 + r4 − 1` if flag bit 6 was set; `r3` =
  `r3 + r5 − 1` if bit 7 was set; other registers preserved. `PS0` not changed. Carry
  undefined (the probes returned it clear).
- **Hardware registers**: as `1D`.
- **RAM**: blit-core scratch (`0091` = `0089`'s value, `0092` = the starting `DMPL`,
  `0096 = 00`); `0089`, `0093` restored. `009D` not changed. Blit-core slot quirk (swap after
  the blit only).
- **Interrupts**: one DMA wait.
- **Events**: none.
- **Timing**: about 665-720 cycles (console, conform probe `64`, DMA instant), about 160
  less than `1D`; the flip, mirror and palette-rotation flags add a few dozen.
- **Errors**: none.

#### `69` Clear window to cursor, `6A` Clear line to cursor

Erase text already written, with colour 0 on the **shown** page, as `23` (and with its
"skip if the width or height is 0" rule). No cart calls them.

- **In**: nothing; they use the cursor `0080`/`0081`, the window `0082`-`0085` and the cell
  size `0087`/`0088`. Products are 8-bit (mod 256).
- **`6A`**: clears column `0082`, row `0081 × 0088`, width `(0080 + 1) × 0087`, height `0088`:
  the cursor's text row from the window's left edge up to and including the cursor's cell. The
  row does **not** add the window's `0083` (right only for a window at row 0).
- **`69`**: does `6A`; then, if `0088 ≠ 0`, clears column `0082`, row `0083`, width `0084`,
  height `0081 × 0088`: every text row above the cursor's.
- **Out**: `r8`-`r11` = the rectangle of the **last clear attempted** (column, row, width,
  height), even if its width or height is 0 and nothing was drawn: for `6A`, and for `69`
  when `0088 = 0`, the cursor-row rectangle; for `69` otherwise the rows-above rectangle (so
  with the cursor on row 0, `r11 = 0`). Every other register preserved. Carry undefined.
- **RAM**: `009D` bit 6 set; `009A` = `DMPL` (scratch of `23`), also when every clear is
  skipped; blit-core scratch and slot quirk.
- **Interrupts**: one or two DMA waits (none for a skipped clear).
- **Timing** (console, conform probes `69`/`6a`): `6A` about 1,225 cycles, about 650 when the
  clear is skipped; `69` about 2,320 with both clears drawn, about 1,750 when only the first
  is, about 890 when `0088 = 0`.

#### `6B` Cartridge-start screen

Not called by carts; the BIOS runs it once before each start message (2.4). What a cart can
observe of it:

- **Duration**: about 240 frames (Lights Out launch: frames 1265-1504).
- It starts with `00`, then draws with `56` and `1D`, shows pages with `54`/`55`, plays a
  two-part jingle with `33` and waits with `51`.
- **On return**: page 0 shown (`LCDC = B0`, `0094 = 00`), `DMPL = E4`, the last column of a
  full-screen picture in `FC00`-`FC27` (from `56`), a software timer used and freed. It ends by
  calling `2F` until the sample-finished event `A0` arrives, so **events queued before the
  jingle ends are consumed**; events posted after that remain for the cart (2.4).
- The open BIOS may show its own screen and sound, for any time, as long as the launch state of
  2.4 holds.

### Text

The character services draw glyphs from a **font sheet** with the DMA, one glyph per DMA, in
character **cells** of a **text window**. This group covers `01`-`18`, `1A`, `2A`, `2B`,
`2D`, `59`, `5A`, `5F`, `67`, `68` (`19` and `0F` are complete in section 5). The common
rules come first; each service then lists only what differs.

Carts in the coverage runs (22 carts, launch and a few presses, 6000 frames): `18` 12 carts,
`19` 9, `17` 6, `10`/`11` 5, `1A` 5, `03` 4, `09` 4, `2A` 3, `0E` 3, `05`/`0A`/`2D` 2, `01`,
`06`, `07`, `0D`, `15` 1 each. Heaviest users: Lost World (`03`, about 13,000 calls), Indy 500
(`01`, `03`, `09` with its own fonts), Duke Nukem 3D (`2A`, `0A`, `0E`, `11`), Sonic Jam
(`03`), Quiz Wiz, Williams Arcade Classics (`07`, `0E`, `10`, `11`), the Internet cart (`09`,
`0D`, `0E`, `15`).

#### Font sheets

A font sheet is a 16 KiB source sheet, exactly as `1D` uses one: 256 **lines** × 256
**positions**, 2 bits per pixel. Line *L* is the 64 bytes at offset `L × 64` of the 16 KiB unit
named by its `DMBR` value; position *P* is in byte `P / 4` of the line, most significant pixel
first (*P* mod 4 = 0 in bits 7-6). As in `1D`, a sheet **line** becomes a **screen column** and
a **position** a **screen row**. A glyph of cell width *w* and height *h* occupies lines
`L0 .. L0+w-1` (its columns, left to right) and positions `P0 .. P0+h-1` (its rows, top to
bottom). All arithmetic below is 8-bit (mod 256).

**Built-in fonts (modes 0, 1, 2)**: one sheet, `DMBR = 06` (kernel image bytes
`18000-1BFFF`, that is 8 KiB kernel banks `0C` and `0D`). `0089 = 06`.

| Mode | Cell *w* × *h* | `008A` (base line) | Glyph of code *c* | Sheet lines used |
|---|---|---|---|---|
| 0 | 8 × 8 | `00` | `L0 = 8 × (c div 32)`, `P0 = 8 × (c mod 32)` | `00-3F` |
| 1 | 8 × 16 | `40` | `L0 = 40 + 8 × (c div 16)`, `P0 = 16 × (c mod 16)` | `40-BF` |
| 2 | 16 × 16 | `C0` | `L0 = C0 + 16 × (i div 16)`, `P0 = 16 × (i mod 16)`, *i* = mode-2 index of *c* (below) | `C0-FF` |

The general rule for modes 0-2 (what a cart observes if it changes `0087-008A` itself): with
*N* = 32 and step 8 if the cell height is 8 or less, else *N* = 16 and step 16,
`L0 = 008A + w × (c div N)`, `P0 = step × (c mod N)`. The three fonts fill the sheet with no
gaps; nothing else is on it.

**Pens**: the built-in glyphs use only **pen 0** (background) and **pen 3** (ink). Pens 1 and 2
do not occur on the sheet.

**Character set, modes 0 and 1.** All 256 codes have a cell. Both follow the IBM PC character
set (code page 437) layout:

| Codes | Mode 0 (8 × 8) | Mode 1 (8 × 16) |
|---|---|---|
| `00` | blank | blank |
| `01`-`1F` | CP437 symbols in CP437 order: smiling face, inverse smiling face, heart, diamond, club, spade, bullet, inverse bullet, ring, inverse ring, male sign, female sign, note, double note, sun, right triangle, left triangle, up-down arrow, double exclamation, pilcrow, section sign, thick bar, up-down arrow with base, up, down, right, left arrows, right angle, left-right arrow, up triangle, down triangle | Differs from mode 0: `01` right-pointing triangle, `02` left-pointing triangle, `03` down-pointing triangle, `04`-`08` as mode 0 (diamond, club, spade, bullet, inverse bullet), `09` double vertical bar (pause), `0A` return arrow, `0B` hourglass, `0C` female sign, `0D` note, `0E` small low "a", `0F` small low "e", `10`-`1A` as mode 0, `1B` not-equal sign, `1C`-`1F` superscript 1, 3, 4, 5 |
| `20`-`7E` | ASCII | ASCII |
| `7F` | house (CP437) | house |
| `80`-`AF` | CP437 accented letters and symbols (`80` C-cedilla ... `9B` cent, `9C` pound, `9D` yen, `9E` peseta, `9F` florin, `A0`-`A5` á í ó ú ñ Ñ, `A6`/`A7` ordinals, `A8` inverted question mark, `A9`/`AA` not signs, `AB` ½, `AC` ¼, `AD` inverted exclamation, `AE`/`AF` guillemets) | As mode 0, except `A9` a small "AM" sign and `AA` a small "PM" sign |
| `B0`-`DF` | CP437: `B0`-`B2` shades, `B3`-`DA` box drawing, `DB`-`DF` block elements | `B0`-`BD`: Â Ê Ô À È Ò Á Í Ú Ó ã Ã õ Õ; `BE` superscript minus, `BF` superscript plus; `C0`-`DA` CP437 box drawing; `DB`-`DE` single-line pieces (corner, corner, vertical, horizontal); `DF` small raised multiplication sign |
| `E0`-`FE` | CP437 Greek letters and maths signs, `FE` small square | As mode 0 (`FE` a tall block) |
| `FF` | blank | blank |

There are **no control codes**: every code from `01` to `FF` draws its cell (a string's `0A`
draws a glyph; it does not start a new line). `00` ends a string; `01`-`04` and `2A` draw code
`00` as a blank cell.

**Character set, mode 2** (16 × 16, 62 glyphs). The code is first turned into an index *i*
(service `5F` returns the same index):

| Code *c* | Index *i* | Glyph |
|---|---|---|
| `20` (space) | `3E` | blank |
| `30`-`39` | `c - 30` (`00`-`09`) | digits 0-9 |
| `41`-`5A` | `c - 37` (`0A`-`23`) | capitals A-Z |
| `61`-`7A` | `c - 3D` (`24`-`3D`) | small letters a-z |
| other codes below `30` | `c - 30` (mod 256) | lands outside the mode-2 area (another font's cell) |
| `3A`-`40` | `c - 37` (`03`-`09`) | the glyphs of digits 3-9 |
| `5B`-`60` | `c - 3D` (`1E`-`23`) | the glyphs of U-Z |
| `7B`-`FF` | `c - 3D` | index `3E` and up: blank (`3E`, `3F`) or outside the mode-2 area |

Index `3F` is blank. Indexes `40` and up wrap round into lines `00-BF` (mode 0/1 cells).

**Cart fonts (modes 3-10)**: a cart registers a 5-byte **descriptor** with `1A` and selects it
with `18`. Descriptor bytes: `+0` cell width *w*, `+1` cell height *h*, `+2` sheet bank (a
`DMBR` value; usually a cart bank), `+3` base **position** (goes to `008A`), `+4` first code
*f* (goes to `0200`). The glyph of code *c*: index `i = c - f` (mod 256); with *N* = 32 and
step 8 if *w* is 8 or less, else *N* = 16 and step 16, `L0 = step × (i mod N)`,
`P0 = base + h × (i div N)`. (Note the axes are swapped against modes 0-2: here consecutive
codes go along lines, and the base is a position.) Codes below *f* wrap to large indexes.

Descriptors seen in carts (cart data, useful as test vectors): every one has *w* = 8 and
*h* = 16 or 12 (Indy 500 has both); first code `30` (Batman, Indy 500, Lost World, Sonic Jam)
or `20` (Quiz Wiz); modes registered: 3, 4, 7, 8 (Batman, Lost World, Sonic Jam), 3-10
(Indy 500), 3 (Quiz Wiz).

**Who reads the font sheet.** In the coverage runs of all 22 carts, kernel bank `06` was read
only by the text services (`01`, `03`, `05`, `06`, `07`, `09`, `0A`, `2A`) and the BIOS's own
screens: no cart blits from it with `1D` or its own DMA, and no cart reads kernel ROM bytes
with the CPU. So carts depend on the font **layout** only through the text services and the
values in `0087-008A`. Keeping the built-in sheet at `DMBR = 06` with this layout is still the
safe choice, because `0089` is visible to carts and `60`/`61` blit from the bank in `0089`.

**Other kernel images blitted by carts.**

- **Lights Out blits its own screen art from kernel sheet `DMBR = 05`** (kernel image bytes
  `14000-17FFF`, 8 KiB banks `0A`-`0B`) with `1D`, `r14 = 05`, normal palette (`DMPL = E4`),
  opaque, page 0. Seen in a 12,000-frame run:

  | Sheet lines (`r10`) | Sheet positions (`r11`) | Size on screen (`r12` × `r13`) | Drawn to | What a player sees there (meaning only) |
  |---|---|---|---|---|
  | `00`-`C7` | `44`-`E3` | 200 × 160 (full screen) | column 0, row 0 | the background of the setup/play screen; only a frame round the game board stays visible (below) |
  | `04`-`5C` | `49`-`9D` | 89 × 85 | column 61, row 16 | the "enter puzzle number" pop-up: title strip, close box, number display, ten digit keys |

  Both calls use `r15 = 00`. So a replacement BIOS must have, at those positions of its sheet
  `05`, art drawn from scratch that works as described below. On screen, a sheet pixel at line
  *L*, position *P* lands at column *L*, row *P* − `44` for the full-screen call, and at column
  *L* + 57, row *P* − 57 (decimal) for the pop-up. (The pop-up's rectangle is the part of the
  full-screen rectangle at its column 4, row 5; on the setup screen that part is always covered,
  so the two calls do not constrain each other.) Colours below are `DMPL` colours with the
  normal palette (colour 0 = the colour the screen clears to). All coordinates are decimal
  screen pixels unless written as hex sheet lines/positions; touch cells (*c*, *r*) are as in
  4.2 (cell column *c* spans x 15.4*c* to 15.4(*c* + 1), cell row *r* spans y 16*r* to
  16*r* + 15).

  **Full-screen rectangle.** Blitted once, when the cart enters its setup screen from its title
  screen (the title's START); not seen again in play, after the pop-up, after a solved puzzle,
  or after the Exit, Pause or Sound pop-ups (the BIOS restores those). In the same frame the
  cart covers most of it: its own control panel (EXIT, SELECT, the puzzle number, the variant
  options REGULAR / LIT ONLY / TOGGLE / PRECOMP / RANDOM, the +/× option, START, and in play
  HELP) over columns 157-199, all rows, from cart ROM; a solid fill over columns 4-154, rows
  5-155 (the board area); and its 36 board lights (23 × 23 each, at columns 6 + 25*i*, rows
  7 + 25*j*) on that fill. Every later board redraw repeats the fill and lights, never the
  sheet. So the cart's buttons, panel labels and board are **not** sheet-`05` art, and the
  only sheet pixels that stay on screen for the rest of the session are a frame round the
  board:

  | Screen area | Sheet lines × positions | Meaning |
  |---|---|---|
  | rows 0-4, columns 0-156 | `00`-`9C` × `44`-`48` | frame above the board |
  | rows 156-159, columns 0-156 | `00`-`9C` × `E0`-`E3` | frame below the board |
  | columns 0-3, rows 5-155 | `00`-`03` × `49`-`DF` | frame left of the board |
  | columns 155-156, rows 5-155 | `9B`-`9C` × `49`-`DF` | strip between the board and the cart's panel |

  The cart reads no touch input from these strips for this art (the board's touch cells are its
  own), and draws nothing over them. The rest of the rectangle (lines `04`-`9A` × positions
  `49`-`DF`, and lines `9D`-`C7` × all positions) is always overdrawn in the same frame, so its
  content does not matter to Lights Out; the BIOS may use those sheet areas for its own art as
  long as the pop-up rectangle below is kept.

  **Pop-up rectangle** (89 wide × 85 high, opaque: everything under it is replaced). The cart
  blits it when the player touches SELECT (cells (10-12, 1)) on the setup or play screen, and
  blits it again, whole, before every change of the number display (each digit key, and when
  the cart resets the entry). While it is shown the board's touch cells are ignored. Elements:

  | Element (meaning) | Screen box (x, y, w × h) | Sheet lines × positions | Touch cells the cart reads |
  |---|---|---|---|
  | whole pop-up panel | 61, 16, 89 × 85 | `04`-`5C` × `49`-`9D` | - |
  | title strip, label meaning "enter puzzle number" | 73, 17, 73 × 13 | `10`-`58` × `4A`-`56` | none (cells (5-9, 1) do nothing) |
  | close box (dismisses the pop-up; touching SELECT again does the same when no number has been entered, and otherwise makes the cart check the number) | 62, 18, 11 × 11 | `05`-`0F` × `4B`-`55` | (4, 1) |
  | number display box (frame) | 75, 33, 56 × 29 | `12`-`49` × `5A`-`76` | none (cells (4-9, 2-3) do nothing) |
  | display interior that the cart writes into | 80, 41, 48 × 16 (at least; plain inside 78-127 × 35-58) | `17`-`46` × `62`-`71` | - |
  | digit keys "1", "2", "3", "4", "5" (top row) | x = 62 + 16*k* (*k* = 0-4), y = 64, each 16 × 16 | lines `05`+16*k* to `14`+16*k*, positions `79`-`88` | (4, 4), (5, 4), (6, 4), (7, 4), (8, 4) |
  | digit keys "6", "7", "8", "9", "0" (bottom row) | x = 62 + 16*k*, y = 80, each 16 × 16 | lines as the top row, positions `89`-`98` | (4, 5), (5, 5), (6, 5), (7, 5), (8, 5) |

  The keys are hit by touch cell, not by the art: cell columns 4-8 span x 61.5-138.5, so the
  right-hand keys' art sits up to 3 pixels to the right of their cells. New art should keep
  each key inside (or centred on) its cell. Cells (9, 1-5) and row 6 under the panel do
  nothing. Outside the pop-up, while it is shown, EXIT (cells (10-12, 0)) opens the BIOS Exit
  dialog, START (cells (10-12, 9)) starts play and removes it, and the variant buttons on the
  cart's panel still work.

  **What the cart draws over the pop-up**: after each blit, the entered number (up to three
  digits, right-aligned, leading places blank) as three **mode-2** characters (16 × 16, service
  `2A`, font mode 2 set with `18`), at (80, 41), (96, 41) and (112, 41), with the glyph
  background transparent (services `2C`, `2D` with background colour 0), so only their ink
  lands. The display interior under them must therefore be plain colour 0 (no art, nothing a
  digit could be confused with), because the re-blit of the pop-up is what erases the previous
  digits. Nothing else is drawn on the pop-up. When it is closed (close box, SELECT, or START)
  the cart redraws the board fill and lights over the whole board area, which removes it.

  **Deeper play**: in runs covering the title, setup, the pop-up (entries, rejected entries,
  close), every variant option and +/×, START, a solved puzzle and the move to the next, HELP,
  the Exit dialog (NO), Pause and Sound, Lights Out blitted no sheet-`05` rectangle other than
  these two. Sheet `05` also holds BIOS art used by the BIOS's own Solitaire, which is not
  Lights Out's concern.
- Two carts start their own DMA with whatever `DMBR` the BIOS left behind (after `00` it names
  a kernel sheet), from line 0, position 0, 201 × 161, with `DMPL = 00`, as a screen clear:
  Lost World (31 times in the run), Sonic Jam (once, the frame after `00`). The sheet's content
  does not matter (every pen maps to colour 0), but `DMBR` must name a bank the DMA can read.
  The BIOS's own fills (`17`, `13`-`16`, `23`, `28`, `29`) work the same way and need no
  particular image either.
- No other cart blitted a kernel sheet by content in the coverage runs (22 carts, 6000 frames;
  deeper play could find more).

#### The text window and cursor

- The window is `0082-0085`: origin column *X*, origin row *Y*, width *W*, height *H*, in
  pixels (service `11`; `00` sets the full screen 0, 0, 200, 160). The cursor `0080-0081` is a
  cell column *col* and row *row* inside it (service `10`).
- A character at cell (*col*, *row*) is drawn with its top-left pixel at screen column
  `X + col × w`, row `Y + row × h` (8-bit arithmetic, `w` = `0087`, `h` = `0088`). Nothing is
  clipped to the window.
- **Advance** (after each character of `01`, `02`, `05`-`08`, and by `2B`): *col* + 1; if *col*
  is now exactly `W div w`, *col* = 0 and *row* + 1; if *row* is now exactly `H div h`, *row*
  goes back to `(H div h) - 1`. So text wraps at the right edge and, at the bottom, keeps
  overwriting the **last row** from its first column: there is **no automatic scrolling** (the
  cart calls `12`). Only exact equality wraps: a cursor placed beyond the window keeps counting
  (mod 256) without wrapping.

#### Colours and transparency

Let *F* = `009C` bits 6-7 (foreground, service `19`) and *B* = `009C` bits 0-1 (background,
service `2D`). For each glyph the BIOS draws with `DMPL` changed for that one DMA and then put
back:

| Style | Pen 0 drawn as | Pen 3 drawn as | Pens 1, 2 | Transparent pen 0? |
|---|---|---|---|---|
| Normal (`01`, `03`, `05`, `06`, `09`, `0A`, `2A`) | *B* | *F* | as the current `DMPL` | only if `0093` bit 0 is clear (service `2C` with `r8 ≠ 0`) **and** *B* = 0; otherwise opaque |
| Inverse (`02`, `04`, `07`, `08`, `0B`, `0C`) | *F* | *B* | as the current `DMPL` | never (always opaque) |

The defaults after `00` are *F* = 3, *B* = 0, opaque. Colour values are `DMPL` colours: 0 is
the colour `00` clears the screen to.

#### Which page

- The character services `01`-`0C` and the cursor glyph (`5A`) draw on the page in **`0206`**
  (0 = page 0, otherwise page 1), not on the shown page `0094`. `00` sets `0206 = 0`; `57`
  sets it to the page it shows; `6C`/`6D` set it to 0/1.
- `2A`, `13`-`17` and the cleared row of `12` use the **shown** page (`0094`).
- The `12` scroll copy, the cursor save area (`0D`, `5A`, `67`, `68`) and `0E` always use page
  0 for the text and page 1 for the save area.

#### Common facts for `01`-`0C`, `2A`

- **Registers**: pattern A. `01`-`04` preserve every register. The **string services
  `05`-`0C` change `rr14`** (below) and preserve the rest. `2A` changes `r8` and `r9` and
  preserves the rest. Carry undefined.
- **Hardware registers**: the DMA registers are left as the last glyph's DMA set them (`DMBR` =
  the font bank, `DMVP` = `00` or `03`). `DMPL` restored.
- **Interrupts**: during each glyph's DMA all interrupts except DMA are masked and the CPU
  waits for the DMA, as in `1D`; `IE0`/`IE1` and the interrupt enable are then restored.
- **`009D`**: bit 6 is clear after any character has been drawn (set if a string was empty,
  and set after `2A`).
- **Events**: none.
- **Timing** (DMA instant, interrupts excluded): about **1,000 cycles per character** (Internet
  cart, `09`, 16 characters in 16,000 cycles; mode 1). `2A` about 1,050 (Lights Out, mode 0).
- **Errors**: none reported. Codes are not checked; an unregistered font mode draws from
  whatever the descriptor table points at.

#### `01`, `02` Put character

- **In**: `r10` = character code.
- **Behaviour**: draws it at the text cursor (normal for `01`, inverse for `02`) and advances
  the cursor.

#### `03`, `04` Put character at cell

- **In**: `r8` = cell column, `r9` = cell row, `r10` = character code.
- **Behaviour**: draws the character (normal for `03`, inverse for `04`) at cell (`r8`, `r9`)
  of the **whole screen** (as if the window were 0, 0, 200, 160), using the current font's cell
  size. The text window and the text cursor are unchanged afterwards.
- **RAM**: `009A-009B` = the cell after it (the advance rule applied to the full-screen
  window: wrapping at `200 div w` columns, staying on row `(160 div h) - 1`). `008B-0090`
  scratch.

#### `05`-`08` Draw string at the cursor

- **In**: `rr12` = address of the string (read through the current memory map); `06` and `08`
  also `r14` = maximum number of characters.
- **Behaviour**: draws each byte as a character at the text cursor, advancing after each, until
  a `00` byte (not drawn) or, for `06`/`08`, until `r14` characters have been drawn. `r14 = 0`
  or `FF` means no limit (only the `00` ends it). `05`, `06` normal; `07`, `08` inverse.
- **Out**: `rr14` = address of the byte after the last one read (after the `00` if it was
  reached). Other registers preserved.
- **RAM**: `009F` counts down the characters left.

#### `09`-`0C` Draw string at a cell

- **In**: `r8` = cell column, `r9` = cell row, `rr12` = string; `0A` and `0C` also `r14` =
  maximum length (as `06`).
- **Behaviour**: as `05`, but the characters go to consecutive cells of the **whole screen**
  starting at (`r8`, `r9`), each placed as by `03` (`09`, `0A` normal; `0B`, `0C` inverse). The
  text window and the text cursor are unchanged.
- **Out**: `rr14` as for `05`. **RAM**: `009A-009B` = the cell after the last character.

#### `2A` Draw character at a pixel position

- **In**: `r8` = screen column (x), `r9` = screen row (y), `r10` = character code.
- **Behaviour**: draws the character in the current font with the normal colours and
  transparency, with its top-left pixel at (`r8`, `r9`), on the **shown** page. The text
  cursor and window are not used or changed.
- **Out**: `r8`, `r9` changed; all other registers preserved. `009D` bit 6 set.

#### `2B` Skip cell

- **In**: nothing. **Behaviour**: advances the text cursor one cell (the advance rule above)
  without drawing. Registers preserved; `009D` bit 6 cleared.

#### `12` Scroll window

Not called by any cart in the coverage runs. Confirmed as a black box under the console's BIOS
(`probes/12.toml`, `probes/12-origin.toml`): the changed VRAM of every case, page by page,
matches the steps below byte for byte, including a window at `Y = 16` and at `X = 8, Y = 24`,
the shown page 1, and `0206 = 1` with page 0 shown (`0206` plays no part).

- **In**: `r8` = direction: `0` = up (text moves up one row), other = down. `r9` = number of
  text rows to scroll (`0` = 256).
- **Behaviour**:
  1. Turns the cursor off first, exactly as `0E`.
  2. For each step: copies the window's text rows one cell height (`h`) up or down on **page
     0**, opaque, over the window's columns `X .. X+W-1`. The copy counts rows from **screen
     row 0**, not from `Y`, over screen rows `0 .. H-1` (so it is right only when `Y = 0`).
     Up: rows `h .. H-1` move to `0 .. H-h-1`. Down: rows `0 .. H-h-1` move to `h .. H-1`.
  3. Clears the vacated text row (the last row `(H div h) - 1` going up, row 0 going down) as
     `13` does (on the **shown** page, colour 0, using `Y`), after the copy: where the cleared
     row overlaps rows the copy wrote (a window with `Y ≠ 0`), the clear wins.
  4. Between steps (not after the last) waits about 0.49 s (10 timer counts), as `5E` with a
     count of 10: system timer 7 is restarted and `0201` is used.
- **Out**: `r8`-`r11` = the last row cleared, as `13` leaves them: `r8 = X`, `r9 = Y + n×h`
  (`n` = the cleared row), `r10 = W`, `r11 = h`. Other registers preserved; carry clear.
  **RAM**: `0204 = 1` while it runs, 0 after. `009A` = the saved `DMPL` (as the other clears);
  `009D` bit 6 set. The cursor is left off (`009D` bit 5 clear) and is not moved.
- **Timing** (measured, 48 × 32 window, 8-pixel rows): about **2,050-2,130 cycles per step**;
  each wait between steps about **2,708,000 cycles** (0.490 s, about 29.3 frames). So `r9 = 2`
  takes about 2.71 million cycles and `r9 = 3` about 5.43 million.
- **Interrupts**: masked except DMA during each copy; enabled during the waits.
- **Errors**: scrolling down with `H` not a multiple of `h` copies through wrapped row numbers
  and may not end. Undefined; carts must not do it.

#### `13`-`16` Clear text areas

All fill with **colour 0** (whatever `009C` holds) on the **shown** page, opaque, as `23`. The
cursor is not moved. `r8`-`r11` are left holding the last rectangle filled (x, y, width,
height); other registers preserved. A rectangle with zero width or height is skipped.

| # | In | Rectangle cleared |
|---|---|---|
| `13` | `r8` = text row *n* | columns `X .. X+W-1`, rows `Y + n×h` .. `+h-1` |
| `14` | nothing | the cursor's row, from the cursor's column to the window's right edge: x = `X + col×w`, width `W - col×w` |
| `15` | nothing | the whole window `X, Y, W, H` |
| `16` | nothing | as `14`, then every row below the cursor's row: y = `Y + (row+1)×h`, height `H - (row+1)×h` |

Timing: about 975 cycles for `15` (Internet cart), DMA instant.

#### `18` Font mode

- **In**: `r8` = mode.
- **Behaviour**: `009E = r8`. Modes 0-2: set `0087-0089` and `008A` per the table in "Font
  sheets"; `0200` unchanged. Modes 3-10: read the 5-byte descriptor registered for that mode
  (`1A`) and copy it to `0087`, `0088`, `0089`, `008A`, `0200`. The descriptor is read with
  `MMU2` temporarily set to the bank saved by `1A` (then restored), so it comes from that bank
  if its address is in `4000-5FFF`; an address elsewhere reads whatever is mapped there at the
  time of the `18` call. (Quiz Wiz keeps its descriptor in `4000-5FFF`; Batman, Indy 500, Lost
  World and Sonic Jam keep theirs in `6000-9FFF` and rely on their own mapping.) The values
  are copied: changing the descriptor later has no effect until `18` is called again.
- **Out**: registers preserved; `009D` bit 6 set.
- **Timing**: about 220 cycles (mode 0, Lights Out).
- **Errors**: a mode of 3-10 never registered reads whatever the table holds (it is not
  initialised by the BIOS); modes above 10 read past the table. Undefined.

#### `1A` Register font

- **In**: `r8` = font mode (3-10), `rr10` = address of the descriptor.
- **Behaviour**: stores `rr10` and the current `MMU2` in the table entry for mode `r8`
  (`01E8 + 3(r8-3)`). Nothing is checked or read.
- **Out**: registers preserved; `009D` bit 6 set.
- **Errors**: `r8` outside 3-10 writes the 3 bytes at `01E8 + (3(r8-3) mod 256)`, corrupting
  other RAM. Undefined.

#### Cursor (`0D`, `0E`, `5A`, `67`, `68`)

The cursor is a blinking glyph. The **cart** can blink it by calling `5A`, and the **system
tick also blinks it by itself**, as `5A` would, each time system timer 7 expires (about every
0.49 s) while the cursor is on and no `5E` wait is pending (3.2, "Timer 7's expiry"). The BIOS saves
the cell under the cursor in a **save area on page 1**: columns `168 .. 168+w-1`, rows
`128 .. 128+h-1` (the current font's cell size). A cart that draws on page 1 there loses that
area to the cursor.

- **`68` Save cell**: copies the cell at the text cursor on page 0 to the save area (opaque
  VRAM copy). Registers preserved; interrupts masked except DMA during the copy.
- **`67` Restore cell**: copies the save area back to the cell at the **current** text cursor
  on page 0. Same conditions.
- **`0D` Cursor on**: clears `009D` bit 6, sets bit 5, then saves the cell (as `68`). Draws
  nothing.
- **`0E` Cursor off**: if bit 5 is set, clears it and restores the cell (as `67`). If bit 5 is
  clear, does nothing. If the cursor moved since the save, the old cell's pixels land on the
  new cell.
- **`5A` Blink**: if bit 5 is clear, does nothing. Otherwise toggles bit 6:
  - now **set**: saves the cell (as `68`), then draws the cursor glyph at the cursor without
    moving it: with bit 7 set (`0F` underscore style), character `5F` in normal colours; with
    bit 7 clear (block style), character `20` inverse, which with the built-in fonts is a
    cell of solid foreground colour. Bit 6 is left set. (In font mode 2, `5F` maps to the
    glyph of "Y".)
  - now **clear**: restores the cell (as `67`).

  Because most graphics and text services set bit 6 on entry and `1D` leaves it set, the first
  `5A` after such a call takes the "restore" branch.

  The console does not protect a `5A` (or any drawing call) against the tick's own blink: a
  blink landing inside one can leave a stale cell, stray pixels or a stuck cursor (3.2, "A call
  the expiry interrupts").
- **Registers**: all preserved. **Timing**: `0D` about 630 cycles (Internet cart).

#### `2D` Background colour, `59` Cell to pixel, `5F` Mode-2 code, `0F`, `10`, `11`, `17`, `19`

Complete in section 5.

### Sound and link

The sound services, the sample format, the BIOS sample player, the tone sequencer and the link
port. Much of this is cart-facing beyond the service calls: most carts that play samples call
`33` only to have the BIOS parse the header into register bank `38` and then run **their own
copy** of the player on that state (Lights Out, Duke Nukem 3D, Fighters MegaMix and others),
and Centipede runs its own sequencer tick on the BIOS's sequencer RAM while calling `49` to
start notes. The register and RAM layouts below must therefore be kept exactly.

#### Sample data format (4-bit ADPCM)

A sample is a 3-byte header followed by 4-bit ADPCM codes.

- **Header**: a 24-bit big-endian number *L*, the size of the sample **including** the
  header (a sample occupies *L* bytes from its address). Only *L* < `10000` is handled
  correctly: the BIOS scales the high byte of *L* as a count of 8 KiB banks instead of
  64 KiB. All BIOS and cart samples seen are below `8000`.
- **Data**: two codes per byte, **low nibble first**. In each 4-bit code, bit 0 is the sign
  (1 = down) and bits 1-3 the magnitude *m* (0-7).
- **How much is played**: the BIOS (and every cart player that uses `33`'s registers) plays
  the *L* bytes that **follow the header**, i.e. the *L* - 3 data bytes **and the 3 bytes
  after the sample**. Those 3 bytes (6 codes, about 0.75 ms) are part of the sound; a sample
  should be followed by 3 bytes that are harmless to play (the BIOS's own samples are packed
  back to back, so they play the next sample's header).
- **Decoder**: an 8-bit unsigned level *V* (silence = `80`) and a state *s* (0-7). For each
  code: *d* = step[*s*][*m*]; *V* = *V* + *d* (sign 0) or *V* - *d* (sign 1), clamped to
  `00`-`FF`; then *s* = next[*s*][*m*]. *V* is the value written to `SGDA`.
- **Step table** step[*s*][*m*] (decimal):

  | *s* \ *m* | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
  |---|---|---|---|---|---|---|---|---|
  | 0 | 0 | 1 | 2 | 4 | 6 | 8 | 12 | 16 |
  | 1 | 1 | 3 | 5 | 9 | 13 | 17 | 25 | 33 |
  | 2 | 2 | 5 | 8 | 14 | 20 | 26 | 38 | 50 |
  | 3 | 3 | 7 | 11 | 19 | 27 | 35 | 41 | 67 |
  | 4 | 4 | 9 | 14 | 24 | 34 | 44 | 64 | 84 |
  | 5 | 5 | 11 | 17 | 29 | 41 | 53 | 77 | 111 |
  | 6 | 6 | 13 | 20 | 34 | 48 | 62 | 90 | 118 |
  | 7 | 7 | 15 | 23 | 39 | 55 | 71 | 103 | 125 |

  (Rule: (*s* + 1) × *b*[*m*] + *s* with *b* = 0, 1, 2, 4, 6, 8, 12, 16, except
  step[3][6] = 41, step[5][7] = 111 and step[7][7] = 125, which carts' data are encoded
  against and must be kept. Carts read these two tables from the kernel at a fixed
  position: see "The decode table carts read directly".)
- **Next state** next[*s*][*m*]: *m* = 0-1: *s* - 1 (not below 0); *m* = 2-3: *s*;
  *m* = 4-5: *s* + 2; *m* = 6: *s* + 3; *m* = 7: *s* + 4; never above 7.
- **Start-up, as the BIOS player behaves** (every start and every resume): *V* starts at
  `80`. The first two codes do **not** use the table: the first moves *V* by `55` and the
  second by `38` (hex), each in the direction of its own sign bit, clamped (so a sample whose
  first two codes have sign 0 starts `80`, `D5`, `FF`). From the third code on, decoding uses
  the table, starting in state 0. The open BIOS should reproduce this, since the BIOS's and
  carts' samples were heard this way.

#### The BIOS sample player

Started by `34` with `r0` bits 0-1 = 1, on whatever `33` (or the last stop) left in bank `38`.

- **Rate**: Timer1 at `TM1C = 80`, `TM1D = D0`: about 24,038 interrupts a second; one
  sample per 3 interrupts, **about 8,013 samples a second** (125 µs). Under the emulator's
  5 MHz peripheral-clock model; see Questions.
- **Each sample period**: write the current *V* to `SGDA` first, then decode the next code
  (reading the data through `MMU3`, restored afterwards) into *V*. So `SGDA` lags the decoder
  by one sample, and the value decoded from the last code is never output.
- **Banks**: the read position is a CPU address in `6000-7FFF` plus an MMU bank; when it
  reaches `8000` it becomes `6000` in the next bank. Samples may cross 8 KiB banks.
- **End**: after each code, if the read position's bank equals the end bank and its address
  is at or past the end address, the player stops exactly as `34` mode 0 (below, ramp rule
  included) and posts **`A0`**. The `A0` parameter is **not** 0: it is the decoder's
  internal state byte, so treat it as undefined. If the queue is full the `A0` is lost (no
  retry); `00A8` bit 0 is cleared all the same.
- **Sound registers**: `SGC = 88` (DAC only) while it plays (unless muted, see `34`). Tone
  generators are not touched by the player.
- **System tick**: runs from the player every 40 samples (3.1), with the key-scan flag and
  timers. The clock timer does nothing while `00A8` bit 0 is set (3.3).
- **Timing per interrupt** (measured on the boot intro sample, about 60,000 interrupts, in the
  emulator's model, where taking an interrupt costs no cycles itself; each figure runs from
  the interrupt being taken to the first instruction after its return, and covers the whole
  time interrupts stay masked). Interrupts are **never re-enabled inside** any of these
  interrupts, tick included.
  - **Divider-only** interrupts (2 of every 3): **87 cycles**, always. About 73 of them are
    the Timer1 entry and the `2142` tail (1.2) that every Timer1 handler pays.
  - **Output/decode** interrupt (every 3rd: `SGDA` write, then the next code decoded):
    **214** for the first (low-nibble) code of a byte, **238** for the second (high-nibble)
    code, which also advances the read position; **+4** when the code's sign is down;
    **+6 to +10** when *V* clamps at `00` or `FF`; **+19** while the read position is in the
    same MMU bank as the end position (the end test is then made in full). So 214-265, mean
    235.5 on the intro sample. Not measured: the interrupt that crosses into the next 8 KiB
    bank, the two start-up codes, and the last one (which runs the stop and posts `A0`).
  - **The system tick runs in the output/decode interrupt**, after that interrupt's output and
    decode, with interrupts still masked; the two divider-only interrupts never carry it. The
    tick adds, on top of the output/decode cost above:

    | Tick | Added cycles |
    |---|---|
    | Plain tick (not a 4th, not a 10th) | **155** |
    | Every 4th tick (key-scan flag set), `00BD` bits 5 and 6 clear | **+26** (181) |
    | Every 10th tick (software timers count), counting only | 155 + **16 + 38 per timer that is not running + 94 per running timer** (8 timers; with only timer 7 running: **531**; each further running timer **+56**) |
    | A timer 0-6 that reaches 0 and posts `90 + n` (queue not full) | about **+288** over its running count |
    | Timer 7 reaching 0 (restart at 10, no event) | about **+385** over its running count |

    So with only timer 7 running (the BIOS's own case) a tick interrupt keeps interrupts
    masked for **369-420 cycles** plain or on a 4th tick, **745-831** on a 10th tick, about
    **1,080-1,210** on the 10th tick where timer 7 restarts, and about **1,090-1,500** on a
    10th tick where a timer posts (the upper end when timer 7 restarts in the same tick).
    Which ticks are 4th and 10th follows the dividers `00B5` and `00B4` (3.1). Not measured: the 4th tick with
    `00BD` bit 5 or 6 set (the touch and repeat counters), a tick hook that is on (`0169`
    bit 0 or 4, the tone sequencer), the ticks skipped by `00A8` bit 4 or 7, and a post into a
    full queue.
- **Lost Timer1 requests**: Timer1 keeps requesting every 230.04 cycles while an interrupt is
  masked. One request stays pending and is taken right after the return; any further request
  in the same masked stretch is lost. The player counts only the interrupts it takes, so each
  lost request delays the next sample (and every later one, and the next tick) by one period
  (230 cycles). Measured, as the time between consecutive ticks against the ideal 120
  periods (27,604.8 cycles):
  - plain and 4th ticks (369-420 masked): **0 lost**. Output/decode interrupts longer than
    230 cycles only make the next divider-only interrupt come at once; nothing is lost;
  - 10th ticks, counting only (745-831 masked): **2 lost**;
  - 10th tick with timer 7 restarting (1,080-1,210 masked): **3 or 4 lost**; with a timer
    posting its event (about 1,500 masked): **6 lost**.

  In other words a tick interrupt loses about floor((*lag* + *M*) / 230.04) - 1 requests,
  where *M* is its masked length and *lag* (0 to about one period) is how late it was taken
  after its request. Over the intro sample, every 10 ticks took **276,489-276,498 cycles**
  (1,200 interrupts taken, 1,201.9 periods: **1.9 requests lost per 10 ticks**), and
  276,949 cycles (3.9 lost) for the 10 ticks that hold a timer-7 restart. More running timers,
  or timers that post, raise this (a 10th tick reaches 3 lost from about 4 running timers);
  this is consistent with about 2.4 lost per 10 ticks measured on a cart's title sample.
- **RAM used**: `00AC` (interrupt divider, counts 3), `00AD` (tick divider: 118 after a
  start, then 40), `00B0` (the level *V*). `00A8` bit 0 = playing; bit 2 = nibble phase (set:
  the next code is the high nibble of the current byte). Cart players reuse `00AC`, `00AD`
  and `00B0` with the same meanings (Lights Out sets them `03`, `28`, `80`), so the open BIOS
  must keep these bytes free of other uses.
- **Register bank `38`** holds the player state (also the Timer1 entry bank, 1.2):

  | Register (`PS0 = 38`) | Register-file byte | Meaning |
  |---|---|---|
  | `r0` | `38` | Scratch |
  | `r1` | `39` | Decoder state byte: 8 × state; `7F` after a `34` start (start-up steps), low byte of *L* after `33`. Encoding in "The decode table carts read directly" |
  | `r2:r3` | `3A`-`3B` | CPU address (`6000-7FFF`) of the next data byte |
  | `r4` | `3C` | MMU bank of the next data byte |
  | `r5` | `3D` | High byte of *L* (left by `33`) |
  | `r6:r7` | `3E`-`3F` | CPU address (`6000-7FFF`) of the end position |
  | `r8` | `40` | MMU bank of the end position |
  | `r9` | `41` | Saved Timer1 bank byte (`00A6` before the start) |
  | `r10:r11` | `42`-`43` | Saved Timer1 vector (`0102` before the start) |
  | `r12`, `r13`, `r15` | `44`, `45`, `47` | Player scratch (`r15` holds the interrupted `MMU3`) |
  | `r14` | `46` | Interrupted `MMU2` (1.2) |

  The end position is the sample address + 3 + *L*. Carts' own players read `r2`-`r8` as
  `33` leaves them and save the Timer1 vector and bank byte into `r10:r11` and `r9` when they
  start, because `33` and `34` mode 0 **restore Timer1 from `r9`-`r11`**. The open BIOS must
  use exactly this layout.

#### Kernel-resident samples that carts address directly

Carts that pass a **kernel** address (24-bit address below `40000`) to `33` need a valid
sample header at that exact position in the open BIOS image. The cart takes the length from
the header, so the open BIOS's own sample may be any length that fits, but its *L* + 3 bytes
(header, data and the 3 played bytes after it) must stay inside the space given.

| Cart | Address passed (`r1:rr2`) | Kernel bank : offset in bank | Tiger sample size *L* | Space available |
|---|---|---|---|---|
| Duke Nukem 3D | `03:FDC6` | bank `1F` : `1DC6` | `013F` (319) | to the end of the kernel image: *L* ≤ 567 |
| Lights Out | `02:D023` | bank `16` : `1023` | `06B1` (1713) | up to `02:D6D4`, the next one: *L* ≤ 1713, so that the 3 played bytes after it are the next sample's header |
| Lights Out | `02:D6D4` | bank `16` : `16D4` | `0CA0` (3232) | *L* ≤ 3232 keeps it inside the Tiger sample's footprint; more is allowed if the open BIOS leaves the bytes after it free |

- `03:FDC6` is also the sample that `4E`, the BIOS's dialogs and the BIOS's own key clicks
  play, so the open BIOS's click must live there.
- Duke Nukem 3D and Lights Out play these with their own players, which map the sample's bank
  and the next one into `MMU3`/`MMU4`; the kernel image's last bank is followed by cart bank
  `20` in that window, which is harmless for a sample that ends inside the image.
- Carts seen calling `4E` (Batman and Robin, Henry, Jeopardy!, Quiz Wiz, Williams Arcade
  Classics) get the click through `4E`; apart from the table above, every cart passes only
  cartridge addresses to `33`. Coverage: launch plus a few minutes of scripted presses per
  cart, and a scan of every cart's `33` call sites for kernel addresses loaded as constants;
  see Questions for what was not searched.
- The only cart that calls `48` (Williams Arcade Classics) passes cartridge addresses; no
  cart was seen reading sequence data from the kernel.

#### The decode table carts read directly (`02:36D4`)

Cart sample players do not carry their own step table: they read the kernel's, at CPU `36D4`
with `MMU1 = 02` (kernel bank `02`, offset `16D4` in the bank; kernel image offset
`056D4`). The open BIOS must have the table at exactly this position and keep `MMU1 = 02`
whenever a cart's Timer1 handler can run.

- **Who reads it**: the same sample-player code is in 24 of the 25 cart images scanned (all
  but Game.com Internet), each with one read on the "up" path and one on the "down" path. Seen
  running: Sonic Jam (it calls `33` but not `34` and installs its own Timer1 handler), and the
  carts named above as running their own copy of the player (Lights Out, Duke Nukem 3D,
  Fighters MegaMix). The BIOS's own player reads it the same way.
- **State encoding**: the decoder state lives in bank-`38` `r1` as a **state byte** *S*,
  normally 8 × *s* (`00`, `08`, ... `38`). For each code with magnitude *m* (code bits 1-3)
  the player reads the 2-byte entry at byte offset (2 × (*S* OR *m*)) **mod 256** from
  `36D4`: the first byte (lower address) is the step *d*, the second is the new state byte.
  (Carts read it as a word into `rr0`, so the step lands in `r0` and the new *S* in `r1`.)
  Bit 7 of *S* is therefore ignored, and the window a player can reach is the 256 bytes
  `36D4-37D3` (kernel `056D4-057D3`).
- **Rows 0-7 (`36D4-3753`, 128 bytes, 64 entries)**: entry *s* × 8 + *m* is at offset
  16 × *s* + 2 × *m* and holds (step[*s*][*m*], 8 × next[*s*][*m*]), from the step and
  next-state tables of the sample format above. This is the whole table: nothing in it is
  past state 7, and the start-up steps are not rows of it. With a clean *S* (a multiple of 8
  up to `38`) every read stays in these 128 bytes, which is all a running player ever reads
  after its first code.
- **What a player starts from**:
  - `33` leaves bank-`38` `r1` = the **third** header byte (low byte of *L*) and `r0` = the
    second header byte. Cart players (Lights Out, Sonic Jam) do not set `r1` when they
    start, so their first code is decoded with *S* = the low byte of *L*: its low 3 bits are
    ORed into that code's magnitude, and if its bit 6 is set the first read falls in the
    second half of the window (below). From the second code on, *S* is whatever that entry
    gave.
  - `34` start leaves `r1 = 7F`. The BIOS player's two start-up steps are this encoding:
    state byte `7F` gives step `55` and new state byte `F7` whatever *m* is; `F7` gives step
    `38` and new state byte `80`; `80` decodes as state 0 (bit 7 ignored). An open-BIOS
    player may do the start-up another way, but `r1` should go `7F`, `F7`, `80`, then
    8 × *s* as here.
- **The second half (`3754-37D3`, 128 bytes)**: reached only when *S* has bit 6 set. In the
  console's BIOS it is not table data: a cart whose sample's *L* low byte has bit 6 set gets
  an unrelated step and state byte for its first code, and possibly a few more, before
  settling into rows 0-7 (a short click at the start that carts were heard with and that the
  open BIOS cannot match). The open BIOS should fill it so that every entry is a valid one:
  entry *i* (64-127) = entry *i* - 64 (a copy of rows 0-7), except that entries `77`
  (offset `EE`) and `7F` (offset `FE`) may hold the start-up pairs (`38`, `80`) and (`55`,
  `F7`) if its own player starts that way. Then a cart's first code decodes as state
  (*L* low byte >> 3) AND 7 and every later state byte is clean. Nothing else in this half is
  read by any cart found.
- **Around it**: no cart was found reading other kernel bank-`02` bytes near the window;
  `36D4-37D3` is the only fixed range here. Code or data may sit right before `36D4` and
  right after `37D3`.

#### `33` Load sample

Parses a sample header into the player registers (bank `38`). Does not start playback.

- **In**: `r1:rr2` = 24-bit address *A* of the sample's header. *A* below `40000` is kernel
  ROM offset *A*; *A* at `40000` and up is cartridge image offset *A* - `40000` (MMU bank
  *A* >> 13, i.e. `20` and up). `r0` is ignored (carts leave their own player's arguments
  there).
- **Behaviour**:
  1. If a sample is playing (`00A8` bit 0), stop it exactly as `34` mode 0 (no `A0` posted).
  2. Read the 3 header bytes through `MMU3` (restored).
  3. Fill bank `38`: `r2:r3`/`r4` = position of the first data byte (*A* + 3), `r6:r7`/`r8` =
     end position (*A* + 3 + *L*), `r5` = high byte of *L*, `r0` = the second header byte
     and `r1` = the third (low byte of *L*). Cart players start decoding from this `r1`
     (see "The decode table carts read directly"), so keep it.
- **Out**: `r4` = *A* >> 13 (the MMU bank of the header). `r0`-`r3` and `r5`-`r15` of the
  caller's bank preserved. Carry undefined.
- **Hardware registers**: none (except through the stop in step 1).
- **Events**: none.
- **Timing**: about 420 cycles when no sample is playing (Lights Out).
- **Errors**: if the header ends within the last 3 bytes of an 8 KiB bank (*A* mod `2000` ≥
  `1FFD`), the start position is wrapped inside the header's bank and the wrong bytes are
  played. *L* ≥ `10000` gives a wrong end bank. Nothing is reported.

#### `34` Sound control

- **In**: `r0`. First, `00A8` bit 1 = `r0` bit 2 (in every mode). Then `r0` bits 0-1:
  - **0, stop**: with interrupts disabled: clear `00A8` bits 0-2; `TM1C = 81`, `TM1D = 18`,
    `00B5 = 4`, `00B4 = 10`; restore the Timer1 vector `0102` from bank-`38` `r10:r11` and the
    bank byte `00A6` from `r9`; clear `00BC` bit 6. Then, **only if no tone generator is
    enabled** (`SGC` bits 0-2 all clear): ramp `SGDA` down from its current value to `00`
    one step at a time, then `SGC = 00`. If a tone generator is enabled, `SGDA` and `SGC`
    are left alone. No event. The restore from `r9`-`r11` happens whether or not anything
    was playing.
  - **1, start (or resume)**: with interrupts disabled: save `0102` into bank-`38`
    `r10:r11` and `00A6` into `r9`; install the BIOS player as the Timer1 handler (its bank
    byte goes in `00A6`); `TM1C = 80`, `TM1D = D0`; set `00BC` bit 6; `00AC = 3`,
    `00AD = 118`, `00B0 = 80`; set the decoder for the start-up steps (bank-`38`
    `r1 = 7F`, see "The decode table carts read directly"). Then, unless sound is
    muted (`00BC` bit 5, service `49`): if `SGC` bits 7 and 3 are both clear, ramp `SGDA`
    up from `00` to `7F` one step at a time with `SGC = 88`; then `SGC = 88`. (Muted: `SGC`
    and `SGDA` untouched.) Set `00A8` bit 0. Playback continues from the position in bank
    `38`: after `33`, the start of the sample; after a stop, where it stopped, from the low
    nibble of the current byte and with the start-up steps again. This is the only
    "pause/resume" there is. **Must not be called while a sample plays**: the player would
    save itself as the vector to restore, and the system tick would not come back.
  - **2, stop without restore**: with interrupts disabled: `TM1C = 81`, `TM1D = 18`,
    `00B5 = 4`, `00B4 = 10`; set the Timer1 vector to the BIOS's own system tick (not the
    saved one; `00A6` unchanged); clear `00BC` bit 6; `SGC = 00` at once (no ramp). `00A8`
    is **not** changed, so bit 0 stays set: the clock and auto-off stay paused, `4F` keeps
    reporting "playing" and `2F` keeps waiting without halting, until something clears it.
  - **3**: nothing more.
- **Out**: depends on the mode.
  - Modes 0 and 3: `r0` = input `r0` AND 3 (so `00` or `03`); `r1` and all other registers
    preserved.
  - Modes 1 and 2: `r0:r1` = the word the call has just written to the Timer1 vector
    (`r0` = the new byte at `0102`, `r1` = the new byte at `0103`). The value is the BIOS's
    own handler address, so a cart can rely only on "`r0:r1` equals the new `0102-0103`",
    never on the number; the open BIOS returns its own vector word the same way. All other
    registers preserved. (Probe `34`, "stop without restore", `r0 = 06`: `r0:r1` change,
    `r2`-`r15` kept.)
  - Carry undefined in every mode.
- **Interrupts**: the caller's interrupt enable is restored.
- **Events**: none.
- **Timing**: start with the ramp-up about 3,300 cycles (Batman and Robin, from `SGC = 00`).
  The stop ramp takes time in proportion to `SGDA` (up to 255 steps): about 2,400 cycles
  from `SGDA = 40`, about 300 cycles when a tone generator is on (no ramp). Mode 2 about
  280 cycles; mode 3 about 180 (conform, console BIOS, gate included).
- **Carts**: carts call it only to **stop** (mode 0) their own player's sample: `r0 = 04`
  (Duke Nukem 3D, Henry, Indy 500, Mortal Kombat Trilogy, Quiz Wiz, both Wheel of Fortunes)
  or `0C` (Fighters MegaMix). Williams Arcade Classics also **starts** the BIOS player with
  `r0 = 05` after `33` on its own samples (and stops with `04`); the other carts use the BIOS
  player only through `4E`.

#### `4E` Click

Plays the click sample and waits for it to finish.

- **In**: nothing.
- **Behaviour**: as `33` with `r1:rr2 = 03:FDC6`, then `34` with `r0 = 5` (start, `00A8`
  bit 1 set), then calls `4F` until it returns carry set. Keys are not scanned while it
  waits; ticks, timers and the tick hook continue.
- **Out**: `r0`-`r3` preserved; `r4` = the click's bank (`1F`). `00A8` bit 1 left set.
- **Events**: the click's `A0` is removed by the final `4F`. (`4F` removes the **oldest**
  `A0`: if an older `A0` was already queued, that one goes and the click's stays.)
- **Timing**: the whole call lasts the click's playing time plus the ramps: 441,000 cycles
  (79.8 ms, 4.8 frames) with the Tiger click (Batman and Robin).
- **Carts**: Batman and Robin, Henry, Jeopardy!, Quiz Wiz, Williams Arcade Classics.

#### `4F` Sample done?

- **In**: nothing.
- **Out**: `00A8` bit 0 set (playing): carry clear, nothing else. Clear: removes the oldest
  queued event whose code is `A0` (any parameter), if there is one, and returns carry set.
  All registers preserved.
- **Events**: removes at most one `A0`; the other events keep their order.
- **Timing**: short (tens of cycles while playing; a queue scan otherwise).
- **Carts**: polled in tight loops by Duke Nukem 3D, Lights Out, Henry, Indy 500 and others.

#### `84` Wave stream

Plays a stream of 34-byte frames through the two tone generators' wave RAM. No cart was seen
calling it. The entry was checked by running the console's BIOS as a black box under the
emulator (the probe cart calling `84`, then `34`, with the sound registers, `00A8` and the event
queue watched cycle by cycle). The cycle counts below come from the emulator's CPU clock
(5,529,600 Hz).

- **In**: `rr2` = CPU address (`6000-7FFF`) of the first frame, `r4` = its MMU bank, `rr6` =
  number of frames (`0000` = 65,536).
- **Behaviour** (interrupts disabled while it sets up): copies `rr2`, `r4`, `rr6` into bank
  `38`; saves the Timer1 vector and bank byte into bank-`38` `r10:r11` and `r9` (as `34`
  start); installs the stream handler on Timer1; sets `00A8` bits 0 and 1; `TM1D = 15`,
  `TM1C = 81` (about 232.5 interrupts a second); `SG0L = 1F`, `SG1L = 02`,
  `SG0T = SG1T = 0278` hex (632: `SG0TH = SG1TH = 02`, `SG0TL = SG1TL = 78`). `SGC` and `SGDA`
  are not touched by the call itself. The call takes about 540 cycles (gate included).
  Interrupts between frames: 23,787 cycles (232.46 Hz).
- **Each Timer1 interrupt**, while `00A8` bit 1 is set: `SGC = 88`; `SGDA` = the second
  extra byte of the previous frame (bank-`38` `r8` for the first frame); map the frame's bank
  and the next into `MMU3`/`MMU4`; copy the frame's first 16 bytes to SG0's wave RAM
  (`0060-006F`) and the next 16 to SG1's (`0070-007F`); read two extra bytes *a*, *b* (keep
  *b* for the next interrupt); restore `MMU3`/`MMU4`; after a short delay `SGC = 8B` and
  `SGDA` = *a*; after a further delay `SGDA = 88`. Advance to the next frame (crossing banks
  as the sample player does); count down the frames and clear `00A8` bit 1 when the count
  reaches 0. Then run the system tick (3.1).
- **Step timing** (measured): `SGC = 88` and the first `SGDA` write come 6 cycles apart at
  the start of the step. `SGDA` holds *b* (previous frame) for 636 cycles (about 115 µs),
  during which the tone generators are off (`SGC` bits 0-1 clear) and the wave RAM is
  rewritten. Then `SGC = 8B`, and 4 cycles later `SGDA` = *a*, held for 630 cycles (about
  114 µs). Then `SGDA = 88` until the next step, about 22,500 cycles later. So each frame is
  heard as two short DAC pulses followed by the two tone generators playing the new wave RAM.
  The first step comes about one period (about 23,800 cycles) after the call. `00A8` bit 1 is
  cleared during the step that plays the last frame, before its `SGC = 8B`.
- **End**: at the first interrupt that finds `00A8` bit 1 clear (count reached 0, or the
  cart called `34` with `r0` bit 2 clear, e.g. `r0 = 3`): clear `SGC` bits 0-1, stop as `34`
  mode 0 (restores Timer1 from bank `38`), clear `00A8` bit 0, post `A0`, run the system
  tick. After a normal end, or a stop after at least one step, `SGC` is `88` once bits 0-1
  are cleared, so the `34` stop ramps `SGDA` down from `88` to `00` (about 4,500 cycles,
  32 cycles a step) and then sets `SGC = 00`.
- **`A0` parameter**: `00` when the stream ends after at least one step (count reached 0, or
  stopped by `34` mid-stream). If `34` clears `00A8` bit 1 before the first step has run, the
  `A0` is posted with an undefined, non-zero parameter (under the console a leftover byte). The open BIOS
  posts `00` in every case; carts can rely only on the code `A0` (`4F` ignores the parameter).
- **Out**: all of the caller's registers preserved (checked: `r0`-`r15`). Carry undefined.

#### Tone sequencer: data format and RAM

Two channels: channel 0 drives tone generator SG0, channel 1 drives SG1. A sequence is a list
of 3-byte entries read from a CPU address; the channel's bank byte is put in `MMU2` while an
entry is read (so it selects the bank for addresses in `4000-5FFF`; other addresses are read
as currently mapped, which Centipede relies on).

**Entry**: byte 0 = note, byte 1 = volume, byte 2 = duration.

- **Note** `00`: end of sequence; the channel stops (as `49` `r1 = 0`).
- **Note** `80`: rest; the channel's generator is disabled for this entry but the channel
  keeps running.
- **Note** `10`-`55`: pitch. The time constant written to `SGnT` (`SG0TH:SG0TL` /
  `SG1TH:SG1TL`) is round(156,250 / *f*) with *f* = 440 × 2^((*n* - `3A`)/12) Hz (note `3A`
  is A4 = 440 Hz, note `10` is D#1, 12 notes per octave). One exception: note `30` writes
  631 (the formula gives 633).
- **Other notes** (`01`-`0F`, `56`-`7F`, `81`-`FF`): `SGnT` = `FFFF` is written.
- **Volume**: the generator level is `SGnL` = ⌊⌊volume / *k*⌋ × *e* / 255⌋, where *k* is the
  number of `SGC` bits 0-3 set once the note is on (DAC counted) and *e* is the channel's
  envelope level (`0171`/`0172`). *e* is 0 when a note starts, so a note is silent until the
  first envelope step sets it. *k* is read from `0175` at each envelope step; if a cart has
  written 0 there, it acts as *k* = 1 (⌊volume × *e* / 255⌋), with no other effect (not
  checked on hardware).
- **Duration**: in sequencer steps of 5 system ticks (about 24.6 ms); 0 means 256.

**RAM** (cart-facing; Centipede and other carts write it directly):

| Address | Meaning |
|---|---|
| `0169` | Bit 0: channel 0 running (tick hook active). Bits 1-2: channel 0 instrument. Bit 3: channel 0 sounding (not a rest). Bit 4: channel 1 running. Bits 5-6: channel 1 instrument. Bit 7: channel 1 sounding. Cleared by `6E` |
| `016A-016B`, `016C-016D` | Channel 0 / channel 1: CPU address of the current entry (word) |
| `016E`, `016F` | Channel 0 / channel 1: bank byte put in `MMU2` while an entry is read |
| `0170` | Envelope flags: bit 0 set when a channel 0 note starts, bit 4 when a channel 1 note starts; bit 0 is cleared when either channel's envelope ends |
| `0171`, `0172` | Channel 0 / channel 1 envelope level *e* |
| `0173`, `0174` | Channel 0 / channel 1 steps left in the current entry |
| `0175` | *k*, the number of `SGC` bits 0-3 set (the divisor of the volume) |
| `0176` | Ticks to the next sequencer step, counting down (see the default tick hook); 0 at power-on; written only by the default hook |
| `01A8`, `01A9` | Channel 0 / channel 1 position in the instrument's envelope |
| `01AA`, `01AB` | Channel 0 / channel 1 envelope finished (1) |
| `01AC-01AD` | Tick hook (1.6); default: the BIOS sequencer tick below |

**Default tick hook** (called on every system tick while `0169` bit 0 or 4 is set; Williams
Arcade Classics plays its tunes on it, through `48` and `49`, with instrument 3 on channel 0;
Centipede installs its own hook instead): each tick is either a step or an envelope tick,
never both. **Phase**: on each tick, if `0176` is 0, or is 1 (it would count down to 0), the
tick is a **step** and `0176` is set to 5 before the channels are processed; otherwise
`0176` is decremented and the tick is an envelope tick. So once running, `0176` reads 4, 3,
2, 1 after the four envelope ticks and 5 after the step: one step every 5 ticks. A cart
writing *n* ≥ 2 to `0176` gets *n* - 1 envelope ticks and then a step. `48` and `49` never
touch `0176`, and the hook does not run while neither channel is running, so the phase
carries over from one tune to the next: after power-on (0) the first tick after `49`
`r1 = 1` is already a step (the first entry then lasts (duration - 1) × 5 + 1 ticks); after a
tune ends by its own `00` note (at a step, so `0176` = 5) the next tune's first step comes on
its 5th tick (duration × 5 ticks); after a cart stops a channel mid-tune it depends on where
the count stood. **Step**: for each running channel, count its steps left down and, at 0,
advance its entry address by 3 and play that entry (as `49` `r1 = 1`). On the other 4 ticks, **envelope**:
for each running channel whose envelope has not finished, take the next byte of its
instrument's envelope: `00` finishes it (*e* = 0); otherwise *e* = 2 × (byte - `80`) modulo
256 (a result of 0 also finishes it); then recompute `SGnL` as above. Channel 0's envelope
position advances by 3 per step and channel 1's by 1 (positions stop rather than wrap past
`FF`). Instrument envelopes are the BIOS's own sound design: instruments 1 and 3 have real
envelopes, instrument 2's is empty (its notes stay silent) and instrument 0's is read from
on-chip RAM from `0000` up (unpredictable). As heard on channel 1 (one envelope byte per
envelope tick, about 4.9 ms each): instrument 1 starts at a medium level, jumps to near full
and decays smoothly to 0 over about 85 envelope ticks (about 0.42 s); instrument 3 holds a
steady level of about 7/8 of full for about 86 envelope ticks, then ends. On channel 0 the
same envelopes are read three times as fast (every third byte), so instrument 1 decays in
about 29 envelope ticks and instrument 3 holds for about 30 envelope ticks and then gives a
few irregular levels before ending (this is what Williams Arcade Classics' tunes sound like).
The open BIOS gives instruments 1 and 3 its own envelopes of similar character.

**Waveform**: the sequencer never loads wave RAM; notes play whatever 32-step waveform is in
SG0's/SG1's wave RAM. The BIOS loads both at power-on with the same single-cycle, full-scale
sine-like wave, and Centipede's music plays on it without loading its own, so the open BIOS
must load a waveform of that kind at power-on (its own).

#### `48` Set tone sequence

- **In**: `r0` = channel (0 = channel 0, anything else = channel 1). `r1` bits 0-1 =
  instrument. `r4:rr2` = 24-bit address of the sequence: bank = (`r4` × 8 + `r2` >> 5)
  modulo 256, window address = ((`r2` AND `1F`) + `40`):`r3` in `4000-5FFF`.
- **Behaviour**: stops the channel (as `49` `r1 = 0`); puts the instrument in `0169` bits
  1-2 (channel 0) or 5-6 (channel 1); stores the bank in `016E`/`016F` and the window address
  in `016A`/`016C`. Does **not** start it: callers follow with `49` `r1 = 1` for the same
  channel. Does not touch the step counter `0176` (the phase carries over; see the default
  tick hook).
- **Out**: `r0`, `r3` preserved; `r1` = the instrument already shifted into its `0169`
  position: channel 0 `r1` = (input `r1` AND 3) × 2, channel 1 `r1` = (input `r1` AND 3) ×
  `20` (probe `48`: `r1 = 03` on channel 0 gives `06`, `r1 = 81` on channel 1 gives `20`);
  `r2` = (`r2` AND `1F`) + `40`; `r4` = the bank. Others preserved. Carry undefined.

#### `49` Tone control

- **In**: `r1` = function, `r0` = channel (0 = channel 0, anything else = channel 1).
  - **`r1 = 0`, stop channel**: clear the channel's `0169` bits (0 and 3, or 4 and 7) and its
    generator enable (`SGC` bit 0 or 1); unless a sample plays (`00A8` bit 0), also clear
    `SGC` bit 3. Then refresh bit 7 (below).
  - **`r1 = 1`, play the entry at the channel's address** (`016A`/`016C`): reset its envelope
    (`01A8`/`01A9` = 0, `01AA`/`01AB` = 0, *e* = 0, `0170` as above); load the steps left
    from byte 2. Note `00`: stop the channel (as `r1 = 0`). Note `80`: disable the channel's
    generator and set only its "running" bit. Otherwise: write the time constant (above),
    `SGDA = 80`, `SGC` |= `89` (channel 0) or `8A` (channel 1), but with bit 7 cleared if
    muted (`00BC` bit 5); count *k* (`SGC` bits 0-3 now set) and store it in `0175`; set
    this channel's level from the volume byte (0, since *e* = 0); set its "running" and
    "sounding" bits. The **other** channel's level `SGnL` is **never** changed by `49`: it
    keeps the value computed with the old *k* until that channel's next envelope step
    recomputes it with the new *k* (probe `49`, "play note 30 on channel 1, channel 0 on":
    `SG0L` stays `10` while *k* goes 2 → 3). Nothing else observable depends on the old
    *k*. The step counter `0176` is not reset (no `49` function touches it), so the first
    step of the new entry comes on whatever tick the running count gives (default tick
    hook). A *k* of 0 written by a cart is handled as 1 at envelope steps (Volume, above).
  - **`r1 = 3`, mute**: set `00BC` bit 5, then refresh. **`r1 = 4`, unmute**: clear it, then
    refresh.
  - **Any other `r1`**: refresh only.
  - **Refresh**: `SGC` bit 7 = 1 if `00BC` bit 5 is clear and any of `SGC` bits 0-3 is set,
    else 0.
- **Out**: all registers preserved. Carry undefined.
- **Carts**: Centipede calls it about once per note with `r0 = 1`, `r1 = 1` after setting
  `016C` itself (its own tick hook does the rest); Williams Arcade Classics calls `48` then
  `49` `r1 = 1` on channel 0 and lets the default hook play the tune.

#### `4A`, `4B` Tone channel done?

- **`4A`** (channel 0): if `0169` bit 0 is set, carry clear. Otherwise remove the oldest
  queued event with code **`A5`** and return carry set. **`4B`** (channel 1): the same with
  `0169` bit 4 and code `A6`.
- Nothing posts `A5` or `A6` for the sequencer; note that `4A` can swallow a link-error `A5`
  (3.5). All registers preserved.

#### `3C` UART init

- **In**: `r0` bits 0-2 = rate index, bits 3-5 = frame format.
- **Behaviour**: `URTC = 00` (transmit and receive off); `TM0D` and `TM0C` from the index;
  then `URTC` = `r0` bits 3-5 in bits 0-2 (bit 0: two stop bits, bit 1: odd parity, bit 2: no
  parity). Transmit and receive stay disabled until `3D`.

  | Index | `TM0D` | `TM0C` | Rate (emulator timer model) |
  |---|---|---|---|
  | 0 | `0F` | `80` | 5,208 baud |
  | 1 | `20` | `80` | 2,441 baud |
  | 2 | `41` | `80` | 1,202 baud |
  | 3 | `80` | `80` | 610 baud |
  | 4 | `10` | `81` | very slow (about 5 baud) |
  | 5 | `07` | `80` | 11,161 baud |
  | 6, 7 | `21` | `81` | very slow (about 2 baud) |

  Fighters MegaMix uses index 5, no parity, one stop bit (`r0 = 25`).
- **Out**: `r0` = the `URTC` value written; `r2:r3` = `00`:(2 × index + 1); `r7` = input
  `r0`. Others preserved.
- **Interrupts, events**: none.

#### `3D` Open link

- **In**: `r0` flags; `rr2` transmit buffer address, `rr8` its size; `rr4` receive buffer
  address, `rr10` its size.

  | `r0` bit | Meaning |
  |---|---|
  | 0 | Enable transmit (`URTC` bit 4) |
  | 1 | Enable receive (`URTC` bit 3) |
  | 2 | Set up the transmit ring |
  | 3 | With bit 2: use `rr2`/`rr8`; clear: buffer `0180`, size 8 (and `rr2 = 0180`, `rr8 = 0008` on return) |
  | 4 | Set up the receive ring |
  | 5 | With bit 4: size `rr10`; clear: size 8 (`rr10 = 0008` and `rr2 = 0188` on return). **The buffer address is `rr4` in both cases** (the default `0188` is not used) |
  | 6 | Set the UART vector |
  | 7 | With bit 6: vector `0100` = `rr2` as it is at that point (so `0188` if bit 4 is set and bit 5 clear). The bank byte `00A5` is not changed. **With bit 6 and bit 7 clear, `0100` and `00A5` are not written at all**: the vector keeps whatever it held (a cart handler installed earlier stays; the BIOS's default is not put back), and only `00B1` bit 2 is cleared |

- **Behaviour**: ring set-up empties the ring (both pointers = base) and records base and
  size (3.5). `00B1` = (`00B1` AND `FC`) OR `r0`, after bit 3 of `00B1` has been set to
  `r0` bit 3 (if bit 2), bit 4 to `r0` bit 5 (if bit 4) and bit 2 to `r0` bit 7 (if bit 6).
  `URTC` bit 4 = `r0` bit 0, bit 3 = `r0` bit 1; other `URTC` bits kept. If either enable is
  now on: **`IE0 = 08`** (the UART becomes the only `IE0` source; the cart's other `IE0`
  bits are cleared) and **`IR0 = 08`** (raises a UART request at once, clearing other
  pending `IR0` bits), so the handler runs as soon as interrupts allow.
  With neither enable bit (e.g. `r0 = 00`) the link is switched off: `URTC` bits 3-4 cleared,
  `IE0`/`IR0` not touched.
- **Out**: `r0` = the value written to `URTC` (the whole register: bits 3-4 the new enables,
  bits 0-2 the frame format kept from `3C`, so `18`, `08` or `00` after `3C` with format 0);
  it is written in every case, including `r0 = 00`. The frame bits are **not** masked off:
  after `3C` `r0 = 25` (`URTC = 04`), `3D` `r0 = 03` returns `r0 = 1C`; with `URTC = 05` and
  `r0 = 01`, `15`; with `07` and `r0 = 02`, `0F`; with `1F` and `r0 = 00`, `07` (conform,
  console BIOS, `URTC` set before the call). Bits 5-7 are kept and returned the same way
  (`E7` with `r0 = 03` gives `FF`). `rr2`, `rr8`, `rr10` as in the table;
  others preserved. Carry undefined.
- **Carts**: Fighters MegaMix (`r0 = 3F`: both rings in its own RAM, 255 bytes each);
  Monopoly and others use `r0 = 03` (enable only, keeping the default rings, then `3E`);
  `r0 = 00` to switch off. Six carts in all (Fighters MegaMix, Jeopardy!, Monopoly, Mortal
  Kombat Trilogy, Scrabble, Tiger Web Link).

#### `3E` Reset rings

Empties both rings: transmit pointers = (`00B1` bit 3 ? `[0190]` : `0180`), receive
pointers = (`00B1` bit 4 ? `[0192]` : `0188`). All registers preserved.

#### `3F` Send byte

- **In**: `r0` = byte.
- **Behaviour**: if the transmit ring is empty and `URTS` bit 1 (transmitter empty) is set,
  write `r0` to `URTT` directly. Otherwise, if the ring is full (advancing the write pointer
  would reach the read pointer) return carry set without queueing; else store `r0` at the
  write pointer and advance it, then, with interrupts disabled, if `URTS` bit 1 is set, move
  the oldest queued byte to `URTT` and advance the read pointer.
- **Out**: carry clear = sent or queued; carry set = ring full, byte dropped. `r0` = the
  input byte, except when the call queued it and then moved the oldest queued byte to `URTT`:
  then `r0` = that moved byte (the oldest one in the ring, which equals the input only if the
  ring was empty). All other registers preserved.

#### `40` Receive byte

- **Out**: if the receive ring is empty, carry set and `r0` unchanged. Otherwise `r0` = the
  oldest byte, the read pointer advances (wrapping), carry clear. Other registers preserved.
  Never waits.

#### The link lines (`P3` bits 0-3, `P3C`), `41`, `42`

The link port's handshake lines are `P3` bit 0 (the console's DTR, out), bit 1 (its RTS,
out), bit 2 (the far end's DTR, in) and bit 3 (the far end's RTS, in); the cable crosses DTR
to bit 2 and RTS to bit 3 of the other console.

- **Direction (`P3C`)**: the BIOS writes `P3C = A2` once, at reset, before its first `P3`
  write, and never writes `P3C` again: not at the init, start or exit messages, not at power
  off (`6E`) or the wake, not in the cartridge chooser, and not in any service (`3C`-`42`,
  `72`, `7A`, the key scan included). With `A2`, bit 1 makes `P3` bits 0-1 outputs and bit 3
  clear leaves bits 2-3 **inputs**: reading `P3` gives the far end's lines in bits 2-3, not
  the latch. (In the emulator's port model, `P3C` bit 3 set would make bits 2-3 read back
  the latch instead; no BIOS path does that, and no cart was seen to.)
- **What a cart reads in `P3` bits 2-3**: the far end's DTR and RTS, at every message and
  between calls. With **no cable** both lines idle high, so bits 2-3 read **1** and `42`
  returns `r0` bits 0-1 = `11`. A modem or another console drives them (a Hayes modem holds
  both low; Game.com Internet reads bit 2 to tell whether a modem answers).
- **What the BIOS writes to the `P3` latch**:
  - At reset: `P3 = 33` (DTR and RTS high, key line bit 4 high, bit 5 set, no slot selected,
    bits 2-3 of the latch 0).
  - After that, every `P3` write the BIOS makes changes only the bits it is driving: bits 6-7
    when it selects a slot (before each init, start and exit call, in the chooser, for `72`
    and around cross-slot blits), bit 4 for the key-matrix lines (the key scan, `7A`, and
    the power-off wait, where `P3` stays at `2F`: no slot, bit 4 clear), and bits 0-1 for
    `41`. The other bits are written back **as `P3` reads at that moment**, so the latch's
    bits 2-3 take whatever the far end's lines read (1 with no cable from the first slot
    selection in frame 1 on), and a cart's own DTR/RTS levels in bits 0-1 survive every BIOS
    write (Game.com Internet writes `P3` bits 0-1 itself; the key scans after it keep them).
    `3C`-`40` do not write `P3`.
  - Values a cart observes as `P3` (read, no cable): `7F` at the power-on init, the launch
    init and the start message with the cart in slot 1 (`BF` in slot 2), `6F` for a moment
    during each key scan, `2F` while powered off. Nothing resets bits 0-1 at a launch or an
    exit: they stay as the last `41` or cart write left them (`11` from reset if nothing
    wrote them).
- **For the open BIOS**: `P3C = A2` once at reset, `P3 = 33` at reset, and from then on
  change only bits 4, 6, 7 (and 0-1 in `41`) on top of the value read. Its current
  `P3 = 7F` at init is equivalent on the console and in a port model that reads bits 2-3 as
  inputs.
- **Conformance note**: an emulator that reads `P3` bits 2-3 back from the latch (the port
  model before the emulator modelled the handshake lines, such as the `gc-core` version the
  `obios` tool pins) shows the console's BIOS leaving **0** in bits 2-3 at cart time,
  because the latch keeps the `0` from the reset write when every later write carries bits
  2-3 over as read. That `0` is the old model's, not the console's: on the console, and in
  the current model, they read 1 with no cable. An open BIOS that follows the writes above
  matches under either model.

### System

Clock, banks, power, the system dialogs and pop-ups, battery stores and cross-slot drawing.
Measured with black-box probes under the console's BIOS (the build room's `conform` probe
cart) and with Lights Out, unless an entry says otherwise. "Cells" in the dialog entries are
touch cells (column, row) as in 4.2: 13 columns of about 15.4 pixels, 10 rows of 16 pixels.

#### `35` Get time, `36` Get date

- **Out**: `35`: `r0` = hours, `r1` = minutes, `r2` = seconds. `36`: `r0` = year (minus 1980),
  `r1` = month, `r2` = day. Binary values, as stored at `0124-0129` (3.3). Other registers
  preserved; carry undefined.
- Interrupts stay enabled, so a read that straddles a clock second can mix two seconds' values.
- **Timing**: 177 cycles (`36`).
- **Carts**: 2 in coverage; static calls to `35`'s stub in Indy 500, Monopoly, Resident
  Evil 2 and Wheel of Fortune 1 and 2.

#### `37` Set time

- **In**: `r0` hours, `r1` minutes, `r2` seconds.
- **Check**: each value is compared with its limit (24, 60, 60) as a **signed** byte. A value
  is rejected if it is at or above the limit and below `80` + limit; so hours `00`-`17` and
  `98`-`FF`, minutes and seconds `00`-`3B` and `BC`-`FF` are accepted.
- **Out**: accepted: `0127-0129` = `r0`-`r2`, carry clear. Rejected: nothing stored, carry
  set. All registers preserved. The clock's one-second period is not restarted, so the next
  tick can come at any time within the next second.
- **Timing**: 209 cycles accepted, 148 rejected.
- **Carts**: none seen; Williams Arcade Classics has calls to its stub.

#### `38` Set date

**Unusable: it never returns to its caller.** It checks `r1` (month) and `r2` (day) the way
`37` checks (signed: month rejected if 0 or `0D`-`8C`; day rejected if 0 or `20`-`9F`). If
both pass it stores `r0`, `r1`, `r2` as year, month, day; then, accepted or not, it returns to
an address made from the caller's `r4` and `r5` instead of to the caller (observed: the probe
cart never got control back in any case). No cart calls it. The open BIOS may give it the
working behaviour (store and return, carry clear or set as `37`), since nothing can depend on
the crash.

#### `43`, `46` Far read

The two numbers are the same service.

- **In**: `r10` = bank (an MMU value), `rr8` = address.
- **Behaviour**: if `rr8` is in `6000-7FFF`, `MMU3` is set to `r10` for the read; for any other
  address `MMU4` is set to `r10` (so `8000-9FFF` reads bank `r10`; an address outside both
  windows reads whatever is normally there, e.g. RAM). The MMU register is put back.
- **Out**: `r0` = the byte. All other registers preserved (`r1` too). Carry undefined (observed
  clear).
- **Interrupts**: not disabled; a handler that runs during the read sees the temporary mapping.
- **Timing**: 263-267 cycles.
- **Carts**: Batman and Robin (`43`), Quiz Wiz (`46`).

#### `47` Far copy

- **In**: `r10` = source bank, `rr8` = source address in `6000-7FFF` (copied through `MMU3`)
  or `8000-9FFF` (through `MMU4`), `r11` = byte count (`0` = 256), `rr2` = destination.
- **Behaviour**: copies the bytes in order. When the source address reaches the end of its
  window (`8000` or `A000`), it continues at the start of the same window with bank `r10 + 1`.
  The MMU register used is put back. The destination must not lie in the window used for the
  source. A source outside both windows is not supported (it is treated as the `MMU4` window
  and switches bank almost at once).
- **Out**: all registers preserved (`rr2`, `rr8`, `r10`, `r11` keep their input values).
  Carry undefined.
- **Interrupts**: not disabled.
- **Timing**: about 330 cycles plus 46 per byte (741 for 9 bytes, 12,115 for 256).
- **Carts**: none seen calling it.

#### `45` Map bank, `6F` Set vector (confirmed)

- `45`: `r0 = 2`, `3`, `4`: `MMU2`, `MMU3`, `MMU4` = `r2`; other `r0`: nothing. The mapping
  stays after the return (it is the one service meant to change the caller's banks). All
  registers preserved. Carts: 6 (Indy 500, Lost World, Quiz Wiz and others).
- `6F`: `r0` < 6: the word at `0100 + 2 × r0` = `rr2`; `r0` ≥ 6: nothing. The bank byte is
  not set; interrupts are not disabled (a cart changing a live vector should disable them
  itself). All registers preserved. No cart calls it.

#### `6E` Power off

Does not return.

1. If a BIOS application is active (`0168` ≠ 0; while a cart runs it is the Cartridge
   application), it gets message 2. For a cart this means its entry is called with `r2 = 2`
   as in 2.2 (entry bank in `MMU2`, its slot selected). Then `0169 = 00` and `SGC = 00`.
2. Interrupts are disabled, `00BC` is cleared, neither cart slot is selected (`P3` bits 6, 7
   and 4 clear), `P1 = P2 = FF`, and the ports are set for the off state (`P0C`, `P1C`,
   `P2C` = `55`).
3. It waits about 8 frames, then until Power is no longer held.
4. LCD off (`LCDC = 00`); `IE0`, `IR0`, `IE1`, `IR1` cleared and only the PIO interrupt (the
   Power key) enabled; the CPU stops. The tick, the clock and auto-off do not run while off.
   A wake-up without Power held goes straight back to sleep.
5. **Wake** (Power pressed): `SP = 03FF`; `IE0`/`IR0`/`IE1`/`IR1` cleared; `P0C = 00`,
   `P1C = FC`, `P2C = FF`; on-chip RAM `0080-00FF` and `0130-0197` cleared (this includes the
   interrupt bank bytes, `00A8`, `00BC`, `00BD`, the cart's `00C0-00FF`, the event queue, all
   software timers, `0168`, `0169`, the tone sequencer state, `017A-017F` and the UART rings);
   the queue pointers and UART ring bounds reset; Timer1 set back to the system tick
   (`TM1C = 81`, `TM1D = 18`, dividers reloaded); `IE1 = 50` with both requests raised;
   interrupts enabled; service `00`; carts re-detected and each present cart sent init (3);
   then the BIOS's intro and menu, as after power-on. What the cart's init sees: 2.5.
6. **Kept** through power-off: the vectors `0100-010F`, `0110-012F` (tick counter, clock,
   auto-off countdown), `0198-03FF` (including the cart's `01B0-01E7` and `0208-03BF`, the
   tick hook `01AC`), and all extended RAM.

- **In**: nothing. **Out**: none (the stack is reset at the wake).
- **Events**: the queue is emptied at the wake.
- **Timing**: message 2 at once; LCD off about 8 frames after the call, or when Power is
  released if later; the init after the wake comes in the frame Power is pressed.
- **Carts**: most carts power off through `78` (event `88`) rather than calling `6E`;
  Batman and Robin, Monopoly and Williams Arcade Classics have calls to its stub.

#### `70`-`75` Cross-slot drawing (confirmed)

- `70`: select the other slot (as `72`), run `56` with the caller's arguments, select the
  original slot again. `71`: the same around `1D`. The image is read from the other cart;
  the destination is VRAM as usual. Registers as for `56` / `1D`.
- `72`: if `P3` bit 6 is set, clear it and set bit 7 (slot 2 selected); otherwise clear bit 7
  and set bit 6 (slot 1). Registers preserved. **The caller's own code disappears with the
  slot** if it runs from cart ROM (banks `20` and up): a probe cart that called `72` never got
  control back. Only code running from RAM or from a bank of the other cart can use `72`,
  `74` and `75` directly.
- `73`: `0207 = 1` (the next `1D` or `56` reads from the other slot; 1.6). `r0` preserved.
- `74`: if `0207` ≠ 0, select the other slot (as `72`). `75`: if `0207` ≠ 0, clear it and
  select the other slot. `r1` preserved, other registers too.
- While `70`/`71` run, an interrupt handler located in cart ROM would run with the other
  slot selected.
- **Carts**: none (2.7).

#### `76` Read VRAM byte, `77` Write VRAM byte

Single-byte VRAM access through the blitter, with extended RAM `FC00-FC01` as the staging
buffer.

- **In**: `rr8` = VRAM address: below `C000` means page 0 (`A000`-based), `C000` and up page 1.
  `77` also takes `r10` = the byte to write.
- **`76`**: a DMA copies 8 pixels (2 bytes) from VRAM at `rr8` to `FC00-FC01`, then
  `r11 = [FC00]`. **Out**: `r11` = the byte; `rr12 = FC01`; others preserved.
- **`77`**: `[FC00] = r10`, then a DMA copies 8 pixels from `FC00-FC01` to VRAM at `rr8`. So
  **the next VRAM byte (`rr8 + 1`) receives whatever `FC01` holds** (for example the byte
  after a location read by the last `76`). **Out**: all registers preserved.
- Both copies go through the current `DMPL` (with the default `E4` bytes are copied
  unchanged; with another palette each 2-bit pixel is mapped). `rr8 + 1` is the next four
  pixels down the same screen column (each column is 40 bytes; 4 pixels per byte).
- **Hardware registers**: the DMA registers are left as set by the copy (`DMDX = 07`,
  `DMDY = 00`, `DMVP` = `00` or `03`, `DMC` with bit 7 clear after completion). While the DMA
  runs every interrupt except DMA is masked; `IE0`/`IE1` and the interrupt enable are
  restored after.
- **RAM**: `FC00-FC01` overwritten.
- **Timing**: about 556 cycles, DMA instant.
- **Carts**: none seen in coverage; Batman and Robin and Duke Nukem 3D have calls to `76`,
  Wheel of Fortune and Williams Arcade Classics to `77`.

**`FC00-FC1F` holds no settings and nothing persistent.** It is scratch: `76`/`77` use
`FC00-FC01`, and `56` uses `FC00` onwards (up to `FC27`) as its column buffer. Carts must not
keep data there; nothing a cart depends on is stored there across calls.

#### `78` System keys

Carts pass each event they get from `2F` to `78` so the console's system keys work in every
game (Lights Out does this for every event).

- **In**: `r0` = event code.
- **`88`** (Power, or auto-off expiry): powers off as `6E`; does not return.
- **`89`** (Sound): the **Sound pop-up** (below), unless the `79` dialog or another pop-up is
  active, in which case nothing happens. Returns when the pop-up closes, all registers
  preserved.
- **`8A`** (Pause): the **Pause pop-up** (below), only if `82` has enabled it (`00A8` bit 3)
  and no other pop-up or `79` dialog is active; otherwise nothing. Registers are not
  preserved.
- **`A8`** (auto-off warning): if `012F` ≥ 3, starts a short warning tone on tone channel 0
  (through the tone sequencer, as `48`/`49` do; the tone changes as the countdown nears 0)
  and sets `00BC` bit 4 so it is heard even while timers are frozen. `r0`-`r7` may change.
- **Any other code**: nothing; carry clear, all registers preserved.
- Carry is not meaningful for the handled codes.

**The two pop-ups** have this in common:

- Interrupts are enabled; the click (`4E`, about 4.8 frames) plays on opening.
- `00A8` bit 7 (Sound) or bit 4 (Pause) is set while it is up, so the tick counter and the
  software timers are **frozen** (3.1). The clock and auto-off keep running.
- **Screen**: the shown page is copied, darkened by one pen step (pen 0 → 1, 1 → 2, 2 and 3
  → 3), into the hidden page, and that page is shown (as `57`). The pop-up is drawn on it: a
  framed box over about x 8-184, y 40-120. The sound generators' master enable (`SGC` bit 7)
  is off while it is up.
- **Events**: the pop-up does not take the queue in order. It polls without waiting, over and
  over; each pass scans keys and touch as `2F` does (posting any new events), then:
  1. It looks through the queue for each code the pop-up handles, in a fixed priority order
     (Pause pop-up: Pause, Power, `A8`, Sound; Sound pop-up: the closing codes, then the
     "on" codes, the "mute" codes, Power, `A8`, then Sound and Pause). The first such code
     found anywhere in the queue has its **oldest** entry removed (the rest stay in order,
     as in 4.1) and is acted on: Power powers off, `A8` plays the warning tone, Sound/Pause
     where ignored are just removed. Then the next pass.
  2. If no handled code is queued, it removes the **oldest queued entry of each code
     `01`-`8F`** (at most one per code per pass), then the next pass.

  So every key and touch event (`01`-`8F`, including ones a cart posted with those codes)
  that is queued when the pop-up opens or arrives while it is up is gone within a few passes,
  and a cart's queued presses are lost. Events with code `00` or `90` and above (timer
  `90`-`96` events queued before opening, `A0`, link `A5`, and anything a cart posted there)
  are **never** removed: they stay queued, in order, and the cart gets them after the pop-up
  closes. A handled code already queued when the pop-up opens (a second Pause, say) acts at
  once. The pass that takes the closing code removes nothing else: whatever else is queued
  at that moment (a Power, or key events from that pass's scan not yet purged) is left in the
  queue for the cart.
- **On closing**: the click again, then the original page is shown again (as `57`), and
  `0179`, `009C`, `0093`, `009E`, `00BD`, `SGC`, `009D` (with bit 6 cleared) and `00A8` are put
  back. `0087-008A` are **not** put back: they keep the 8 × 16 metrics of font mode 1 that the
  pop-up used, while `009E` again holds the cart's mode. **The hidden page now holds the
  darkened copy and the box**: a cart that draws on the hidden page must redraw it.

The **Sound pop-up** shows a title meaning "sound" (text row 3), two choices meaning "on"
(column 8) and "mute" (column 16) on row 4, and a confirm label meaning "enter" on row 6, in
8 × 16 cells, the same positions as the `79` dialog's. The current setting is shown in
inverse video (no blinking) and redrawn at once when it changes. Left or cell (4,4) selects
"on"; Right or cells (8,4), (9,4) select "mute" (each with the click); A or cells (5,6)-(7,6)
close it; Sound and Pause are ignored. The choice is kept in `00BC` bit 5 (1 = mute) and
honoured by the tone services (`49`) until the next reset or wake. On closing, `SGC` bit 7 is
set if the choice is "on" and any generator is enabled, else cleared.

The **Pause pop-up** shows a two-line message meaning "press Pause to continue" (text rows 4
and 5). Only Pause (`8A`) closes it.

- **Timing**: opening about 5 frames (the click) plus the copy; closing about 5 frames.
- **Carts**: 20 of the 24 cart images call `78`'s stub; 3 carts called it in the coverage
  runs (Lights Out with every event).

#### `79` Exit dialog

Asks the player whether to exit the game, with two choices. A message-driven service: `r2`
selects the step.

**`r2 = 0`, draw:**

- Sets `00BC` bit 7 (dialog active: `78`'s Sound and Pause pop-ups are suppressed until the
  dialog ends).
- Shows page 0 (as `55`), sets `0206 = 0`, and draws on page 0: text ink 0 (as `2D` with
  `r8 = 0`), transparency on (as `2C` with `r8 = 0`), font mode 1 (as `18` with `r8 = 1`,
  8 × 16 cells).
- Clears the rectangle x 8-183, y 40-119 and draws a frame round it; writes the question on
  text row 3 from column 2 (y 48); the two choices, "yes" at column 8 and "no" at column 16,
  on row 4 (y 64); a confirm label meaning "enter" at column 10 of row 6 (y 96).
- Selects "yes" and starts a software timer (as `31`) of 10 counts (0.49 s) for the blink;
  its number is kept in the low 4 bits of `0179` (the selection in bit 5: set = "yes", and
  the blink phase in bit 4).
- **Out**: `r0 = 0`. `r1`-`r5` and `r8`-`r15` changed, `r6`, `r7` preserved. Carry undefined.
- **Timing**: about 37,000 cycles (0.4 frame), DMA instant.

**`r2 = 1`, run** (call after `r2 = 0`): a loop that takes events with `2F` (in either input
mode) and handles them:

- Every event is first passed to `78`: Power powers off, `A8` plays the warning tone; Sound
  and Pause do nothing (the dialog is active).
- **The system codes are not consumed**: after `78`, `89`, `8A` and `A8` are passed back like
  any other event (below), carry set and `r0` = the code. `r1` = the parameter for `89` and
  `8A`; for `A8`, `r1 = 01` if the tone was started (`012F` ≥ 3, the usual case), else the
  parameter. **`88` never comes back**: `78` powers off (as `6E`) whatever the auto-off
  setting; `7D` only stops the countdown from posting `88`, and a Power press still posts it.
- Left, or a touch on cells (4,4) or (5,4): select "yes". Right, or cells (8,4) or (9,4):
  select "no". Each plays the click (about 4.8 frames). The highlight moves at the next blink.
- The blink timer's event: toggles the blink phase, redraws the two choices (the selected one
  in inverse video during alternate phases, starting with the normal phase) and restarts the
  timer.
- **Any other timer event (`90`-`9F`) is discarded**: a cart's timers that expire during the
  dialog lose their events.
- A, or a touch on cells (5,6), (6,6) or (7,6) (the confirm label): stops the blink timer,
  plays the click, clears `00BC` bit 7, and returns **`r0 = 0` if "yes" was selected, `1` if
  "no"**, carry clear.
- Any other event: returned at once with **carry set, `r0` = code, `r1` = parameter**. The
  dialog stays as it is (drawn, blink timer running, `00BC` bit 7 set); the caller handles
  the event and calls `79` with `r2 = 1` again. Lights Out does this.
- **Out**: `r0` and carry as above. The other registers depend on what happened during the
  call (measured, console BIOS, probes `79`/`81` with all registers recorded):
  - **`r1`**: the parameter when an event is passed back. After an answer it is not
    meaningful (`0A` in the probes).
  - **`r2`, `r3`**: preserved, unless the selection blinked (the choices were redrawn) during
    this call: then `r2` = the choices' text row (`04` for `79`, `06` for `81`); `r3` still
    preserved.
  - **`r4`-`r7`**: if the event was already queued and no key or touch was held, all four
    are preserved. If the event came from a held key or touch, `r6 = 00`, `r7` = the key's
    line within its scan column (A gives `07`, B gives `08`), and `r4`, `r5` = that line's
    reading (B: `r4 = FF`, `r5 = 7F`). After an answer `r4 = 1F`.
  - If an `A8` event (the Sound pop-up's tone) was taken during the call, `r1`-`r7` are
    changed, and `r6`, `r7` do not follow the rule above.
  - **`r8`-`r15`**: preserved, unless the selection blinked during this call: then
    `r8 = 10`, `r9` = the choices' row, `r12`-`r15` changed; `r10`, `r11` still preserved.
  - So with a key held from the start (no blink before it): A on either choice returns
    `r2`, `r3`, `r8`-`r15` preserved, `r4 = 1F`, `r6 = 00`, `r7 = 07`; B passed back returns
    `r1 = 00`, `r2`, `r3`, `r8`-`r15` preserved, `r4 = FF`, `r5 = 7F`, `r6 = 00`, `r7 = 08`.
    An event already queued with no key held comes back with `r2`-`r15` all preserved.
- **Timing**: the answer returns about 5 frames after the confirming key or touch is scanned
  (the click).

**`r2` = anything else, close**: stops the blink timer (removing its queued event) and returns
`r0 = 0`. It does **not** clear `00BC` bit 7 (pop-ups stay suppressed until a later `79`
answer clears it) and does not erase the dialog. `r1` changed (the stopped timer's remaining
count, low byte); `r2`-`r15` preserved.

**Afterwards** the dialog stays drawn on page 0 until the cart redraws (Lights Out redraws its
title screen after "no" and returns to the BIOS after "yes"). Left changed: font mode 1
(`009E = 01` and its metrics), ink 0, `0093` bit 0 set, page 0 shown (`0094 = 0`,
`0206 = 0`), the text cursor and colours (`0080-0081`, `009A-009B`), `0179`.

- **Carts**: Lights Out (on Menu) in the coverage runs; 19 cart images call its stub.

#### `81` Yes/no choice

The choice part of `79`, for a cart that draws its own question. `r2` selects the step.

- **`r2 = 0`** (or 3 and up), draw: selects "yes", writes the confirm label at column 10 of
  text row 8 and the choices "yes" (column 8) and "no" (column 16) on row 6, and starts the
  blink timer, as `79`. It draws no box or question and changes neither the page, the font
  mode, the ink nor `00BC` bit 7: the text goes where the cart's current text settings put
  it (with 8 × 16 cells: y 96 and y 128). Out: `r0 = 0`; registers as `79`.
- **`r2 = 1`**, run: as `79`'s run, with the touch areas two rows lower: "yes" cells (4,6)
  and (5,6), "no" cells (8,6) and (9,6), confirm cells (5,8), (6,8), (7,8) (they match the
  text only in 8 × 16 cells). Left / Right / A as in `79`. Because `00BC` bit 7 is not set,
  `78` can open the Sound and Pause pop-ups over it. Results as `79`: `r0 = 0` "yes", `1` "no",
  carry clear; other events back with carry set. Registers after the call as `79`'s run
  (the same values in the probes); a Sound or Pause pop-up opened during the call may also
  change `r0`-`r7` (see `78`).
  **System codes**: unlike `79`'s run, `81`'s does not always pass these back as themselves:
  - `88`: never comes back (as `79`).
  - `89`: passed back, carry set, `r0 = 89`, whether or not the Sound pop-up opened (the
    pop-up preserves every register).
  - `8A`: if the Pause pop-up did not open (`82` off, or `00BC` bit 7 still set by an
    unfinished `79`), passed back as `8A`. If it opened, the call comes back after the pop-up
    closes with **carry set, `r0 = 00`, `r1 = 00`** when no sound was on (measured under
    Lights Out). With sound on when the pop-up opened, `r0` may be another value; if that
    value is `85`, `86`, `8B` or `90`-`9F`, the run acts on it as that code instead of
    returning.
  - `A8`: if the tone was started (`012F` ≥ 3, the usual case), the call comes back with
    **carry set, `r0 = 00`, `r1 = 01`**; with `012F` < 3, passed back as `A8`.
  - No cart is known to reach these cases (no coverage run reached `81`); a carry-set `r0 = 00`
    is not an event code, so returning the real code instead, as the open BIOS does, is
    compatible with the carts seen.
- **`r2 = 2`**: returns `r0 = 0` and nothing else (`r1`-`r15` preserved); the blink timer is **not** stopped, so its
  event (`90`+*n*) reaches the cart's queue when it expires.
- Not observed black-box (no coverage run reached it); this entry is from reading only.
- **Carts**: one in coverage; Batman and Robin and Quiz Wiz have calls to its stub.

#### `7A` Select key lines

- **In**: `r1:r0` = a 16-bit line mask *M* (`r1` high).
- **Behaviour**: drives the key-matrix select lines, active low: `P1` = NOT (low byte of
  *M* × 4), `P2` = NOT (high byte of *M* × 4), and `P3` bit 4 = NOT (bit 14 of *M*, that is
  `r1` bit 6). Bits 14 and 15 of *M* do not reach `P1`/`P2`. It reads nothing and posts
  nothing; `7B` then reads the selected lines. Which button is on which line is a hardware
  fact (the emulator's technical reference).
- **Out**: all registers preserved. Carry undefined.
- **Timing**: 273 cycles.
- The key scan in `2F` leaves the lines deselected (`P1 = P2 = FF`, `P3` bit 4 set); a cart
  that selects lines with `7A` and then calls `2F` gets its selection overwritten.
- **Carts**: 6 in coverage, with `7B` (CastleVania, Centipede, Fighters MegaMix, Resident
  Evil 2, Scrabble and others).

#### `7E` Call application

- **In**: `r2` = message. Calls the active BIOS application (`0168`) with that message, the
  way the shell does (2.2); for `0168` = 0 or above 7 it returns `r0 = 0` at once.
- While a cart runs, `0168 = 4`, the Cartridge application. It then calls the **cart
  itself**: message 3 re-detects the carts and sends init to each (re-entering the caller's
  init handler), then returns `r0 = 0`; message 0 re-detects, sends init, plays the
  cartridge-start screen and jumps to the cart's start; messages 1 and 2 call the cart's entry
  with that message.
- No cart calls it. The open BIOS may implement it as above or as returning `r0 = 0`.

#### `80` Big save slot

A second battery store, separate from the ten `4C` records: **two slots of 512 bytes**, slot A
at `F800-F9FF` and slot B at `FA00-FBFF`. In each slot, byte `+0` is the owner's id byte (the
one the service compares), byte `+1` a second id byte, and `+2` to `+1FF` (510 bytes) the
data. The BIOS never writes the store; the cart writes the id bytes and the data itself.

- **In**: `r0` = id byte (carts pass their id word in `rr0`; only `r0` is compared).
- **Found**: if `[F800] = r0`: `rr0 = F802`, carry clear. Else if `[FA00] = r0`: `rr0 = FA02`,
  carry clear.
- **Not found**: carry set and `rr0` = the data address of the slot to use (`F802` or
  `FA02`), chosen from the two `+1` bytes *a* = `[F801]` and *b* = `[FA01]`: *a* = *b* = `00`:
  A; *a* = `FF`, *b* = `00`: A; *a* = `00`, *b* = `FF`: B; otherwise A if *b* ≥ *a*, else B.
  Nothing is written.
- **Out**: `rr0`, carry; `r2`-`r15` preserved.
- **Timing**: 254-270 cycles found, 317-352 not found.
- **Carts**: Indy 500 (in coverage): passes `rr0 = 1152`; when carry is set it writes the
  word `1152` at `rr0 - 2` (bytes `+0-1`) and then its data. Tiger Casino and Williams Arcade
  Classics also call it.

#### `82`, `83` Pause pop-up on / off

`82` sets `00A8` bit 3, `83` clears it. While it is set, `78` shows the Pause pop-up for event
`8A`. Nothing else uses the bit. All registers preserved; a few cycles. Carts: 4-15 (Lights
Out sets it, so Pause works in it).

---

## 7. Questions

(None yet. The build room adds questions here; the spec room answers them in the entries
above and removes them.)

- **Text, direct reads of the text state**: whether any cart reads `0087-008A`, `009C`,
  `009E`, `0200` or `01E8-01FF` directly (not through services). Not checked; the static scan
  of 1.6 counts `0200` in 6 carts, which may be false matches.
- **Text, mode-1 glyph meanings**: a few mode-1 cells (`0E`, `0F`, `DB`-`DF`, `B6`-`B9`) are
  named by eye; confirm if a cart is found printing them.
- **Sound, real-hardware rates**: the sample rate (8,013 Hz), the `84` stream rate (232.5 Hz)
  and the link baud rates come from the emulator's 5 MHz peripheral-clock model, which was
  fitted to recordings of music, not measured for these. Rate indices 4, 6 and 7 of `3C` look
  unusably slow under that model; confirm on hardware if a cart is found using them.
- **Sound, `84` with an odd frame address**: the open BIOS copies each frame to the wave RAM
  by words to keep to the step timing. Whether `84` plays correctly when `rr2` is odd (every
  frame then starts at an odd address) is not known; the emulator reads words byte by byte at
  any address. No cart is known to call `84`.
- **Link, `41` writing both lines**: does `41` change DTR and RTS (`P3` bits 0-1) in one
  write, or one after the other? The open BIOS sets DTR, then RTS, a few cycles apart, to keep
  the call's cost near the console's 156 cycles; a single masked write costs about 180 here.
  It matters only to a far end that samples both lines on one edge.
- **Sound, `84` call cost**: the `84` entry gives the call as about 540 cycles (gate
  included), but the `84` probe (`probes/84.toml`, timed from the probe cart's `call` to its
  return, through the same gate as every other probe) measures 354 under the console's BIOS.
  Which figure should the open BIOS keep to, and what does the 540 count?
- **Sound, kernel samples reached other than through `33`**: carts were searched for kernel
  sample addresses passed to `33` (call sites with constant arguments, plus coverage runs of
  launch and a few minutes of scripted play). A cart that loads `r1:rr2` from a table deep in
  play, or maps a kernel sample bank itself, would not have been found. Deeper play of the
  sample-heavy carts (Fighters MegaMix, Resident Evil 2, Tiger Casino, Mortal Kombat Trilogy)
  with a watch on `33` would close this.
- **System, February on real hardware**: under the emulator February always rolls over after
  day 27 (3.3). In non-leap years the Tiger BIOS's month length depends on processor state it
  never initialises, so real consoles may differ. Only a hardware test can tell; no cart is
  known to depend on it.
- **System, `81`**: no coverage run reached a call, so its entry is from reading only. A run
  of Batman and Robin or Quiz Wiz to the screen that uses it would confirm the layout and the
  `r2 = 2` behaviour.
- **System, power-off during a sample**: not tested. The wake does not restore the Timer1
  vector, so if `6E` is reached while the BIOS sample player owns Timer1 the state after the
  wake is unknown. Carts reach `6E` through `78` from their event loop, normally with no
  sample playing.
- **System, `76`/`77` on hardware**: the DMA time of the 8-pixel copies is not measured, and
  whether real hardware applies `DMPL` to VRAM ↔ extended-RAM copies as the emulator does is
  not confirmed.
- **Graphics, extended RAM as a DMA surface on hardware**: the Graphics entries assume what
  the emulator models (64 bytes per line, line 0 at `E000`, addresses wrapping at 8 KiB, so
  line `F0` is `FC00`). This decides where `56` leaves its last column and what `62`/`63`
  overwrite. Carts are not known to depend on either; a hardware test would settle it.
- **Graphics, overlapping copies**: the copy order stated for `20`/`5C` (source columns in
  order, each top to bottom) is the emulator's; whether hardware does the same for an
  overlapping rectangle is not confirmed. No cart was seen copying overlapping rectangles.
- **System, `6E` wake on hardware**: the entry has the CPU stopped with only the PIO
  interrupt enabled. Does Power raise the PIO request on hardware, and how is it read with
  `P0C`-`P2C = 55`? The emulator never raises PIO, so the open BIOS polls `P0` bit 0 (with
  `P1 = P2 = FF`) instead of stopping. Also: after the wake, does the BIOS wait for Power to
  be released before its menu takes keys? The open BIOS waits (its menu auto-repeats keys,
  and a held Power would power off again).
- **Link, idle level of `P3` bits 2-3 on hardware**: section 6, "The link lines", has them
  read 1 with no cable, following the emulator's port model (taken from a hardware core with
  link play confirmed), not a measurement on a real console. A real console with nothing in
  the link port, running `42`, would confirm it.
- **Battery RAM, the cold-start store check, remaining** (spec room, 2026-12-16; the build
  room's "what to implement" and the earlier "clearing the high scores" are answered in 1.7,
  "The store check at a cold start"): still open are how a real console's extended RAM looks
  after the backup battery is removed (all `00`, all `FF`, or noise: each fails the check, so
  the result is the same reformat), when a real console does a cold start (battery change,
  reset) rather than a `6E` wake, whether the wake really skips the check on hardware (from
  reading only; the emulator does not wake), and whether any cart reads `00BC` bit 0 (a byte
  scan of the dumps for bit tests on `00BC` gives too many false matches to tell).
- **`00BC` bit 0 after a kept store, at the launch** (build room, 2026-12-16): answered
  (spec room, 2026-12-23) in 1.7, "`00BC` bit 0", with 2.4 and 2.5 updated: bit 0 stays clear
  at the launch init and at the start message after a kept store; nothing sets it there. The
  open BIOS matches (build room, 2026-12-23), checked by two `obios cold` cases. `conform`
  probes start from blank extended RAM, so a black-box comparison with the console would need
  `conform` to start a probe run with extended RAM prepared.
- **The prompt and a key held from power-on** (build room, 2026-12-16): does the console's keep-or-clear prompt act on A or B held from power-on (before any release)? Build note: ours waits for a scan that finds no key pressed, then acts only on a new press, so a held key is not a choice.
- **Events, a post into a full queue** (build room): probe `2f-wrap` (a key scan posting with
  15 events waiting) shows the console writing the event code into the unused entry at the
  write pointer (`014E`, or `014A` with the queue wrapped) while the post still fails and
  neither pointer moves (now stated in 4.1 for the scan). Still open: is the parameter byte
  written too (the probe's key events have parameter 0 over a zeroed entry, so it cannot
  tell), do the other paths (`22FA` called directly, timers, `A0`, `A5`) do the same, and does
  any cart read that entry? A spec-room run on 2026-12-11 could not reach the kernel (the
  session's disassembly and notes reads were refused by the permission system), so this is
  from the recorded probe only. A probe calling `22FA` directly with a non-zero parameter
  into a full queue would settle the first two parts as a black box.
  Build-room follow-up (black box, same day): with a marker `77 77` in the unused entry, the
  scan's failed post overwrites both bytes with `8B 00` (`2f-wrap`, last case), and a timer
  expiring into a full queue writes `91 00` there (`32-fullq`; its control case posts `91 00`
  normally). So for the scan and timers both bytes are written at the write pointer and
  neither pointer moves. Still open: `22FA` called directly, `A0`, `A5`, whether the timer
  retries (and rewrites) at later ticks, and whether any cart reads the entry.
  The open BIOS (build room, 2026-12-11) posts every event through one routine, so `22FA`,
  `A0` and `A5` now behave as the scan and timers do: code and parameter written at the
  write pointer, neither pointer moved, carry set. That is our choice, not a finding about
  the console's other paths; this question stays open for them.
- **Launch, step result 1** (build room, 2026-12-11): 2.2 says that when a cart returns
  `r0 = 1` from message 1 "the BIOS handles the event code in `r1` as a menu event (it may
  start a BIOS application), then calls again with 1". Which codes in `r1` do what (Power?
  Menu? a touch?), does the cart get message 2 first when an application starts, and does the
  BIOS return to the step loop afterwards? Does any cart return 1? The open BIOS ignores
  `r1` and calls again with 1 until this is answered.
- **Sound, the sample player's cost per interrupt, remaining cases** (build room, 2026-12-11;
  mostly answered 2026-12-11 in section 6 "The BIOS sample player", timing and lost
  requests): still not measured are the output/decode interrupt that crosses an 8 KiB bank,
  the two start-up codes and the last code (stop and `A0`); the 4th tick with `00BD` bit 5 or
  6 set; a tick with the tick hook on; a tick skipped by `00A8` bit 4 or 7; and a timer
  post into a full queue.
- **System, `78` pop-ups: the length of one polling pass** (build room, 2026-12-11): `78`
  "The two pop-ups" gives what each pass does but not its cost in cycles, and a recorded run
  showed the console making one dropping pass before the first key scan where the open BIOS
  makes two (its passes are slower). The `78*` probes' totals match within 1% (the time is
  set by the click and the scan, not the passes), so they cannot measure it. How many cycles
  does one pass take on the console, with nothing queued and with a key event to drop? The
  open BIOS's passes are not padded until this is known.
- **Gate, the exact edges of the dispatch window** (spec room, 2026-12-16): 1.1 "The gate is
  not re-entrant" now answers the 2026-12-12 question (the window exists under the console's
  BIOS; the interrupted call runs the handler's service). Its cycle edges (about 36-62 cycles
  after the gate's entry, service start about 77) come from one traced hijack and the gate's
  normal pass, not a sweep. The black-box probe that would pin them: a cart whose Timer1
  handler re-enables interrupts and calls `52`, the foreground calling a service with a
  different visible effect, the timer request swept one cycle step at a time over the first
  ~90 cycles after the stub's jump, recording which service the foreground call ran.
