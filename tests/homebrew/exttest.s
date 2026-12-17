; A test cart for the open BIOS's first extension services, 85-89 (docs/extensions.md). Built by
; tools/carts.sh with gcs asm (the studio's assembler) and run by the scenario
; tests/scenarios/open/ext-basic.toml. Needs no keys.
;
; It calls each service as a game would and keeps what it answers in RAM for the scenario, and
; draws it too:
;   0300-0303  85: r0-r3 ("O", "B", the version, the last service)
;   0304-0309  86: from seed 0001 twice, then from 0000 (taken as ACE1); words, high byte first
;   030A-030F  87: 12345 and 65535, each as r4, r2, r3
;   0310       89: ticks counted at 0112 over a wait of 20
;   0311       89: the same over a wait of 0 (returns at once)
;   0312       1 when it has finished
; Row 1 shows 85's answer, row 2 the three random numbers, row 3 the two numbers through 88 at
; widths 5 and 0 (7 padded in a field of 5, then 12345), row 4 a number too wide for its field (65535
; in 2: drawn whole) and 0 at width 0, row 5 the tick counts.

        .title "EXTTEST"
        .program_id 0
        .chip 256K

OUT = $0300

        .bank $20
        .org $4020
entry:  cmp r2, #0
        br nz, .x
        jmp run
.x:     ret

gfx_init:
        pushw rr6
        mov r7, #$00
        jmp $20F1
put_char:
        pushw rr6
        mov r7, #$01
        jmp $20F1
string:
        pushw rr6
        mov r7, #$05
        jmp $20F1
cursor:
        pushw rr6
        mov r7, #$10
        jmp $20F1
identify:
        pushw rr6
        mov r7, #$85
        jmp $20F1
random:
        pushw rr6
        mov r7, #$86
        jmp $20F1
decimal:
        pushw rr6
        mov r7, #$87
        jmp $20F1
draw_number:
        pushw rr6
        mov r7, #$88
        jmp $20F1
wait_ticks:
        pushw rr6
        mov r7, #$89
        jmp $20F1

; Move the cursor to column 0 of row r9.
row:    mov r8, #0
        jmp cursor

; Draw the byte at (rr4) in decimal, width 3, then a space; rr4 moves on.
byte_out:
        clr r0
        mov r1, (rr4)+
        mov r2, #3
        call draw_number
        mov r10, #' '
        jmp put_char

; Draw the word at (rr4) in decimal, width 5, then a space; rr4 moves on by 2.
word_out:
        mov r0, (rr4)+
        mov r1, (rr4)+
        mov r2, #5
        call draw_number
        mov r10, #' '
        jmp put_char

run:    call gfx_init
        mov r9, #0
        call row
        movw rr12, #s_head
        call string

        ; ---- 85
        call identify
        mov OUT + 0, r0
        mov OUT + 1, r1
        mov OUT + 2, r2
        mov OUT + 3, r3

        ; ---- 86
        movw rr0, #1
        call random
        movw OUT + 4, rr0
        call random             ; the state passed back
        movw OUT + 6, rr0
        movw rr0, #0
        call random
        movw OUT + 8, rr0

        ; ---- 87
        movw rr0, #12345
        call decimal
        mov OUT + 10, r4
        mov OUT + 11, r2
        mov OUT + 12, r3
        movw rr0, #65535
        call decimal
        mov OUT + 13, r4
        mov OUT + 14, r2
        mov OUT + 15, r3

        ; ---- 89
        mov r0, $0112
        mov r12, r0
        mov r0, #20
        call wait_ticks
        mov r0, $0112
        sub r0, r12
        mov OUT + 16, r0
        mov r0, $0112
        mov r12, r0
        mov r0, #0
        call wait_ticks
        mov r0, $0112
        sub r0, r12
        mov OUT + 17, r0

        ; ---- what it found, on the screen (88 draws every number)
        mov r9, #1
        call row
        movw rr4, #OUT
        call byte_out
        call byte_out
        call byte_out
        call byte_out
        mov r9, #2
        call row
        movw rr4, #OUT + 4
        call word_out
        call word_out
        call word_out
        mov r9, #3
        call row
        movw rr0, #7
        mov r2, #5
        call draw_number        ; "    7"
        mov r10, #'|'
        call put_char
        movw rr0, #12345
        mov r2, #0
        call draw_number        ; "12345"
        mov r10, #'|'
        call put_char
        mov r9, #4
        call row
        movw rr0, #65535
        mov r2, #2
        call draw_number        ; too wide for 2: "65535"
        mov r10, #'|'
        call put_char
        movw rr0, #0
        mov r2, #0
        call draw_number        ; "0"
        mov r10, #'|'
        call put_char
        mov r9, #5
        call row
        movw rr4, #OUT + 16
        call byte_out
        call byte_out
        mov r0, #1
        mov OUT + 18, r0
.end:   halt
        br .end

s_head: .db "EXTTEST", 0
