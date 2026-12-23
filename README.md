# COMplete open BIOS

An open, MIT-licensed replacement BIOS for the Tiger Game.com, meant to run commercial
cartridges as well as homebrew, with a better shell than the original. It is written clean-room
and contains no Tiger code, art or sound.

Status: the full BIOS is built through the plan's phase 8, on `main`. Some items are still
open; see [`docs/plan.md`](docs/plan.md).

It has been tested only in emulators, never on a real console. Everything here about running
cartridges means running them in an emulator; [`docs/hardware-plan.md`](docs/hardware-plan.md)
says what trying it on a real console would take.

## Screenshots

Every screen and graphic is drawn for this project, and none comes from Tiger's BIOS. The
screenshots are taken in the emulator, scaled up 3×. The
[guide](docs/guide.md) shows every screen and says how to use it, and
[`docs/media/overview.mp4`](docs/media/overview.mp4) is a video tour.

<table>
<tr>
<td align="center"><img src="docs/images/intro.png" width="260" alt="The start-up intro"><br>Start-up intro, with a spoken line</td>
<td align="center"><img src="docs/images/menu.png" width="260" alt="The menu"><br>Menu: cartridge slots and the clock</td>
<td align="center"><img src="docs/images/saves.png" width="260" alt="Saved games"><br>Saved games: delete, send and get over the link cable</td>
</tr>
<tr>
<td align="center"><img src="docs/images/settings.png" width="260" alt="Settings"><br>Settings: start screen, power off, date and time, name, music</td>
<td align="center"><img src="docs/images/apps.png" width="260" alt="The apps"><br>Built-in apps</td>
<td align="center"><img src="docs/images/mines.png" width="260" alt="Mines"><br>Mines</td>
</tr>
<tr>
<td align="center"><img src="docs/images/terminal-keys.png" width="260" alt="Terminal with its keyboard"><br>Terminal, with a touch keyboard, for a modem</td>
<td align="center"><img src="docs/images/calculator.png" width="260" alt="Calculator"><br>Calculator</td>
<td align="center"><img src="docs/images/board-list.png" width="260" alt="Board"><br>Board: a bulletin board over a modem</td>
</tr>
</table>

High scores (with online scores), Clock and a hardware test screen are in the guide too.

## Docs

| Doc | What it holds |
|---|---|
| [`docs/guide.md`](docs/guide.md) | **Start here**: what the open BIOS is, how to use every screen and app (with screenshots), how it works, and how to build and test it. A video tour is in [`docs/media/overview.mp4`](docs/media/overview.mp4) |
| [`docs/plan.md`](docs/plan.md) | The plan: goals, the law, the clean-room process, the phases and where each stands, open items |
| [`docs/bios-spec.md`](docs/bios-spec.md) | The behaviour spec the BIOS is built from: conventions, launch state, interrupts, events, every service, open questions |
| [`docs/extensions.md`](docs/extensions.md) | The open BIOS's own services, `85` and up, for homebrew |
| [`docs/apps.md`](docs/apps.md) | The built-in apps (High scores with online scores, Mines, Terminal, Clock, Calculator, Board), how to write one, and the battery RAM they use |
| [`docs/conformance.md`](docs/conformance.md) | Testing: the conformance probes, the extension checks and running carts under the open BIOS |
| [`docs/hardware-plan.md`](docs/hardware-plan.md) | What running the open BIOS on a real console would take: which chip to replace, with what, and the steps |
| [`docs/provenance.md`](docs/provenance.md) | The clean-room log: one line per session that changed the BIOS or the spec |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | How to contribute or report a cart that doesn't work, and what we can't accept |
| [`CLAUDE.md`](CLAUDE.md) | The clean-room rules every session here follows |

## Building

You need [Rust](https://rustup.rs/) 1.85 or later (the workspace uses the 2024 edition) and
`git`. You don't need anything else: Cargo fetches the assembler (`gc-asm`, `gc-pack`, from
gamecom-studio) and the emulator core (`gc-core`, from COMplete) as pinned git dependencies on
the first build.

From the repo root:

```sh
cargo build --release                  # builds the obios tool
./target/release/obios build           # assembles the BIOS
```

or both in one step:

```sh
cargo run --release -p obios -- build
```

On Windows PowerShell, run the tool as `.\target\release\obios.exe build`.

### Output

The images are written to **`out/bios/`** in the repo, whatever directory you run the tool from:

| File | Size | What it is |
|---|---|---|
| `out/bios/open-internal.bin` | 4 KiB | The internal ROM image |
| `out/bios/open-kernel.bin` | 256 KiB | The kernel ROM image |
| `out/bios/bios.sym` | text | Symbols, one per line as `BANK:ADDR name`, for debugging |

`out/` is git-ignored. Rebuild after changing anything in `bios/` or `assets/`.

Built images are also published with each
[GitHub release](https://github.com/jonknibbs/COMplete-open-bios/releases), with their checksums
(`tools/release.sh` makes them; see [`docs/guide.md`](docs/guide.md#releases)).

To use the images in an emulator, put both `.bin` files in its BIOS or ROM folder. COMplete's
`gc-cli` tells the two images apart by their size. To run carts under the open BIOS in COMplete,
use `bash tools/carts.sh` (see [`docs/conformance.md`](docs/conformance.md#carts)).

### Source layout

- `bios/main.s` is the entry point. It includes the other `bios/*.s` files, one per group of
  services.
- `assets/` holds the BIOS's fonts as text. The build converts them.
- `crates/obios/` is the build and test tool (`build`, `record`, `conform`, `check`, `show`).
- `probes/` and `conformance/` hold the conformance probes and their recorded results.

Related projects:

- [COMplete](https://github.com/jonknibbs/COMplete), the emulator it is tested in, whose
  `demo/` ships its release images.
- [gamecom-studio](https://github.com/jonknibbs/gamecom-studio), whose assembler builds it and
  whose Play runs its release images. The studio's small open BIOS (studio carts only) stays
  for the studio's emulator tests and `gcs bios`.

## Trademarks and what the image contains

Game.com and Tiger are trademarks of their owners, used here only to say which console this
BIOS runs on. This project is not affiliated with, endorsed by or connected to them. It contains
no code, data, art, fonts or sounds from the console's BIOS, and no games.

The images hold two values from the console's own formats, which compatibility needs:

- The cartridge header mark `TigerDMGC`. The BIOS looks for it in each cart's header to find the
  carts ([`bios/carts.s`](bios/carts.s), spec 2.1) and never shows it.
- The battery memory's format mark, four bytes `AA` at `F3FC-F3FF`. The BIOS checks it at a cold
  start and writes it when it formats the memory ([`bios/store.s`](bios/store.s), spec 1.7),
  so saves made under the console's BIOS stay readable.

## Licence

MIT, see [`LICENSE`](LICENSE).

The start-up voice is synthesised with [Flite](http://www.festvox.org/flite/), Carnegie Mellon
University's speech synthesiser, using its `awb` voice from CMU's free voice data, then given our
own robot effect ([`tools/voice.sh`](tools/voice.sh)). CMU's licence notices for Flite and the
voice data are in [`THIRD-PARTY-NOTICES`](THIRD-PARTY-NOTICES), which goes with every release.
