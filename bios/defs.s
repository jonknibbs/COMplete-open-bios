; Constants: the RAM, ports and numbers the cart interface fixes (docs/bios-spec.md 1.6, 1.7),
; and the open BIOS's own.

; Waste 21 + 10 x n cycles (n 1-255), keeping every register and flag: where the console's
; service takes longer than ours, so a call costs about what it costs under the console's BIOS
; (docs/plan.md phase 5, timing parity; conformance/*.toml).
        .macro pad n
        push r0
        mov r0, #\n
.pad\@: dbnz r0, .pad\@
        pop r0
        .endm

; Waste about n cycles (to 1), keeping every register and flag; nothing for n = 0. For timing
; parity where the spec gives a cost per unit of work (a character, a tile, a column).
        .macro cyc n
        .if (\n) >= 31
        pad ((\n) - 21) / 10
        nops (((\n) - 21) % 10) / 2
        .else
        nops (\n) / 2
        .endif
        .endm
; Waste about n cycles for n up to about 65,000: blocks of 1,000 (cyc), then the rest. Keeps
; every register and flag.
        .macro stall n
        .if (\n) >= 1000
        push r0
        mov r0, #(\n) / 1000
.st\@:  cyc 980
        dbnz r0, .st\@
        pop r0
        cyc ((\n) % 1000)
        .else
        cyc (\n)
        .endif
        .endm

        .macro nops k
        .if (\k) >= 1
        nop
        .endif
        .if (\k) >= 2
        nop
        .endif
        .if (\k) >= 3
        nop
        .endif
        .if (\k) >= 4
        nop
        .endif
        .if (\k) >= 5
        nop
        .endif
        .if (\k) >= 6
        nop
        .endif
        .if (\k) >= 7
        nop
        .endif
        .if (\k) >= 8
        nop
        .endif
        .if (\k) >= 9
        nop
        .endif
        .if (\k) >= 10
        nop
        .endif
        .if (\k) >= 11
        nop
        .endif
        .if (\k) >= 12
        nop
        .endif
        .if (\k) >= 13
        nop
        .endif
        .if (\k) >= 14
        nop
        .endif
        .if (\k) >= 15
        nop
        .endif
        .endm

; ---------------------------------------------------------------- kernel RAM (spec 1.6)
TEXT_COL = $0080                ; text cursor column, row
TEXT_ROW = $0081
TEXT_WIN = $0082                ; text window x, y, width, height
CELL_W = $0087                  ; font mode metrics: cell width, height, sheet bank, layout
CELL_H = $0088
FONT_BANK = $0089
FONT_LAYOUT = $008A
BLIT_DMC = $0093                ; default DMA control for blits (bit 0: transparent)
SHOWN_PAGE = $0094              ; 0 or 1, kept equal to LCDC bit 6
BLIT_SAVE = $0096               ; left 01 by a blit
TEXT_SAVE = $008B               ; window and cursor kept by the at-cell services
TEXT_SCRATCH = $0095            ; flags the character services leave set
NEXT_CELL = $009A               ; the cell after the last one drawn at a cell
TEXT_LEFT = $009F               ; characters left in a string (FF = to the 00)
TEXT_ATTR = $009C
TEXT_FLAGS = $009D              ; bit 7 (0F), bit 6 in a graphics call, bit 5 cursor shown
FONT_MODE = $009E
FONT_TABLE = $01E8               ; 1A: 8 x (descriptor address, bank), modes 3-10
FONT_FIRST = $0200              ; first code of a cart font
SCROLLING = $0204               ; 1 while 12 scrolls
SAVED_PS0 = $A4                 ; PS0 of the code Timer1 interrupted
BANK_UART = $A5                 ; the bank each vector's handler runs with at MMU2
BANK_TIMER1 = $A6
BANK_PIO = $A7
SYS_FLAGS = $A8                 ; 0 sample playing, 1 sample control, 3 (82/83), 4/7 timers
                                ; stopped, 5 auto-off disabled
BANK_TIMER0 = $A9
BANK_CLOCK = $AA
BANK_EXT = $AB
BANK_WDT = $B2
BANK_NMI = $B3
TIMER_DIV = $B4                 ; ticks to the next software-timer count (10)
SCAN_DIV = $B5                  ; ticks to the next key scan (4)
REPEAT_COUNT = $B6              ; scans of the same held key
LAST_KEY = $B7                  ; key or cell at the last scan, 0 none
QUEUE_READ = $B8                ; event queue pointers (words)
QUEUE_WRITE = $BA
SYS_FLAGS2 = $BC                ; 2 long auto-off, 3 second toggle, 4 hook always, 6 sample tick
INPUT_FLAGS = $BD               ; 0 no touch, 1 no buttons, 2 no wait, 3 scan due, 4 repeat,
                                ; 5 repeat hold-off, 6 touch lock-out, 7 last was a repeat
VEC_UART = $0100                ; interrupt vectors, one word each
VEC_TIMER1 = $0102
VEC_PIO = $0104
VEC_TIMER0 = $0106
VEC_CLOCK = $0108
VEC_EXT = $010A
VEC_NMI = $010C
VEC_WDT = $010E
POWER_ON_0110 = $0110           ; FF F0 at power-on (meaning not known)
TICKS = $0112                   ; +1 every system tick
WARM = $0120                    ; warm-start marker (4 bytes)
CLOCK = $0124                   ; year, month, day, hours, minutes, seconds
GATE_SCRATCH = $012A            ; far2_go's word for rr0 (the gate no longer uses it)
LAUNCH_BANK = $012D
AUTO_OFF = $012F                ; auto-off countdown
QUEUE = $0130                   ; 16 entries of code, parameter
QUEUE_END = $0150
TIMERS = $0150                  ; 8 x (state, count word)
ACTIVE_APP = $0168              ; 4: the cartridge; 1: one of the shell's apps (ours, apps.s); 0: the shell
SEQ_FLAGS = $0169               ; bits 0/4: call the tick hook
CART_ENTRY = $017A              ; entry address of the cart being launched
CART_PRESENT = $017C            ; bit 0 slot 1, bit 1 slot 2, bit 2 slot 2 only, 3/4 flag bit 2
SLOT1_BANK = $017D
SLOT2_BANK = $017E
HOLD_COUNT = $017F              ; touch lock-out and repeat hold-off, in scans
TICK_HOOK = $01AC
DELAY_WAIT = $0201              ; set while 5E waits
DISPLAY_STATE = $0202           ; 0202-0203
PAGE_BOOK = $0206
CROSS_SLOT = $0207
RECORDS = $FC60                 ; battery RAM: ten 64-byte save records
RECORD_SCRATCH = $FC20
RECORD_COUNT = 10
RECORD_SIZE = 64

; The open BIOS's score table in battery RAM FEE2-FFEF (docs/apps.md, Scores). FEE0-FEE1 is
; left alone (spec 1.7: the console's BIOS keeps a best score there).
HS = $FEE2
HS_SIG = HS                     ; "HS" once the shell has set the table up
HS_MAGIC = $4853
HS_INITIALS = HS + 2            ; the last initials entered (3 letters)
HS_MINES = HS + 5               ; Mines' top 5, best first:
HS_MINES_SIZE = 7               ;   +0-2 initials (+0 = 00: empty), +3 seconds' hundreds,
HS_MINES_COUNT = 5              ;   +4 the rest (0-99), +5-6 the date
HS_GAMES = HS + 40              ; FF0A: what the open BIOS knows of each game with a record:
HS_GAME_SIZE = 22               ;   +0-1 the game id (0000: free), +2-3 the date it last
HS_GAME_COUNT = 10              ;   opened its record (4C), +4-12 its score text when last
HS_G_DATE = 2                   ;   seen on the Scores screen, +13-21 the score before that
HS_G_SEEN = 4                   ;   (00-padded; empty = all 00)
HS_G_WAS = 13
HS_END = HS_GAMES + HS_GAME_SIZE * HS_GAME_COUNT    ; FFE6
; A date is a word: year (CLOCK's, 0-99) in bits 9-15, month 5-8, day 0-4; 0000 = none.
NAME = $FFE6                    ; your name (Settings): up to 10 characters 20-7E, 00-padded;
NAME_SIZE = 10                  ;   not valid (name_len, menu.s) counts as none

; ---------------------------------------------------------------- events
EV_UP = $83
EV_POWER = $88
EV_TIMER = $90                  ; + timer number
EV_SAMPLE = $A0
EV_UART = $A5
EV_OFF_WARN = $A8

; ---------------------------------------------------------------- the open BIOS's own
TICK_PS0 = $38                  ; the Timer1 handler's entry bank
SYSTICK_PS0 = $48               ; the system tick's own bank
CLOCK_PS0 = $18                 ; the clock handler's bank
BLIT_PS0 = $08                  ; pattern-B services' bank
PACE_BANK = 5                   ; far2.s: the start screen's Timer1 pacing handler (menu.s)
KERNEL_BANK = 2                 ; at MMU1 (2000-3FFF) always
HEADER_BANK = $20               ; a cart's header bank
MSG_RUN = 0
MSG_STEP = 1
MSG_EXIT = 2
MSG_INIT = 3
SERVICE_COUNT = $8A             ; services 00-84, and our own 85-89
SCORES_BANK = $0E               ; the High scores app (apps.s, scores.s)
TERM_BANK = $0F                 ; the Terminal app (apps.s, term.s)
MINES_BANK = 9                  ; the Mines app (apps.s, mines.s)
CLOCK_BANK = $11                ; the Clock app (apps.s, clock.s)
CALC_BANK = $10                 ; the Calculator app (apps.s, calc.s)
BOARD_BANK = SCORES_BANK        ; the Board app (board.s): in High scores' bank, to share its link
                                ;   code (online.s); bank 1B-1E are still free
INTRO_BANK = $12                ; the start-up intro's code (intro.s), at MMU3
VOICE_BANK = $13                ; its voice (assets/voice.pcm through sound.rs `voice`), about 9 KB:
                                ;   banks 13 and 14 (the player crosses into the next bank)
LINK_BANK = $15                 ; the Test screen's link loopback test (linktest.s) and Saved games over
                                ;   the link (savelink.s), at MMU3: out of bank 3, which is full
MUSIC_BANK = $17                ; the menu music (music.s, with music-data.s made from assets/music/)
SPRITE_BANK = $19               ; the extension services 8A and up: their gate and the sprites (sprites.s), at MMU2
TEXTWIN_BANK = $1A              ; tw_fetch_a, the text window's one routine at MMU3 (main.s); the rest is in SPRITE_BANK
MIXER_BANK = $18                ; the mixer for games (mixer.s, services 8A-8D), at MMU4 (8000-9FFF):
                                ;   a game's tune is read through MMU3
AUTO_OFF_SHORT = 90
AUTO_OFF_LONG = 150

; ---------------------------------------------------------------- sound and link (spec 3.5, 6)
PLAY_DIV = $AC                  ; sample player: Timer1 interrupts to the next sample (3)
PLAY_TICK = $AD                 ;   samples to the next system tick (118, then 40)
PLAY_LEVEL = $B0                ;   the decoder's level V
LINK_FLAGS = $B1                ; link configuration (3D)
RX_READ = $A0                   ; receive ring read and write pointers (words)
RX_WRITE = $A2
TX_READ = $AE                   ; transmit ring read pointer (word)
TX_WRITE = $011E                ;   and write pointer
TX_RING = $0180                 ; the default rings, 8 bytes each
RX_RING = $0188
TX_BASE = $0190                 ; ring bases and sizes (words); +2 for the receive ring's
RX_BASE = $0192
TX_SIZE = $0194
RX_SIZE = $0196
SEQ_ADDR = $016A                ; tone sequencer: entry address, channel 0 and 1 (words)
SEQ_BANK = $016E                ;   bank byte per channel
ENV_FLAGS = $0170
ENV_LEVEL = $0171               ;   envelope level e per channel
SEQ_STEPS = $0173               ;   steps left in the entry per channel
SEQ_K = $0175                   ;   SGC bits 0-3 set
SEQ_TICK = $0176                ;   ticks to the next step, counting down (5)
ENV_POS = $01A8                 ;   envelope position per channel
ENV_DONE = $01AA                ;   envelope finished per channel
UART_PS0 = $28                  ; the UART handler's bank
SND_BANK = $1F                  ; the sound tables (crates/obios/src/sound.rs), at MMU4
ADPCM_TABLE = $36D4             ; the ADPCM decode table, kernel bank 2 (system.s)
WAVE_TABLE = $80A0
NOTE_TABLE = $8100
ENV_BASE = $8300                ; instrument n's envelope at ENV_BASE + n * 100

; ---------------------------------------------------------------- graphics (spec 6, Graphics)
; Register-file (zero-page) names for kernel RAM 0080-00FF, usable with any register.
ZP_FONT_BANK = $89              ; 0089
ZP_BLIT_BANK = $91              ; blit core: 0089 at the blit
ZP_BLIT_PAL = $92               ; blit core: DMPL the blit started from
ZP_BLIT_DMC = $93               ; 0093
ZP_SHOWN = $94                  ; 0094
ZP_TILE_FLAGS = $95             ; 1C: its flags
ZP_BLIT_SAVE = $96              ; blit core: 00 (1D: 01)
ZP_CELL_STEP = $9A              ; 1C: tile width; 23-style clears: the DMPL
ZP_TEXT_FLAGS = $9D             ; 009D

; ---------------------------------------------------------------- system services (spec 6, System)
ZP_TEXT_ATTR = $9C              ; 009C
ZP_FONT_MODE = $9E              ; 009E
DLG_STATE = $0179               ; 79/81: blink timer (bits 0-3), blink phase (4), "yes" (5)

; ---------------------------------------------------------------- the menu music (music.s)
; Its RAM, in cart RAM at 0208-022B: used by no shell screen, no app (their RAM starts at 022C:
; the music plays on through them), and no service the shell calls. A cart may leave anything
; there, so the shell clears it on every way back from one (mus_reset: menu_in for a cart's exit
; and the cold start; the wake, before its greeting), and power_off never touches it while a cart
; runs. Stopped, it is all 00. (Not the stack's: 0380-03FF.)
MUS = $0208
MUS_STATE = MUS + 0             ; 0 stopped, 1 the hook is armed
MUS_PLAY = MUS + 1              ; 1 while the notes sound (Settings > Music on), else 0
MUS_SGC = MUS + 2               ; what SGC is while it sounds ($83), or 00 (off)
MUS_PHASE = MUS + 3             ; ticks to the next sixteenth
MUS_CLICK = MUS + 4             ; a key click on SG2: 1 + its age in ticks while it sounds, else 0
MUS_SAVE_FLAGS = MUS + 5        ; 0169 and the tick hook as they were before it started
MUS_SAVE_HOOK = MUS + 6
MUS_V0 = MUS + 8                ; the voices: +0 note pointer (word), +2 sixteenths left, +3 age
MUS_V1 = MUS + 16               ;   in ticks, +4 level, +5 instrument, +6 level now, +7 fading
MUS_REGS = MUS + 24             ; SG0L-SG2TL as they were (12 bytes from 0042)
MUS_END = MUS + 36
