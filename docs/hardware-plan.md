# Running the open BIOS on a real console: a plan

A moonshot, written down so that if we ever want to try it we know what it takes. Nothing here
has been tried yet. Where something is a guess rather than a fact from our docs, it says so.

## The short answer

- **No like-for-like part is needed.** The BIOS a cart talks to lives in an ordinary 256 KiB
  read-only chip on the console's board. Any 5-volt (or 3-volt, if the board turns out to run at
  that) parallel flash or EPROM of at least that size can stand in for it, wired to the same
  pins, usually on a small adapter board. The console's CPU runs at 5.5 MHz, so any modern part
  is fast enough.
- **Only half of the BIOS can be swapped, and that is enough.** There are two pieces, and one of
  them is inside the CPU itself. Our kernel was built to work with the console's own copy of
  that piece (below), so the CPU stays as it is.
- **The unknowns are physical**: which chip it is, its package and pinout, and the board's
  voltage. One opened console answers all three.

## The two pieces of the BIOS

| Piece | Where | Size | Can we replace it? |
|---|---|---|---|
| Internal BIOS | Inside the CPU (Sharp SM8521), at CPU `1000-1FFF` | 4 KiB | **No.** It is part of the processor's silicon |
| Kernel | A separate ROM chip on the board, banked in 8 KiB windows | 256 KiB | **Yes**: this is the chip to replace |

The open BIOS builds both (`out/bios/open-internal.bin` and `open-kernel.bin`). The internal
one is only for emulators. On a real console the CPU's own internal BIOS runs at power-on,
checks the kernel chip and jumps into it. `docs/bios-spec.md` section 1.8 lists exactly what it
checks. Our kernel already passes: it carries the bytes it looks for (a string the console's
internal BIOS requires, never displayed) and the checksum it wants, and it puts its interrupt
entry points where the internal BIOS sends them. So, on paper, **`open-kernel.bin` on its own,
in place of the kernel chip, is a working console.**

## What to find out first

### 1. In the emulator (no hardware needed)

Run our kernel with the console's own internal BIOS, the exact pairing a modified console would
have. The emulator can do this with a ROM folder holding the console's internal BIOS file and
our `open-kernel.bin`. It runs the console's code as a black box (allowed by CLAUDE.md; nothing
is opened as data), but it needs the user's go-ahead, as it puts one of the console's dump files
in a scratch folder.

Done when: the menu comes up and the smoke run (`tools/carts.sh smoke` with that folder) matches
the open BIOS's baseline. Any difference is something our own internal image does that the
console's doesn't, and it must be fixed in the kernel before any chip is burned.

**Done (2026-12-17, with the user's go-ahead).** `INTERNAL_IMAGE=FILE tools/carts.sh ...` runs
our kernel with another internal BIOS; the file is copied only into the run's own folder, which
is removed at the end. With the console's internal BIOS our kernel boots, the menu comes up and
every cart launches. Two timing differences showed up, both in what our internal image did, and
were measured from outside (a breakpoint at the kernel's entry points, the console's code never
traced):

- The console's internal BIOS enters the kernel at `2054` 484 cycles after reset; ours took 52.
- Its Timer1 interrupt reaches the kernel's handler 6 cycles later than a vector straight to the
  entry point does: the cost of one jump. With a jump stub for every source in ours, the UART's
  first interrupt (the Terminal dialling the emulator's modem) reaches our handler on the same
  cycle under both, and the clock's every second gives the same smoke rows, so the console's
  routes those through one too. The others (Timer0, PIO, External, LCD, WDT, NMI) take no
  interrupts in these runs and are assumed to match.

Our internal image now does both (`bios/internal.s`), and the kernel pads that had absorbed the
old shortcuts came out or down: Timer1's 6-cycle pad (`bios/vectors.s`, which stood in for the
jump) and the reformat's wait (`STORE_WAIT`, by 432). With that, the two pairings run cycle for
cycle the same, and the smoke run gives the same rows under either internal BIOS. So the
emulator's usual pairing is now the hardware's, and every timing measurement made with it holds
for a console with only its kernel chip replaced. One consequence: the console's recorded `3d`
costs include its jump, so our UART-enable path is about 46 cycles slower than the console's
(the probe's cases that enable the UART), not the 40 it seemed with our old straight vectors.

### 2. On one console (a screwdriver and a camera)

Open a console (a spare, ideally: the work below risks it) and record:

- **The kernel chip**: the printed part number, the package (DIP, SOP or TSOP; how many pins)
  and where it sits. Our guess is a mask ROM, made for the console, in a surface-mount package.
  Mask ROMs often use a pinout of their own rather than the standard EPROM one, which decides
  whether a replacement drops straight in or needs an adapter.
- **The supply voltage at that chip** (a multimeter across its power and ground pins with the
  console on). This picks a 5 V or a 3 V replacement.
- **The battery-backed RAM** and its backup battery: opening the console or unplugging power can
  lose saves and settings, so note how it is wired before touching anything near it.
- Photos of both sides of the board, for the adapter design.

Done when: the chip, package, pinout and voltage are known.

## Choosing the replacement

| Option | For | Against |
|---|---|---|
| **Flash on an adapter** (for example a 2 or 4 Mbit 5 V parallel flash such as the SST39SF family, or its 3 V cousin) | Cheap, reprogrammable many times with a common USB programmer, easy to get | Needs an adapter board if the pinout differs; its write-enable pin must be tied off so the console can't write to it |
| **UV EPROM** (27C020 and similar) | The classic choice; pinout close to many mask ROMs | Needs a UV eraser to reprogram; DIP size may not fit the space |
| **An exact equivalent of the original part** | Drops straight in | Mask ROMs can't be bought blank; there is no such thing for sale |

Flash on an adapter is the likely winner. A **4 Mbit** part holds two 256 KiB images: with its
top address line on a small switch, the console can boot either the open BIOS or the
original, which makes the whole thing reversible and good for side-by-side tests on hardware.
(The original image would be the owner's own backup of their own chip, made with the
programmer and kept outside this repo: this repo never handles the console's code.)

## The steps

1. **Emulator pairing** (above): our kernel with the console's internal BIOS. Fix anything that
   differs.
2. **Survey** one console (above).
3. **Back up** the original kernel chip: desolder it (or clip onto it) and read it with a
   programmer. Keep the file and the chip safe, outside the repo.
4. **Adapter**: a small board with the flash on one side and the original chip's footprint on
   the other. If the pinouts match, only a socket is needed.
5. **Program and boot**: write `open-kernel.bin` (or both images, for a switch), fit it, power on.
   First success: our menu on a real screen.
6. **Test on hardware**, the things the emulator can't settle (most are already listed as open in
   `docs/plan.md` and section 7 of `docs/bios-spec.md`):
   - every cart in the smoke list launches and plays;
   - the link port (the test screen's loopback, a link cable game, a modem);
   - timing: whether games run at the same pace as on the original BIOS (the switch makes this a
     direct comparison);
   - the battery store: the cold-start check, saves kept across power-offs, the clock;
   - sound, the touch screen and key click.
7. **Write it up**: a guide with photos, the adapter's design files and the parts list, so
   others can do it.

## Risks

- **Damaging a console.** They are no longer made. Practise desoldering on something else, and
  use a spare console.
- **Losing saves.** Battery RAM may clear when the console is opened or loses power.
- **The emulator isn't the hardware.** Our timing is matched to the emulator, which is matched
  to the console's BIOS running in it. The real console may differ in places nobody has measured;
  the switch-between-BIOSes build is the way to find out.
- **Unknown checks.** If the internal BIOS or a cart checks something about the kernel chip that
  the emulator doesn't model, step 1 won't catch it; only step 5 will.

## What it doesn't need

- No change to the CPU or the cartridges.
- No change to the open BIOS itself: it has no emulator-only hooks (`docs/plan.md`, section 6),
  so the same `open-kernel.bin` the emulator runs is what goes on the chip.
