; The Test screen's link loopback test, moved out of kernel bank 3 (full) to bank LINK_BANK,
; which menu.s maps at MMU3 for the call (draw_link and the screen stay in bank 3). It runs
; with the shell's bank 3 still at MMU4, so it calls wait_ticks from there. LINK_RES, LINK_GOT
; and LINK_COUNT are defined in menu.s.

; ---------------------------------------------------------------- link loopback
; Our own diagnostic (plan section 6, item 5). With a loopback plug in the link port (its
; transmit wired to its receive, the console's DTR to its DTR input and RTS to its RTS input:
; P3 bit 0 to bit 2, bit 1 to bit 3; spec 6, "The link lines"), checks that bytes sent come
; back unchanged and that each input line follows its output. The UART is polled with its
; interrupt masked, at 5,208 baud (3C index 0), no parity, one stop bit. IE0, URTC and P3
; bits 0-1 are put back as they were, and the UART request the test raised is cleared. Timer 0
; is left stopped: its count can't be read back (reading TM0D gives the counter, writing it
; sets the reload), and whatever uses the link next sets its rate with 3C first. Leaves the
; result in LINK_RES and LINK_GOT.
link_test:
        push IE0
        push URTC
        mov r0, P3
        and r0, #3
        push r0                 ; our own DTR and RTS
        bclr IE0, #3            ; polled: the UART handler stays out of it
        mov URTC, #0
        mov TM0D, #$0F
        mov TM0C, #$80
        mov URTC, #$1C          ; transmit and receive, no parity, one stop bit
        mov r0, URTS            ; nothing stale: errors and a waiting byte cleared
        mov r0, URTR
        clr r2                  ; r2: the result bits
        clr r3                  ; r3: bytes back right
        movw rr12, #link_bytes
.byte:  mov r1, (rr12)+
        call link_tx
        call link_rx
        br c, .lines            ; nothing came back
        cmp r0, r1
        br nz, .wrong
        inc r3
        cmp r3, #LINK_COUNT
        br nz, .byte
        br .lines
.wrong: bset r2, #7
.lines: mov r1, #1              ; DTR high, RTS low; the other way; both low; both high
        call link_line
        mov r1, #2
        call link_line
        clr r1
        call link_line
        mov r1, #3
        call link_line
        mov LINK_RES, r2
        mov LINK_GOT, r3
        pop r1
        call link_set
        mov URTC, #0
        mov TM0C, #0            ; stopped (above)
        pop URTC
        bclr IR0, #3            ; no UART request left pending
        pop IE0
        ret

; P3 bits 0-1 = r1, the rest as P3 reads, with interrupts masked (spec 6, "The link lines").
link_set:
        push PS1
        di
        mov r0, P3
        and r0, #$FC
        or r0, r1
        mov P3, r0
        pop PS1
        ret

; Drive the lines to r1, wait a moment, and set r2 bit 0 / bit 1 if the DTR / RTS input (P3
; bit 2 / bit 3) does not read the same.
link_line:
        call link_set
        push r3
        mov r3, #2
        call wait_ticks
        pop r3
        mov r0, P3
        srl r0
        srl r0
        xor r0, r1
        and r0, #3
        or r2, r0
        ret

; Send r1 once the transmitter is empty (or after about 100 ms).
link_tx:
        mov r5, TICKS
.w:     bbs URTS, #1, .go
        mov r6, TICKS
        sub r6, r5
        cmp r6, #20
        br c, .w
.go:    mov URTT, r1
        ret

; r0 = the next byte received, carry clear; carry set if none comes within about 100 ms. A
; byte with a parity, framing or overrun error comes back as r1 inverted (wrong).
link_rx:
        mov r5, TICKS
.w:     mov r7, URTS            ; one read a pass: it clears the error bits
        bbs r7, #0, .got
        mov r6, TICKS
        sub r6, r5
        cmp r6, #20
        br c, .w
        setc
        ret
.got:   mov r0, URTR
        and r7, #$1C
        br z, .ok
        mov r0, r1
        xor r0, #$FF
.ok:    clrc
        ret

link_bytes:
        .db $55, $AA, $00, $FF, $0F, $F0, $5A, $81
