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

Spec-room work (reading the disassembly and `bios-map.md`, writing `bios-spec.md`) is done only
by the **spec-writer** agent. Its report names the entries it changed; read the spec itself, and
never ask it to describe the Tiger code. The **clean-room-auditor** may open the dumps, only to
compare bytes. No other session or agent here may.

## Agents (`.claude/agents/`)

| Agent | When |
|---|---|
| **spec-writer** | The spec is missing or unclear on something the build needs: one question or one service per run |
| **bios-builder** | A well-specified service or group to implement while other work goes on |
| **compat-triage** | A cart behaves differently under the open BIOS (scenario, smoke or probe difference) |
| **clean-room-auditor** | Before every commit, and whenever assets, fonts, byte tables, binaries or spec entries are added |
| **code-reviewer** | Before each big commit, alongside the auditor. Fix its `bug` findings or say why not |
| **plan-keeper** | After a piece lands and is committed |

## Emulator and clean-up

- Run the emulator only as `bash "../Game.com Recomp/emulator/tools/agent-cli.sh" <args>`, from
  this repo: it runs a private copy of gc-cli, so it never blocks builds in the emulator repo.
  Never build, edit or commit in the emulator repo from here; it gets nothing of this project
  until the BIOS ships in its `demo/`.
- Scratch output goes under `target/agents/<agent>/` (git-ignored), or `target/scratch/` for the
  main session, and is deleted when the task ends unless the user asked to keep it. Built images
  go in `out/` (git-ignored). Nothing is left in other repos.

## Tests

- `tools/test.sh` runs a test round (see its header for the options).
- While working on a change, run only the tests it touches: name the probes it affects, and
  leave scenarios and smoke for when the change could reach them. The full round (`--all`) is
  for before a commit; run it in the background and keep working while it runs. Its output is
  already short, so run it in this session rather than through an agent.
- Just before each commit, review the tests for ways to make them faster (share a boot, run in
  parallel, trim what they repeat), and suggest or make the fix.

## Repo

- No console dumps or cart images are committed (`.gitignore`).
- Images leave this repo only as tagged GitHub releases, made by `tools/release.sh` (see
  `docs/guide.md#releases`). Never copy a built image into another repo by hand.
- Stage explicit paths only. Commits use the GitHub noreply address, as the other COMplete repos do.
