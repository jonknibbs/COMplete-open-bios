# Game.com open BIOS

A clean-room replacement BIOS for the Game.com. Plan: `docs/plan.md`. This repo is the
**build room** of the plan's section 3. These rules are what keep the project clean; follow them
in every session here.

## Clean-room rules

- **Read only**: this repo, `docs/bios-spec.md` (behaviour), conformance results, hardware docs,
  and the emulator's own source (`gc-core`), which is our code.
- **Never read**: the emulator repo's `emulator/docs/bios-map.md` or anything else that describes
  the Tiger kernel's internals. Never run `gc-cli disasm`, `coverage --watch`, `trace` or
  `ram-trace` on the Tiger kernel, and never open the dumps in `../Game.com Recomp/Roms/` as
  data. Running the real BIOS as a black box through the `conform` tool, or looking at what a
  cart does on screen under it, is allowed.
- **Assets are ours**: fonts, images and sounds are drawn and recorded from scratch. Never trace,
  sample or convert anything from the Tiger BIOS, and don't look at its screens while drawing.
- **No Tiger branding**: the BIOS never shows "Tiger", "Game.com" or their logos. Byte strings a
  cart checks for are allowed only when the spec says a cart needs them.
- **Questions** the spec doesn't answer go in the "Questions" section of `docs/bios-spec.md`.
  Don't look the answer up; a spec-room session answers it as behaviour.
- **Provenance**: each session that changes the BIOS or the spec adds a line to
  `docs/provenance.md`: date, room, what it read, what it changed.

Spec-room work (reading the disassembly, writing `bios-spec.md`) happens in sessions started in
the emulator repo, not here.

## Repo

- No console dumps or cart images are committed (`.gitignore`).
- Commits use the GitHub noreply address, as the other COMplete repos do.
