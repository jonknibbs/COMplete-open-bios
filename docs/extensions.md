# Open BIOS extension services

Services `85` and up are the open BIOS's own. No commercial cart calls them; the console's BIOS
treats them as unknown numbers and returns with every register unchanged (spec 1.1). A homebrew
game that wants them checks for the open BIOS first with `85`, and falls back to its own code
on a stock console.

They are called through the gate like any other service (`pushw rr6`, `mov r7, #n`,
`jmp $20F1`, as a `call` to a stub). Arguments and results are in the caller's registers.
Unless an entry says otherwise every register not listed as an output is kept, carry is
cleared on success, and nothing in RAM is changed: the services keep no state, so they use no
RAM a cart might own.

Each has a test in `probes/` (`ext-*.toml`), checked by `obios check` against the results
written in the probe itself, since the console's BIOS has no such services to record.

| # | Name | In | Out |
|---|---|---|---|
| `85` | Identify | nothing | `r0 = 4F` ("O"), `r1 = 42` ("B"), `r2` = interface version (`01`), `r3` = the number of the last extension service (`89`). Carry clear |
| `86` | Random | `rr0` = state (any value but `0000`; `0000` is taken as `ACE1`) | `rr0` = the next state of a 16-bit xorshift (shifts 7, 9, 8): a pseudo-random number. Seed it once, for example from the tick counter `0112`, and pass the result back each time |
| `87` | To decimal | `rr0` = a number (0-65535) | `r4` = its ten-thousands digit (0-6), `r2` = thousands and hundreds as two BCD digits, `r3` = tens and units as two BCD digits. `rr0` kept |
| `88` | Draw number | `rr0` = a number, `r2` = field width (1-5; `0` = as many digits as it needs) | Draws it in decimal at the text cursor with `01` (current font, colours and page), right-aligned in the field with leading spaces, and advances the cursor. A number too wide for the field is drawn whole |
| `89` | Wait ticks | `r0` = system ticks (about 4.9 ms each; `0` returns at once) | Returns after that many ticks of the system tick (`0112` changes). Interrupts must be enabled, the tick counter must be running (`00A8` bits 4 and 7 clear), and a cart's own Timer1 handler must chain the system tick; otherwise it never returns |

Version history: `01`, 2026-12: `85`-`89`.
