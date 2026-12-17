The COMplete BIOS is an open replacement for the Game.com's built-in software, written from
scratch under the MIT licence. It runs the original cartridges, as well as homebrew games, and
needs no dumps of the console's own BIOS. It contains no code, art or sound from the original.

## Files

| File | Size | What it is |
|---|---|---|
| `open-internal.bin` | 4 KiB | The small ROM inside the CPU |
| `open-kernel.bin` | 256 KiB | The main BIOS ROM |
| `SHA256SUMS` | | Checksums of the two images |
| `LICENSE` | | The MIT licence the BIOS is released under |
| `THIRD-PARTY-NOTICES` | | Carnegie Mellon University's notices for the start-up voice |

Put both `.bin` files where your emulator looks for the BIOS. COMplete tells them apart by their
size, so their names don't matter. To build the same bytes yourself, check out this tag and run
`cargo run --release -p obios -- build`.

## New in v1.2.0

- **The menu music plays everywhere.** Your chosen tune now keeps playing in every app (Mines,
  the Calculator, the Clock, High scores, the Board and the Terminal), on the Test screen and
  while Saved games uses the link. It carries on without restarting as you move around, and
  stops only when a cartridge starts or the console switches off.
- **Key clicks play under the music in the apps too.** With Key click on, the Terminal, online
  scores and Saved games click without cutting the music out, as the menus already did.

## New in v1.1.1

- **An empty slot looks like a cartridge.** The menu shows a plain cartridge in an empty slot,
  with a blank label, in place of v1.1.0's dashed outline.
- **The licence travels with the images.** The release now includes `LICENSE`.

## New in v1.1.0

- **Saved games over the link.** Send one save record, or all of them, to another console
  running this BIOS or to a PC, and take them back in. On the Saved games screen, C sends and D
  receives. On a PC, `obios saves get` and `obios saves put` are the other end, and save
  backups to a file. See "Saves over the link" in the guide.
- **Four menu tunes.** Ambient, the new default, plus Bossa, Lullaby and Arcade. Choose one,
  or turn the music off, under Settings > Music. The key click now plays under the music
  instead of pausing it.
- **A picture for an empty slot** in the menu.

## What's in it

- Every service the original cartridges call, matched to the original's results and timing.
  All 42 cartridge test scenarios pass, as they do under the original BIOS.
- A new menu showing both slots with each cartridge's icon, a saved-games manager (with backup
  over the link), settings, a test screen, a start-up intro with our own voice, and menu music.
- Apps: High scores (with online score tables over a modem), Mines, Terminal, Clock, Calculator
  and Board.
- New services for homebrew games, numbered `85` and up.

The guide, `docs/guide.md`, covers all of it.

## For emulators and tools: starting a cartridge straight away

To skip the intro and the menu, write these 8 bytes at `FFF0` in battery RAM before power-on.
They start the cartridge in slot 1 and leave every other setting at its default:

```
FFF0: 4F 42 01 00 00 00 01 00
```

The cartridge's start screen shows first, and the game runs by frame 250 after power-on. The
power-on keeps the original's timing, which games may depend on.

## Known limits

- It has been tried only in an emulator, not on a real console. Saves over the link have not
  been tried with a real serial adapter: the link's rate on hardware is still unconfirmed, and
  the adapter must allow a custom rate (5,208 baud).
- Wheel of Fortune's title music plays to the end. Under the original BIOS it is usually cut
  short.
- Games that print through the BIOS's text services show our font, not the original's.
