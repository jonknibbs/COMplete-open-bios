The COMplete BIOS is an open replacement for the Game.com's built-in software, written from
scratch under the MIT licence. It runs the original cartridges, as well as homebrew games, and
needs no dumps of the console's own BIOS. It contains no code, art or sound from the original.

It has been tested only in emulators, never on a real console.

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

## New in v1.3.2

- **A kept save memory now looks the same to a cartridge as on the original.** When you switch
  on and choose to keep the saved data (A at the prompt), the BIOS now tells a cartridge that
  the memory was kept, all the way to the moment it starts. Before, it said the memory had just
  been cleared once the cartridge started. Nothing else changes: timing and every game's play
  are exactly as in v1.3.1.

## New in v1.3.1

- **Ready for a real console's own start-up chip.** On a real console only the main BIOS chip
  (`open-kernel.bin`) can be replaced; the small ROM inside the CPU stays. This BIOS has now been
  run in an emulator with that original small ROM in place, the setup a modified console would
  have: it starts, the menu comes up and every cartridge runs. Its timing was adjusted to match
  that setup exactly. The included `open-internal.bin` now behaves the same as the original
  small ROM, so emulators give the same timing a real console would.
- Games play as before: every cartridge stays within the original BIOS's own run-to-run
  variation.

## New in v1.3.0

New services for homebrew games, documented in `docs/extensions.md`. Service `85` now reports
version `02`, so a game can check that they are there and fall back to its own code on an
older BIOS or the original. Each service keeps what it needs in a block of the game's own RAM.

- **Music and sound effects** (`8A`-`8D`). A game plays its own tune on the two tone
  generators, written in the same score format as the menu music and compiled with
  `obios music FILE -o OUT.bin`. Sound effects play over it on the noise channel or borrow a
  voice for a moment, by priority. Pause, resume, volume and stop are one call each.
- **Sprites** (`8E`-`90`). Draw a whole table of sprites in one call, cut neatly at the screen
  edges (mirrored and flipped ones too), step their animation frames, and test whether one
  sprite overlaps any other.
- **A text window** (`91`-`94`). A framed box that shows text with word wrap and pages, a "more"
  mark between pages, an optional typewriter reveal, and a choice list for menus. Closing it
  puts the text settings back as they were.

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
- New services for homebrew games, numbered `85` and up: random numbers, number drawing,
  timed waits, music and sound effects, sprites and a text window.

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
