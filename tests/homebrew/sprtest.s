; A test cart for the open BIOS's sprite services, 8E-90 (docs/extensions.md). Built by
; tools/carts.sh with gcs asm (the studio's assembler) and run by the scenario
; tests/scenarios/open/sprites.toml. Needs no keys.
;
; A table of five sprites at 0300 (14 bytes each), drawn opaque on the shown page every 10 ticks:
;   0  a ball animated over two frames (20 ticks each), cut by the left edge (x = -6)
;   1  the ball mirrored, cut by the right and bottom edges (x = 190, y = 150)
;   2  a box that moves right a pixel a step (from x = 20)
;   3  a box flipped, still, at x = 100: the one box 2 runs into
;   4  a box hidden at x = 50, in box 2's path: it is never drawn and never collides
; Row 1 shows 8E's count of sprites drawn. When 90 finds box 2 overlapping the table, it prints
; HIT and the index (3) and box 2 stops; the ball goes on turning.

        .title "SPRTEST"
        .program_id 0
        .chip 256K

TABLE = $0300
BOX2 = TABLE + 2 * 14
HIT = $0360                     ; 1 once box 2 has hit
COUNT = $0361                   ; what 8E or 90 answered, kept over the text calls
SHEET = $11                     ; the sheet: cart bank 22, as 1D's source bank (16 KiB units)

        .bank $20
        .org $4020
entry:  cmp r2, #0
        br z, run
        ret

gfx_init:
        pushw rr6
        mov r7, #$00
        jmp $20F1
string:
        pushw rr6
        mov r7, #$05
        jmp $20F1
cursor:
        pushw rr6
        mov r7, #$10
        jmp $20F1
draw_number:
        pushw rr6
        mov r7, #$88
        jmp $20F1
wait_ticks:
        pushw rr6
        mov r7, #$89
        jmp $20F1
sp_draw:
        pushw rr6
        mov r7, #$8E
        jmp $20F1
sp_animate:
        pushw rr6
        mov r7, #$8F
        jmp $20F1
sp_collide:
        pushw rr6
        mov r7, #$90
        jmp $20F1

run:    call gfx_init
        mov r8, #0
        mov r9, #0
        call cursor
        movw rr12, #s_head
        call string
        movw rr2, #init         ; the table into RAM
        movw rr4, #TABLE
        mov r6, #5 * 14
.cp:    mov r0, (rr2)+
        mov (rr4)+, r0
        dbnz r6, .cp
        clr r0
        mov HIT, r0

loop:   mov r0, #10
        call wait_ticks
        movw rr0, #TABLE
        mov r2, #5
        mov r3, #10
        call sp_animate
        mov r0, HIT
        cmp r0, #0
        br nz, .draw
        movw rr0, BOX2 + 2      ; box 2's x, a pixel on
        incw rr0
        movw BOX2 + 2, rr0
.draw:  movw rr0, #TABLE
        mov r2, #5
        mov r3, #3              ; the shown page
        call sp_draw
        mov COUNT, r4
        mov r8, #0
        mov r9, #1
        call cursor
        clr r0
        mov r1, COUNT           ; how many were drawn
        mov r2, #1
        call draw_number
        mov r0, HIT
        cmp r0, #0
        br nz, loop
        movw rr0, #BOX2
        movw rr2, #TABLE
        mov r4, #5
        call sp_collide
        br nc, loop
        mov COUNT, r5
        mov r0, #1
        mov HIT, r0
        mov r8, #4
        mov r9, #1
        call cursor
        movw rr12, #s_hit
        call string
        clr r0
        mov r1, COUNT           ; the index it hit
        mov r2, #1
        call draw_number
        br loop

s_head: .db "SPRTEST", 0
s_hit:  .db "HIT ", 0

; flags, bank, x (word), y (word), sheet line, position, width, height, frames, ticks, frame, left
init:   .db $00, SHEET, $FF, $FA, $00, 24, 0, 0, 16, 16, 2, 20, 0, 20
        .db $40, SHEET, $00, 190, $00, 150, 0, 0, 16, 16, 0, 0, 0, 0
        .db $00, SHEET, $00, 20, $00, 80, 32, 0, 16, 16, 0, 0, 0, 0
        .db $80, SHEET, $00, 100, $00, 84, 32, 0, 16, 16, 0, 0, 0, 0
        .db $02, SHEET, $00, 50, $00, 80, 32, 0, 16, 16, 0, 0, 0, 0

; The sheet (drawn for this test): sheet lines 0-15 the ball, 16-31 the ball lit (its second
; frame), 32-47 the box; 64 bytes a line, the first 4 used (16 rows).
        .bank $22
        .org $4000
; frame 0: a ball
        .db $00, $03, $C0, $00
        .ds 60, 0
        .db $00, $FF, $FF, $00
        .ds 60, 0
        .db $03, $EA, $AB, $C0
        .ds 60, 0
        .db $0F, $AA, $AA, $F0
        .ds 60, 0
        .db $3E, $AA, $AA, $BC
        .ds 60, 0
        .db $3A, $5A, $AA, $AC
        .ds 60, 0
        .db $3A, $6A, $AA, $AC
        .ds 60, 0
        .db $FA, $AA, $AA, $AF
        .ds 60, 0
        .db $FA, $AA, $AA, $AF
        .ds 60, 0
        .db $3A, $AA, $AA, $AC
        .ds 60, 0
        .db $3A, $AA, $AA, $AC
        .ds 60, 0
        .db $3E, $AA, $AA, $BC
        .ds 60, 0
        .db $0F, $AA, $AA, $F0
        .ds 60, 0
        .db $03, $EA, $AB, $C0
        .ds 60, 0
        .db $00, $FF, $FF, $00
        .ds 60, 0
        .db $00, $03, $C0, $00
        .ds 60, 0
; frame 1: the ball, lit
        .db $00, $03, $C0, $00
        .ds 60, 0
        .db $00, $FF, $FF, $00
        .ds 60, 0
        .db $03, $D5, $57, $C0
        .ds 60, 0
        .db $0F, $55, $55, $F0
        .ds 60, 0
        .db $3D, $55, $55, $7C
        .ds 60, 0
        .db $35, $F5, $55, $5C
        .ds 60, 0
        .db $35, $D5, $55, $5C
        .ds 60, 0
        .db $F5, $55, $55, $5F
        .ds 60, 0
        .db $F5, $55, $55, $5F
        .ds 60, 0
        .db $35, $55, $55, $5C
        .ds 60, 0
        .db $35, $55, $55, $5C
        .ds 60, 0
        .db $3D, $55, $55, $7C
        .ds 60, 0
        .db $0F, $55, $55, $F0
        .ds 60, 0
        .db $03, $D5, $57, $C0
        .ds 60, 0
        .db $00, $FF, $FF, $00
        .ds 60, 0
        .db $00, $03, $C0, $00
        .ds 60, 0
; a box with a diagonal
        .db $BF, $FF, $FF, $FF
        .ds 60, 0
        .db $E5, $55, $55, $57
        .ds 60, 0
        .db $D9, $55, $55, $57
        .ds 60, 0
        .db $D6, $55, $55, $57
        .ds 60, 0
        .db $D5, $95, $55, $57
        .ds 60, 0
        .db $D5, $65, $55, $57
        .ds 60, 0
        .db $D5, $59, $55, $57
        .ds 60, 0
        .db $D5, $56, $55, $57
        .ds 60, 0
        .db $D5, $55, $95, $57
        .ds 60, 0
        .db $D5, $55, $65, $57
        .ds 60, 0
        .db $D5, $55, $59, $57
        .ds 60, 0
        .db $D5, $55, $56, $57
        .ds 60, 0
        .db $D5, $55, $55, $97
        .ds 60, 0
        .db $D5, $55, $55, $67
        .ds 60, 0
        .db $D5, $55, $55, $5B
        .ds 60, 0
        .db $FF, $FF, $FF, $FE
        .ds 60, 0
