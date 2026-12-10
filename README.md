# Game.com open BIOS

An open, MIT-licensed replacement BIOS for the Tiger Game.com, meant to run commercial
cartridges as well as homebrew, with a better shell than the original. It is written clean-room
and contains no Tiger code, art or sound.

Status: the full BIOS is built through the plan's phase 8, on branch `open-bios-phases` and not
yet merged to main. Some items are still open. See [`docs/plan.md`](docs/plan.md). How to build
and test it is in [`docs/conformance.md`](docs/conformance.md).

Related projects:

- [COMplete](https://github.com/jonknibbs/COMplete), the emulator it is tested in.
- [gamecom-studio](https://github.com/jonknibbs/gamecom-studio), whose assembler builds it and
  whose small open BIOS (studio carts only) it will replace.

Game.com and Tiger are trademarks of their owners. This project is not affiliated with them.

## Licence

MIT, see [`LICENSE`](LICENSE).
