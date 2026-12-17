# Testing the open BIOS

Everything here runs from this repo. The emulator core (`gc-core`) and the studio's assembler
(`gc-asm`, `gc-pack`) come in as pinned git dependencies (`Cargo.toml`), so nothing is built
or changed in the other repos.

## Build

The README's [Building](../README.md#building) section has what you need and what each output
file is. In short:

```sh
cargo build --release
./target/release/obios build        # out/bios/open-internal.bin, open-kernel.bin, bios.sym
```

The source is `bios/main.s` and the files it includes, one per group: `internal.s` (vectors,
stubs, reset), `gate.s` (the fixed entry points `20F1`, `2142`, `22FA` and the dispatcher),
`table.s` (one word per service, `00`-`89`), `boot.s`, `shell.s`, `irq.s`, `events.s`, and the
service groups. A service is a plain subroutine: the dispatcher restores the caller's `rr6`
and returns to the cart. Service code outside kernel bank 2 lives in banks 5-8 and runs at
MMU2 through a `far2` stub (`gate.s`); bank 3 holds the BIOS's own screens.

## One test round

```sh
bash tools/test.sh [--scenarios | --full] [--smoke] [--all] [PROBE...]
```

Builds, then runs `conform` and `check` (the named probes, or all of them) and reports the
cycles. It prints one line per stage when everything passes, and only the failing lines (at
most 30 per stage) when something fails. Each stage's full output is in `target/test/`,
overwritten by the next run. With probes named, the cycle report lists those probes' cases
that differ from the console at all. With none named, it gives only the count of cases off by
more than 10%. The cycle report never fails the run. Without other options a round takes a
second or two. Prefer it to running the commands below one by one: its output is short.

| Option | Adds | About |
|---|---|---|
| `--scenarios` | the quick scenarios: those not marked `slow = true` | 15 s |
| `--full` | every scenario but the release-only ones | 55 s |
| `--smoke` | the smoke baseline | 20 s |
| `--all` | `--full` and `--smoke`: the round before a commit | 95 s |
| `--release` | `--all` and the release-only scenarios: the round before a release | 110 s |

GitHub Actions (`.github/workflows/ci.yml`) runs the build, `conform` and `check` on every push
to `main` and every pull request: they need no dumps or carts. It reads the studio's private
repo (for `gc-asm` and `gc-pack`) through a read-only deploy key, the `STUDIO_DEPLOY_KEY`
secret.

Scenarios and smoke run at the same time, and `carts.sh scenarios` runs its folders at the
same time. Each already runs one cart per core, so the slowest scenario sets how long a round
takes. The longest runs live in `tests/scenarios/release/` and run only with `--release`:
`sonic-jam-infinite-lives` (34,200 frames, about 75 s) on its own would set the pace of every
`--all`.

## Conformance probes

A probe calls one service with a list of argument sets and records what a cart can see
afterwards. The console's BIOS is used only as a black box: the probe cart calls it through
the gate, exactly as a cart does.

| File | What |
|---|---|
| `probes/probe.s` | The probe cart. It waits for the host, loads r0-r15, calls the service, and stops at `post` |
| `probes/NAME.toml` | A probe: the service, the cases (registers, setup calls, RAM to write first, buttons, frames and cycles to run first) and what to compare |
| `conformance/NAME.toml` | The results under the console's BIOS, cleaned |

```sh
./target/release/obios record NAME     # under the console's BIOS (its dumps, found as gc-cli finds them)
./target/release/obios conform [--cycles PCT] [NAME]  # under ours, compared with conformance/; exit 1 on a difference
./target/release/obios show NAME       # ours, printed
```

`obios` boots the BIOS with the probe cart once per run and starts every probe from that
state, running the probes in parallel (one thread per core; `OBIOS_JOBS=N` sets how many).
The output is in the same order either way. For the open BIOS the booted state is also kept in
`target/obios-boot.state`. It is used again only for the same BIOS images, the same probe cart
and the same build of `obios`; otherwise the BIOS is booted again. The console BIOS's state is
never written to disk. `conform --cycles PCT` also prints the cycle report (`obios cycles`
below) from the same run, after the pass/fail summary, without changing the exit status.

Each case starts from the same machine state: the probe cart running, the cart's RAM
(`E100-F7FF`) cleared, the save records (`FC60-FEDF`) all `FF`, VRAM cleared, and registers the
case doesn't set holding `A0`-`AF`, so a clobbered one shows. The results hold:

- r0-r15, carry, zero, PS0, SP and MMU1-4 after the call, and whether it returned;
- the hardware registers it changed (not the ones that move on their own);
- the cart RAM and save records it changed, and any kernel RAM the probe's `watch` names (only
  ranges the spec gives as cart-facing); `watch_regfile` does the same for register-file bytes
  (`"38-40"`, the sample player's bank `38`), listed as `R038` and so on, which a case's `ram`
  can also write;
- for VRAM, how many bytes changed, the area per page, and a CRC of the changed bytes. Never
  the bytes themselves, which could be the console's art;
- the call's length in machine cycles (compared only when the probe sets `cycles_within`).

A probe's `vram = "shape"` compares only where VRAM changed (text drawn in our font), and
`ignore_regs` leaves out registers the spec says are undefined after the call.

A case can make earlier calls first with `setup` (a list of `{ service, regs }`, with an
optional `ram` written just before that call and `timeout_frames`, default 300; each made
through the gate after the memory is cleared and before the case's `ram` is written), for state another service leaves: `2f-race` loads and
starts the probe cart's long sample (`33` with `r1:rr2 = 05:0000`, then `34` mode 1; its codes are all `FF`). Its state
then differs from the common start by whatever the setup calls left. `cycles_before` (at most
1,000,000) runs that many cycles after `frames_before`, while the probe waits, to move the
call's start against the tick; the probe's wait loop makes the steps 29 cycles. It counts from
the end of the setup calls, whose length differs between the BIOSes, so the same value is not
the same point against the tick under both. The probe cart also holds four short samples of
one repeated code each (`00`, `11`, `EE`, `FF`; `probes/probe.s`) for `2f-player-cost`.

`frames_before` runs to the BIOS's own next vblank. Each BIOS's booted state sits at a
different point in the frame (after `setup` calls, the next vblank comes about 52,000 cycles
later under ours than under the console's BIOS), so anything that keeps running meanwhile, a
sample for one, has got further under one BIOS than the other. Use `cycles_before` to wait
the same time under both.

## The open BIOS's own services

Services `85` and up (`docs/extensions.md`) don't exist in the console's BIOS, so there is
nothing to record. Their probes are named `probes/ext-*.toml` and carry the expected results in
each case (`expect` for registers, `expect_carry`, `expect_ram` for the watched RAM changes,
`expect_vram_area` and `expect_vram_crc` for the changed VRAM; `ext-8e` takes the CRC from a `1D` call
with the rectangle the clip should leave; `expect_io` for the hardware registers a probe lists in
`watch_io`, read after the case, as the mixer's probes check the sound generators).
`record` and `conform` leave them out; `obios check [NAME]` runs them under ours and exits 1 on
a difference. A few `ext-` probes check a console service against a spec statement that no
recorded probe can see (`ext-33-bank38`, `ext-34-bank38`: the player's bank `38` after `33`
and `34`); their expectations come from the spec, not from the console.

## Carts

```sh
bash tools/carts.sh smoke [--frames N --sheet out/x.png]   # every cart under our images
bash tools/carts.sh smoke --bless                          # re-record our baseline
bash tools/carts.sh check [SCENARIO...]                    # the emulator's scenarios
bash tools/carts.sh scenarios [--bless|--console] [NAME...]  # this repo's tests/scenarios
bash tools/profile.sh [--images DIR] [--offset N]           # pacing under both BIOSes
bash tools/carts.sh run FRAGMENT [run args]                # one cart
```

`smoke` compares each cart with our own baseline, `tests/smoke-open.tsv`, recorded under our
BIOS at the default frames and input. It prints only the carts that differ and exits 1 if any
differ. `--bless` rewrites the baseline; the script handles it itself, so gc-cli never writes the
emulator repo's baseline (recorded under the console's BIOS). A run with other frames or input
is not compared with the baseline.

`scenarios` runs this repo's own scenarios: `tests/scenarios/carts/` (no screen hashes, so they
run under either BIOS; `--console` runs them under the console's) and `tests/scenarios/open/`
(the shell and apps under ours, with hashes; `--bless` rewrites only these files).
`tests/scenarios/release/` is like `carts/` but runs only with `--release` or when one of its
scenarios is named. Failure
images go to `out/check/`. `profile.sh` compares every cart's pacing (flips per second, irq
time, late flips) under the two BIOSes from gc-cli's `profile --all-carts` summary rows, keeping
only aggregates. Both BIOSes start a cart on the same frame after the same tap (the open BIOS
keeps the console's launch schedule, spec 2.5-2.6), so no offset is needed (`--offset N` moves
our run's input and window N frames earlier if it ever is).

```sh
bash tools/noise-floor.sh [--pace] [CART...]  # differences against the console's own noise
```

`noise-floor.sh` is phase 5's done-when. Carts read the Timer1 count into their random numbers,
so a few cycles' difference anywhere can send a game a different way for good, and the
console's BIOS does that to itself: run it with the tap or the A presses a frame later, or the
tap 15 frames later, and its runs part too. For each cart the script finds the soonest frame at
which any of those three console runs differs from the console's first run (the floor) and the
first frame at which ours does (`obios framediff`, from frame 1530; a later start is matched by
frame shift). A cart is `within` when ours parts no sooner than the floor, `same` when it never
parts, and `OUTSIDE` otherwise; look at our run's screens there (never the console's) to see why.
`--pace` adds flips/s from `profile --all-carts` (routine column cut), under the console's BIOS
three times and ours once, and flags a cart outside the console's spread by more than that
spread and more than 3% (`--margin`). A difference within the floor is luck, not a bug: don't
triage it.

```sh
bash tools/smoke-compare.sh [--sheet FILE]    # smoke's final frames under both BIOSes
./target/release/obios cycles [--over PCT] [PROBE...]   # every probed call's cycles, both BIOSes
./target/release/obios port [--write] [SCENARIO...]     # the emulator's scenarios, ported here
```

`smoke-compare.sh` runs smoke's default input under the console's BIOS and under ours and
prints each cart as `same` (the final frames' hashes are equal) or `differs`, with the share of
the screen's pixels that differ. Carts that draw text with the BIOS's text services differ by a
few percent at most, because the text is in our font (plan section 5, phase 5). Its `--sheet`
is a contact sheet of our run only. The percentage is a parity measure only: never tune our font or art to
make it smaller.

`obios cycles` lists, for each recorded probe case, the call's length under the console's BIOS
(from `conformance/`) and under ours, with the difference and the probe's budget; `--over PCT`
lists only the cases off by more than PCT percent and exits 1 if there are any.

`obios port` turns the emulator's scenarios into scenarios either BIOS can pass, in
`tests/scenarios/carts/`: each fixture chain becomes one boot script from power-on (the
fixtures' cached states were made under the console's BIOS), and only checks that do not pin
pixels are kept (`ram`, `not_blank`, `moving`, `link_sent`). It leaves out the console BIOS's
own screens (`bios-*`), colour packs, the studio demo, patch definitions and scenarios that
check only hashes, and keeps scenarios already here unless they are named.

The script builds the images and makes `out/roms-PID/` (one per run, removed after) holding
them and links to the carts (never the BIOS dumps), then runs the emulator's gc-cli through its
`agent-cli.sh`. It expects the emulator repo beside this one, at `../Game.com Recomp/`, and
finds the carts in its `Roms/` folder, or in `GC_ROM_DIR` if that is set.
