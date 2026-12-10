# Apps

The open BIOS's own programs (`docs/plan.md` section 6, item 7). They are new designs, drawn
from scratch, and copy nothing from the console's own apps.

## How an app runs

Press **Menu** in the main menu, or touch `M APPS` on its help line, to open the apps
screen. **Up**/**Down** choose, **A** or a touch on the row opens one, and **B** goes back.

Each app has its own kernel bank and runs at MMU3 (`6000-7FFF`). The shell's bank 3 stays at
MMU4, so the app draws and reads events with the shell's helpers in `bios/menu.s`
(`draw_char`, `draw_glyph`, `draw_string`, `draw_dec2`, `box`, `bar`, `next_event`, `refresh`).
An app ends by jumping to `apps` (`bios/apps.s`). To add one, give it a bank in `defs.s`,
include its source in `main.s` at `.org $6000`, and add a row to `app_table` in `apps.s`.

No cart runs while an app does, so an app may use the cart's on-chip RAM `0208-02FF` and
`0310-037F`. The shell keeps `0300-030F`, and the stack grows down from `03FF`: Mines' deepest
path (a dig that floods, through the drawing services and an interrupt) reaches about `0390`, so
`0380-03FF` is left to it.

Only the D-pad should auto-repeat in an app. Call `next_event_with` with `r0 = 00` (no repeat)
after any other event, so that holding A, B or a touch acts once and doesn't carry into the
next screen; `next_event` turns repeat on.

Apps don't touch extended RAM below `FEE0`, which holds carts' data. Battery bytes from `FEE0` up are the open
BIOS's own, and each app's are listed below.

| Bank | App | Source |
|---|---|---|
| 9 | Mines | `bios/mines.s` |

## Mines

Open every cell of a 13 × 9 field that hides 18 mines. A number is how many mines touch its
cell. The first dig is always safe and opens an area: the mines are laid after it, never on
that cell or next to it.

| Input | Does |
|---|---|
| D-pad | Move the cursor |
| A | Dig the cursor's cell. On an opened number with as many flags around it, dig all its other neighbours |
| B | Flag the cursor's cell, or remove its flag |
| Touch a cell | Move the cursor there; touch it again to dig |
| C | New game |
| Menu | Back to the apps |

Each field cell sits under one touch cell (field row *r* is touch row *r* + 1). The bar
at the top shows the mines not yet flagged, a message, and the time in seconds, up to 999.
Losing shows every mine, inverts the one that went off, and marks wrong flags with a cross.
Winning flags every mine and keeps the time if it is the best.

RAM: the field at `0220-0294`, one byte per cell (bits 0-3 the count, bit 4 a mine, bit 5
opened, bit 6 flagged), and the state at `0310-031D`. Battery RAM: `FFF8` = `"M"` once a best
time is kept, with the best time at `FFF9` (hundreds) and `FFFA` (0-99).
