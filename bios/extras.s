; The open BIOS's own services, 85 and up (docs/extensions.md). Stateless: no RAM.

EXT_VERSION = $02
EXT_LAST = $94

; 85: identify. r0 = "O", r1 = "B", r2 = version, r3 = the last extension service.
svc_identify:
        movw rr0, #$4F42
        mov r2, #EXT_VERSION
        mov r3, #EXT_LAST
        clrc
        ret

; 86-89 run in kernel bank 8 (far2, gate.s): kernel bank 2 keeps 36D4-37D3 for the ADPCM
; decode table (sound.s), so code that needn't be there lives elsewhere.
svc_random:
        far2 random_far
svc_decimal:
        far2 decimal_far
svc_draw_number:
        far2 draw_number_far
svc_wait_ticks:
        far2 wait_ticks_far

; ---------------------------------------------------------------- kernel bank 8 (after uart.s's)
        .data
; 86: rr0 = the next state of a 16-bit xorshift (7, 9, 8); 0000 starts from ACE1.
random_far:
        pushw rr2
        push r4
        cmpw rr0, #0
        br nz, .go
        movw rr0, #$ACE1
.go:    movw rr2, rr0           ; x ^= x << 7
        mov r4, #7
        call .shl
        xor r0, r2
        xor r1, r3
        mov r3, r0              ; x ^= x >> 9: the high byte >> 1 into the low byte
        srl r3
        xor r1, r3
        mov r2, r1              ; x ^= x << 8: the low byte into the high byte
        xor r0, r2
        pop r4
        popw rr2
        clrc
        ret
.shl:   push r4                 ; rr2 <<= r4 (r4 > 0)
.s:     sll r3
        rlc r2
        dbnz r4, .s
        pop r4
        ret

; 87: rr0 to decimal: r4 = ten-thousands, r2 = thousands and hundreds (BCD), r3 = tens and
; units (BCD).
decimal_far:
        pushw rr0
        clr r4
.d10k:  cmpw rr0, #10000
        br c, .k
        subw rr0, #10000
        inc r4
        br .d10k
.k:     clr r2                  ; thousands
.d1k:   cmpw rr0, #1000
        br c, .h
        subw rr0, #1000
        add r2, #$10
        br .d1k
.h:     cmpw rr0, #100          ; hundreds
        br c, .t
        subw rr0, #100
        inc r2
        br .h
.t:     clr r3                  ; tens; then r1 holds the units
.d10:   cmp r1, #10
        br c, .u
        sub r1, #10
        add r3, #$10
        br .d10
.u:     or r3, r1
        popw rr0
        clrc
        ret

; 88: draw rr0 in decimal at the text cursor, right-aligned in r2 places (0: no padding).
draw_number_far:
        pushw rr2
        pushw rr4
        pushw rr6
        push r10
        push r2                 ; the width
        call decimal_far        ; r4, r2, r3: five digits
        mov r5, #5              ; r5 = digits needed (at least 1)
        cmp r4, #0
        br nz, .pad
        dec r5
        cmp r2, #$10
        br nc, .pad
        dec r5
        cmp r2, #0
        br nz, .pad
        dec r5
        cmp r3, #$10
        br nc, .pad
        dec r5
.pad:   pop r6                  ; spaces = width - digits, if positive
        sub r6, r5
        br c, .digits
        br z, .digits
        mov r10, #$20
.sp:    call svc_put_char
        dec r6
        br nz, .sp
.digits:                        ; the last r5 of the five digits
        cmp r5, #5
        br c, .d4
        mov r10, r4
        call digit
.d4:    cmp r5, #4
        br c, .d3
        mov r10, r2
        swap r10
        call digit
.d3:    cmp r5, #3
        br c, .d2
        mov r10, r2
        call digit
.d2:    cmp r5, #2
        br c, .d1
        mov r10, r3
        swap r10
        call digit
.d1:    mov r10, r3
        call digit
        pop r10
        popw rr6
        popw rr4
        popw rr2
        clrc
        ret

; Draw the digit in r10's low nibble at the cursor.
digit:  and r10, #$0F
        add r10, #$30
        jmp svc_put_char

; 89: wait r0 system ticks.
wait_ticks_far:
        pushw rr0
        push r2
        cmp r0, #0
        br z, .done
.tick:  mov r1, TICKS
.same:  mov r2, TICKS
        cmp r1, r2
        br z, .same
        dbnz r0, .tick
.done:  pop r2
        popw rr0
        clrc
        ret

        .program
