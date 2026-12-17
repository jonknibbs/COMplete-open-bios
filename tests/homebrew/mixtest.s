; A test cart for the open BIOS's mixer, services 8A-8D (docs/extensions.md). Built by
; tools/carts.sh with gcs asm (the studio's assembler), its tune compiled from mixtest.txt by
; obios music, and run by the scenarios tests/scenarios/open/mixer-*.toml.
;
; At start it starts the tune (8A) and shows the status line. Then, on each key:
;   A  a noise effect on SG2 (priority 3)       B  a falling tone on voice 1 (priority 5)
;   C  a low-priority effect on voice 1 (2), refused while B's plays
;   Up pause the music (8B 1)   Down resume it (8B 2)   Left volume 4   Right volume 16
;   D  stop the mixer (8B 0)
; After each it prints, on row 2, the key's letter, carry from the call (0 or 1), and 8D's
; answer: r2 (flags) and r3 (loops) in decimal.

        .title "MIXTEST"
        .program_id 0
        .chip 256K

BLOCK = $0300                   ; the mixer's 96 bytes
LOOPS = $0360                   ; 8D's r3, kept over the text calls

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
get_event:
        pushw rr6
        mov r7, #$2F
        jmp $20F1
draw_number:
        pushw rr6
        mov r7, #$88
        jmp $20F1
mx_start:
        pushw rr6
        mov r7, #$8A
        jmp $20F1
mx_control:
        pushw rr6
        mov r7, #$8B
        jmp $20F1
mx_effect:
        pushw rr6
        mov r7, #$8C
        jmp $20F1
mx_status:
        pushw rr6
        mov r7, #$8D
        jmp $20F1

; Print the line for key r10 and the carry of the call before: letter, carry, flags, loops.
report: push PS1
        mov r8, #0
        mov r9, #2
        call cursor
        call put_char           ; the key's letter (r10)
        pop PS1
        mov r10, #'0'
        br nc, .c
        inc r10
.c:     call put_char
        mov r10, #' '
        call put_char
        movw rr0, #BLOCK
        call mx_status
        mov LOOPS, r3
        mov r1, r2              ; the flags
        clr r0
        mov r2, #3
        call draw_number
        mov r10, #' '
        call put_char
        clr r0
        mov r1, LOOPS
        mov r2, #3
        call draw_number
        ret

run:    call gfx_init
        mov r8, #0
        mov r9, #0
        call cursor
        movw rr12, #s_head
        call string
        movw rr0, #BLOCK
        mov r4, #bank(tune)
        movw rr2, #tune
        call mx_start
        mov r10, #'S'
        call report

loop:   call get_event
        cmp r0, #$8B
        br nz, .nb
        movw rr2, #fx_noise
        call effect
        mov r10, #'A'
        br .rep
.nb:    cmp r0, #$8C
        br nz, .nc
        movw rr2, #fx_fall
        call effect
        mov r10, #'B'
        br .rep
.nc:    cmp r0, #$8D
        br nz, .nd
        movw rr2, #fx_low
        call effect
        mov r10, #'C'
        br .rep
.nd:    cmp r0, #$8E
        br nz, .nu
        mov r2, #0
        call control
        mov r10, #'D'
        br .rep
.nu:    cmp r0, #$83
        br nz, .ndn
        mov r2, #1
        call control
        mov r10, #'U'
        br .rep
.ndn:   cmp r0, #$84
        br nz, .nl
        mov r2, #2
        call control
        mov r10, #'N'
        br .rep
.nl:    cmp r0, #$85
        br nz, .nr
        mov r2, #3
        mov r3, #4
        call control
        mov r10, #'L'
        br .rep
.nr:    cmp r0, #$86
        br nz, loop
        mov r2, #3
        mov r3, #16
        call control
        mov r10, #'R'
.rep:   call report
        jmp loop

effect: movw rr0, #BLOCK
        mov r4, #bank(fx_noise)
        jmp mx_effect
control:
        movw rr0, #BLOCK
        jmp mx_control

s_head: .db "MIXTEST", 0

; The effects, in the cart's bank 21 with the tune (read through MMU3 as far addresses):
; channel, priority, then steps of ticks, period (word), level; a step of 00 ticks ends it.
        .bank $21
        .org $6000
fx_noise:                       ; SG2: a short burst that fades
        .db 2, 3, 20, $00, $30, 20, 20, $00, $30, 10, 20, $00, $30, 4, 0
fx_fall:                        ; voice 1: a tone stepping down
        .db 1, 5, 8, $01, $00, 24, 8, $01, $80, 20, 8, $02, $40, 16, 8, $03, $00, 12, 0
fx_low:                         ; voice 1 again, lower priority than fx_fall
        .db 1, 2, 10, $00, $C0, 18, 0
tune:   .incbin "mixtest.bin"
