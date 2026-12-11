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

## Conformance probes

A probe calls one service with a list of argument sets and records what a cart can see
afterwards. The console's BIOS is used only as a black box: the probe cart calls it through
the gate, exactly as a cart does.

| File | What |
|---|---|
| `probes/probe.s` | The probe cart. It waits for the host, loads r0-r15, calls the service, and stops at `post` |
| `probes/NAME.toml` | A probe: the service, the cases (registers, RAM to write first, buttons, frames to run first) and what to compare |
| `conformance/NAME.toml` | The results under the console's BIOS, cleaned |

```sh
./target/release/obios record NAME     # under the console's BIOS (its dumps, found as gc-cli finds them)
./target/release/obios conform [NAME]  # under ours, compared with conformance/; exit 1 on a difference
./target/release/obios show NAME       # ours, printed
```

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

## The open BIOS's own services

Services `85` and up (`docs/extensions.md`) don't exist in the console's BIOS, so there is
nothing to record. Their probes are named `probes/ext-*.toml` and carry the expected results in
each case (`expect` for registers, `expect_carry`, `expect_ram` for the watched RAM changes).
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
(the shell and apps under ours, with hashes; `--bless` rewrites only these files). Failure
images go to `out/check/`. `profile.sh` compares every cart's pacing (flips per second, irq
time, late flips) under the two BIOSes from gc-cli's `profile --all-carts` summary rows, keeping
only aggregates; our run is moved by the 64-frame launch offset (`--offset`).

The script builds the images and makes `out/roms-PID/` (one per run, removed after) holding
them and links to the carts (never the BIOS dumps), then runs the emulator's gc-cli through its
`agent-cli.sh`. It expects the emulator repo beside this one, at `../Game.com Recomp/`, and
finds the carts in its `Roms/` folder, or in `GC_ROM_DIR` if that is set.
