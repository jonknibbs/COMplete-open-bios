# Open BIOS extension services

Services `85` and up are the open BIOS's own. No commercial cart calls them; the console's BIOS
treats them as unknown numbers and returns with every register unchanged (spec 1.1). A homebrew
game that wants them checks for the open BIOS first with `85`, and falls back to its own code
on a stock console.

They are called through the gate like any other service (`pushw rr6`, `mov r7, #n`,
`jmp $20F1`, as a `call` to a stub). Arguments and results are in the caller's registers.
Unless an entry says otherwise every register not listed as an output is kept, carry is
cleared on success, and nothing in RAM is changed. `85`-`89` keep no state. The mixer, sprite
and text-window services (`8A` up) keep theirs in RAM **the game sets aside and passes in** (a
*block*, or a sprite table), so the BIOS still owns none of the cart's RAM, and a game can run two
windows or two sprite tables at once. A block lives in RAM the cart owns (`0208-03BF`, or
extended RAM) and is the game's to place; its layout is given where the game fills it in and is
private where it says so.

Each has a test in `probes/` (`ext-*.toml`), checked by `obios check` against the results
written in the probe itself, since the console's BIOS has no such services to record.

| # | Name | In | Out |
|---|---|---|---|
| `85` | Identify | nothing | `r0 = 4F` ("O"), `r1 = 42` ("B"), `r2` = interface version (`02`), `r3` = the number of the last extension service (`94`). Carry clear |
| `86` | Random | `rr0` = state (any value but `0000`; `0000` is taken as `ACE1`) | `rr0` = the next state of a 16-bit xorshift (shifts 7, 9, 8): a pseudo-random number. Seed it once, for example from the tick counter `0112`, and pass the result back each time |
| `87` | To decimal | `rr0` = a number (0-65535) | `r4` = its ten-thousands digit (0-6), `r2` = thousands and hundreds as two BCD digits, `r3` = tens and units as two BCD digits. `rr0` kept |
| `88` | Draw number | `rr0` = a number, `r2` = field width (1-5; `0` = as many digits as it needs) | Draws it in decimal at the text cursor with `01` (current font, colours and page), right-aligned in the field with leading spaces, and advances the cursor. A number too wide for the field is drawn whole |
| `89` | Wait ticks | `r0` = system ticks (about 4.9 ms each; `0` returns at once) | Returns after that many ticks of the system tick (`0112` changes). Interrupts must be enabled, the tick counter must be running (`00A8` bits 4 and 7 clear), and a cart's own Timer1 handler must chain the system tick; otherwise it never returns |

Version `02` adds `8A`-`94` (below).

## Version `02`: the mixer, sprites and the text window (2026-12-17)

Three groups for homebrew games. The designs were chosen by the user on 2026-12-17: music and
effects rather than a software sample mix; state in a block the caller passes; sprite lists with
clipping, collision and animation; a text window with a frame, word wrap and paging, a
typewriter reveal and a choice list. Register use follows `85`-`89`: unless an entry says
otherwise, every register not listed as an output is kept, and carry is clear on success.

**Addresses.** A *far address* (`r4:rr2`) is a bank in `r4` and an address in `6000-7FFF` in
`rr2`, read through `MMU3` (put back after), as `33` takes a sample. It may run on past `7FFF`
into `6000` of the next bank. A *near address* is a CPU address as mapped at the call.

### The mixer (`8A`-`8D`)

A game's own music, with sound effects over it. The music is the menu music's engine
(`bios/music.s`) running on the game's data: two voices on the tone generators `SG0` and `SG1`,
stepped on the system tick through the tick hook (`0169` bit 0, `01AC`), so it costs a few
hundred cycles a tick and no Timer1 of its own. Effects play on `SG2` (noise) or take a voice
for their length; that voice's notes keep time silently and sound again when the effect ends.

*As built* (`bios/mixer.s`, kernel bank `18`, with the tick hook in `bios/mixerstub.s` (bank 2) and the services reached through the extension gate (`bios/sprites.s`, trampolines `mx_go_*`)):
the engine is a **copy** of the menu music's stepping routines that keeps its state in the game's
block and reads the tune through `MMU3`. The menu music runs from `MMU3` (its tunes are in its own
bank), which is the window the game's data needs, so the mixer's code runs at `MMU4` instead and
`MMU3` and `MMU4` are put back after every tick and call. The two never run together (a cart runs
with the shell's music stopped). The tick hook runs on every tick (the menu music skips the one
that sets "a key scan is due" to keep a cart's launch timed).

- **Tunes** are written as the menu's are (`assets/music/README.md`: tempo, waves,
  instruments, two voices of bars), and compiled for a game by `obios music FILE -o OUT.bin`.
  A tune loops without a seam, as the menu's do. The binary is **position independent** (every
  pointer is an offset from its first byte, so it can sit anywhere in a cart, across a bank
  boundary: the player reads on from `7FFF` to `6000` of the next bank) and at most 32,767
  bytes. Its layout:

  | Offset | Meaning |
  |---|---|
  | `+0`, `+2` | voice 0's and voice 1's note lists (offsets) |
  | `+4` | the envelopes (offset) |
  | `+6`, `+8` | voice 0's and voice 1's waveforms (offsets, 16 bytes each: wave RAM's form, 32 signed 4-bit steps, low nibble first) |
  | `+10` | tempo: system ticks (about 4.9 ms) to a sixteenth, 1-255 |
  | `+11` on | the waveforms, the envelopes (instruments 0-3, 25 bytes each: a step byte 1, 2 or 3 for 10, 20 or 40 ms, then 24 loudness values 0-16), the two note lists |

  A note list is events of 3 bytes ended by `00`: its length in sixteenths (1-255), the note
  (the BIOS's note number `10`-`55`, `3A` = A4; `00` a rest) and the instrument in bits 5-7 with
  the generator level of the note at full envelope (1-31) in bits 0-4. Both lists have the same
  length in sixteenths.
- **Effects** are tables the game writes by hand:
  - `+0` channel: `0` or `1` (take that voice), `2` (`SG2`, noise); anything else is refused.
  - `+1` priority, `00`-`FF`. An effect starts on its channel only if nothing plays there or
    what plays has a priority no higher; otherwise `8C` refuses it.
  - `+2` then steps of 4 bytes: ticks it lasts (1-255; `00` ends the effect), the generator's
    period (word, as the sequencer's, `SGnL`/`SGnT` for the noise), its level (0-31). A step is
    written to the generator when it begins and lasts that many ticks; the first begins on the
    tick after `8C`. The tone generators' period is the sequencer's (`156250 / frequency`).
  - On a tone channel the effect plays on the voice's current waveform. When it ends the voice
    gets its note's period and level back at once.
- **The block**: **96 bytes** (the design said 64; the saved wave RAM alone is 32, and the state
  of two voices and three effect channels did not fit in what was left), private. The BIOS keeps
  the block's address in the tone sequencer's bytes `016A-016B` while the mixer runs, so the
  mixer and the tone sequencer (`48`/`49`) are one or the other: `48` and `49` must not be
  called between `8A` and `8B` mode 0. `8B` mode 0 leaves `016A-016B` at `0000` (the sequencer's
  own entry address is not kept: call `48` again). `8B`-`8D` use the block `8A` armed (the one in
  `016A`, found by the hook being the mixer's), whatever `rr0` holds, so a stray `rr0` does no
  harm; without a mixer running `8B` and `8D` do nothing and answer `00`, and `8C` refuses.
- **Needs**: the system tick, as `89` does (interrupts enabled, `00A8` bits 4 and 7 clear, a
  cart's own Timer1 handler chaining the tick). A sample (`33`/`34`, `4E`) needs the DAC, which
  sounds only with the tone generators off: while one plays (`00A8` bit 0) the mixer keeps time
  and keeps writing the generators' levels and periods but leaves `SGC` to the sample, and sets
  it again on the first tick after the sample ends. A cart's mute (`49` with `r1 = 3`) leaves the
  master enable off.
- **Cost**: the tick's work is a few hundred cycles per voice (the envelope's two reads through
  `MMU3` are the most of it), and the services mask interrupts while they run (`8A` copies about
  60 bytes and reads the tune's header, about 8,400 cycles).

| # | Name | In | Out |
|---|---|---|---|
| `8A` | Mixer start | `rr0` = the block (96 bytes), `r4:rr2` = a tune (far), or `r4 = 0` for effects only | Saves `0169`, `01AC`, `SGC`, the generators' levels and periods and the wave RAM into the block, silences the generators, arms the hook and starts the tune from its beginning (its waveforms go into the wave RAM). A second `8A` while the mixer runs changes the tune (or, with `r4 = 0`, silences the music), keeping what the first saved. Carry set, and nothing done, if `r4` is not 0 and `rr2` is outside `6000-7FFF`; otherwise clear. The tune must be one `obios music` made: the tick trusts its note lists |
| `8B` | Mixer control | `rr0` = the block, `r2` = `0` stop: silence, put back what `8A` saved (but `SGC` while a sample plays), unhook, with a tone sequence that ran on channel 0 at `8A` (the hook was the BIOS's sequencer) left stopped, as `49` with `r1 = 0` leaves it, since `016A-016B` held the block; `1` pause the music (effects go on); `2` resume it; `3` set the music's volume to `r3` (0-16, 16 = as written, above 16 counts as 16; effects are not scaled) | Nothing |
| `8C` | Play effect | `rr0` = the block, `r4:rr2` = the effect (far) | Carry set if refused (a higher priority plays on its channel, the channel does not exist, or no mixer runs); otherwise clear, and the effect starts on the next tick |
| `8D` | Mixer status | `rr0` = the block | `r2`: bit 0 the music sounds (a tune loaded, not paused), bits 1-3 an effect plays on channel 0, 1, 2; `r3` = times the tune has looped (stops at 255). Both `00` if no mixer runs |

### Sprites (`8E`-`90`)

A sprite table is the game's, in its RAM: entries of 14 bytes, drawn first to last (so the
last is in front). `PS0` must be `00`, as for `1D`; a table must not lie in `4000-5FFF` (the
services run at `MMU2`, as every far service does).

| Byte | Meaning |
|---|---|
| `+0` | Flags, as `1D`'s `r15` but for bits 1-2: bit 0 transparent, bit 3 silhouette, bits 4-5 palette rotation, bit 6 mirror, bit 7 flip. **Bit 1 set = hidden** (not drawn, never collides); bit 2 kept `0` |
| `+1` | Source bank (`DMBR`, as `1D`'s `r14`) |
| `+2-3` | x, a signed word: the screen column of its left edge. May be below 0 or past 199 |
| `+4-5` | y, a signed word: the screen row of its top edge. May be below 0 or past 159 |
| `+6`, `+7` | Frame 0's place on the sheet: the line (`1D`'s `r10`) and the position (`r11`) |
| `+8`, `+9` | Width and height in pixels (1-200, 1-160). An entry with a width of 0 or over 200, or a height of 0 or over 160, is skipped, as one wholly off the screen is |
| `+10` | Frames in its strip (`0` or `1`: not animated, and `8E` draws frame 0 whatever `+12` holds). Frame *n* is at sheet line `+6` + *n* × width (modulo 256, the sheet's size), the frames side by side along the sheet's lines |
| `+11` | Ticks a frame shows |
| `+12` | The frame shown (the game may set it; used when `+10` is 2 or more) |
| `+13` | Ticks left of it (kept by `8F`) |

**Clipping.** A sprite partly off the screen draws only its part on the screen: the source
rectangle is cut to match, on the correct side when it is mirrored or flipped. A sprite wholly
off the screen is skipped. `1D` never sees a rectangle outside the screen. The mirror and flip bits decide which end of
the source rectangle a cut takes: a mirrored sprite cut at its left edge loses the *right*
columns of its source rectangle (the picture reads backwards), and a flipped sprite cut at the
top loses the bottom rows. Each drawn sprite is one `1D` call with the entry's flags (bits 1 and 2
replaced by the page `r3` chooses), so what `1D` does for a flag it does here, and an armed
cross-slot draw (`73`) is used up by the first sprite drawn.

| # | Name | In | Out |
|---|---|---|---|
| `8E` | Draw sprites | `rr0` = the table (near), `r2` = how many entries, `r3` = the page: `0` page 0, `1` page 1, `2` the hidden page, `3` the shown page (only the low two bits count) | Draws each shown entry with `1D` (its flags, the frame `+12`), clipped. `r4` = how many were drawn (hidden, off-screen and skipped entries are not counted). Every other register is kept, `r8`-`r15` too |
| `8F` | Animate sprites | `rr0` = the table, `r2` = how many entries, `r3` = ticks since the last call (a game passes the change in `0112`) | Steps each animated entry: `+13` counts down by `r3`, and each time it runs out `+12` moves on (back to 0 after the last frame) and `+13` reloads from `+11`. Hidden entries step too. Draws nothing. A `+11` of 0 counts as 1; a frame number past the last wraps to 0 at the next step; a large `r3` steps as many frames as it spans |
| `90` | Collide | `rr0` = a sprite (an entry, near), `rr2` = a table, `r4` = how many entries | Carry set if the sprite's rectangle overlaps that of any shown entry in the table (the sprite itself, if it is in the table, is skipped); `r5` = the first such entry's index. Carry clear if none, or if the sprite is hidden. Rectangles are the whole width × height, at x, y, on or off the screen. For two sprites, pass a table of one. Coordinates are compared as signed words, so they must stay within -16384 to 16383. `r5` is kept when there is no overlap |

### The text window (`91`-`94`)

Built (`bios/textwin.s`, kernel bank `19` through the extension gate; the one read of text in
`4000-5FFF` goes through a routine in bank `1A`). A box on the screen with a frame, which `92`
fills with text and `93` with a choice list. It draws in the current font mode (`18`; cell size
`0087`, `0088`) on the page the character services draw on (`0206`), with the colours of `19`
and `2D`, through the stock text services, so every font mode works.

**The block**: 16 bytes. The game fills in `+0-+5`; the rest is private.

| Byte | Meaning |
|---|---|
| `+0`-`+3` | The box's outer x, y, width, height in pixels, the frame included |
| `+4` | Style: bit 0 a frame (a 1-pixel line in the foreground colour, a 1-pixel gap inside); bit 1 typewriter; bit 2 wait for A at the end of each page with a "more" mark; bit 3 wait for A at the end of the text too |
| `+5` | Typewriter speed: ticks between characters (`0` = as fast as it can) |
| `+6`-`+12` | (private) `91` saves `0082-0085`, `0080-0081` and `009C` here |
| `+13`, `+14` | (private) the text area's columns and rows, set by every call; `+14` also carries `93`'s answer out |
| `+15` | (private) `92`'s page state; `93`'s start index |

The text area is the box inside the frame and gap (2 pixels each side with a frame, none
without), in whole cells. The window `91` sets is exactly those cells; `92` and `93` set it
again from the block each call, so a font change between calls is followed.

**Text.** `00` ends it; `0A` starts a new line; `0C` starts a new page; spaces separate words
(one that would start a wrapped line, or fall past the edge, is dropped). A word goes on the next
line when it would cross the right edge; a word longer than a line is broken at the edge. When the
area is full, the next page begins, the moment something more is to be drawn (a text may end
with a newline on the last row): with style bit 2 the "more" mark shows and the service waits for
A, then the area is cleared and the text goes on; **without bit 2 the area is cleared at once**,
so a game that wants long text to be read sets bit 2. **`92` clears the text area first and starts
at its top left**, whatever the cursor says. With style bit 2 or 3 the bottom-right cell is kept
for the mark: the last row is one column shorter (a box needs at least 2 columns). The mark and
the choice cursor are not font glyphs: they are small triangles of rectangles in the foreground
colour, sized to the cell, so they fit every font mode.

**Typewriter.** With style bit 1 a character shows every `+5` ticks; A shows the rest of the page
at once (and does not also count as the A that turns the page: the mark then waits for a new A).
B while it types skips the rest of the text, as B at a mark does.

**Keys.** While they wait, `92` and `93` read events with `2F`: they take the keys they use
and discard every other event (a game that needs timer or link events keeps its own copy), with
buttons on, no wait-less mode and no auto-repeat (`00BD` bits 1, 2 and 4, put back afterwards;
`93` lets the D-pad repeat while held). They need the system tick as `89` does.
A text may lie anywhere the cart can read, including `4000-5FFF`.

| # | Name | In | Out |
|---|---|---|---|
| `91` | Open window | `rr0` = the block | Saves the text window (`0082-0085`), the cursor (`0080-0081`) and the colours (`009C`) into the block, draws the frame, clears the box to the background colour, and sets the text window to the text area with the cursor at 0, 0. The stock text services (`01`-`19`) then draw inside it |
| `92` | Show text | `rr0` = the block, `rr2` = the text (near) | Shows it as above and returns when it has all shown (and, with style bit 3, A is pressed). Carry set if B was pressed while it waited (the rest is skipped), else clear. The cursor is left after the last character |
| `93` | Choose | `rr0` = the block, `rr2` = the choices (near): strings each ended by `00`, the list ended by an empty one; `r4` = the choice to start on | Clears the text area and lists the choices one per line (cut at the right edge) with a cursor at the left; Up and Down move it, stopping at the ends, and scroll a list longer than the area; A picks. `r0` = the index picked; carry set and `r0` = `r4` if B cancels. A start past the end is the last choice; with no choices, or no room, it returns at once as a cancel. The list stays on the screen |
| `94` | Close window | `rr0` = the block | Puts back the text window, cursor and colours that `91` saved. What the box covered is not redrawn: the game redraws it, or draws to the hidden page and flips |

Version history: `01`, 2026-12: `85`-`89`. `02`, 2026-12: `8A`-`94`.
