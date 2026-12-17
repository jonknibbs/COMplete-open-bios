; Calculator: an app of the open BIOS (docs/apps.md). A pocket calculator with ten digits, a
; decimal point and + - x /, worked one operation at a time as it is keyed (2 + 3 x 4 = 20).
; Keys on a touch keypad, or the D-pad and A; B deletes a digit, C clears, Menu goes back. Our
; own design. Kernel bank CALC_BANK at MMU3 (6000-7FFF), with the shell's bank 3 at MMU4
; (menu.s helpers).
;
; A number is 14 bytes: +0 sign (0 or 1), +1 exponent + CA_BIAS, +2-13 twelve decimal digits
; d1-d12, a byte each, for 0.d1d2...d12 x 10^exponent. d1 is not 0 unless the number is 0 (then
; every digit is 0). The display shows ten significant digits, rounded; the two more inside
; keep sums such as 0.1 + 0.2 exact.

CA_BIAS = $80
CA_ND = 12                      ; digits in a number
CA_MAXE = CA_BIAS + 10          ; the largest exponent shown (9,999,999,999)

CA_A = $0230                    ; the running value (after MUS, the music's RAM)
CA_B = $0240                    ; the number keyed (the operand)
CA_W = $0250                    ; work: a copy for the display, or the dividend (13 digits)
CA_P = $0260                    ; work: the product (24 digits) or the quotient (13)
CA_D = $0280                    ; work: the divisor (13 digits)
CA_ENT = $0290                  ; the digits and point keyed, 00-ended (at most 11 bytes)
CA_TXT = $02A0                  ; the text shown, 00-ended (at most 13 bytes)
        .if CA_A < MUS_END
        .error "CA_A runs into the menu music's RAM (MUS, defs.s), which plays on in the apps"
        .endif

CA = $0310                      ; state, after the shell's SH bytes
CA_CUR = CA + 0                 ; the key the cursor is on (0-19)
CA_OP = CA + 1                  ; the operation waiting: 0 none, or '+', '-', '*', '/'
CA_KEYING = CA + 2              ; 1 while a number is being keyed
CA_ENEG = CA + 3                ; 1: the number keyed is negative
CA_ELEN = CA + 4                ; bytes in CA_ENT
CA_EDIG = CA + 5                ; digits in CA_ENT
CA_ERR = CA + 6                 ; 1: an error is shown (only C clears it)
CA_REP = CA + 7                 ; input flags for the next event: 10 after a D-pad key, else 00
CA_STICKY = CA + 8              ; 1: lining the numbers up dropped a digit that isn't 0

CA_COLS = 5
CA_ROWS = 4
CA_KEYS = CA_COLS * CA_ROWS
CA_TROW = 5                     ; the keypad's first touch row (16 pixels a row)

; Small seven-segment digits for the display.
CA_DW = 12
CA_DH = 22
CA_DY = 32                      ; the display's digits' top row (a multiple of 4, as the sign's)
CA_DR = 192                     ; the display's right edge
CA_PT = 6                       ; the point's slot: the digits to its left move this far

calc:   call stop_refresh
        clr r0
        mov CA_CUR, r0
        mov CA_REP, r0
        call ca_clear
        call ca_draw_all
.loop:  mov r0, CA_REP          ; only the D-pad auto-repeats
        call next_event_with
        cmp r0, #$8F
        jmp nc, .loop           ; timers and the rest
        clr r1
        cmp r0, #$83
        br c, .rep
        cmp r0, #$87
        br nc, .rep
        mov r1, #$10
.rep:   push r0
        mov r0, r1
        mov CA_REP, r0
        pop r0
        cmp r0, #$87            ; Menu: back to the apps
        jmp z, apps_back
        cmp r0, #EV_POWER
        jmp z, sh_power
        cmp r0, #$8B            ; A: the key under the cursor
        br z, .press
        cmp r0, #$8C            ; B: delete a digit
        br z, .del
        cmp r0, #$8D            ; C: clear
        br z, .clr
        cmp r0, #$83
        br z, .up
        cmp r0, #$84
        br z, .down
        cmp r0, #$85
        br z, .left
        cmp r0, #$86
        br z, .right
        cmp r0, #$83
        jmp nc, .loop
        cmp r0, #0
        jmp z, .loop
        call ca_touch           ; a touch: the key under it, if any
        br c, .loop
        mov r1, CA_CUR
        mov CA_CUR, r0
        mov r0, r1
        call ca_draw_key        ; the old one plain
        mov r0, CA_CUR
        call ca_draw_key
.press: mov r0, CA_CUR
        call ca_key_code
        br .do
.del:   mov r0, #'<'
        br .do
.clr:   mov r0, #'C'
.do:    call ca_do
        call ca_show
        jmp .loop
.up:    mov r0, CA_CUR
        sub r0, #CA_COLS
        jmp c, .loop
        br .move
.down:  mov r0, CA_CUR
        add r0, #CA_COLS
        cmp r0, #CA_KEYS
        jmp nc, .loop
        br .move
.left:  mov r0, CA_CUR
        call ca_col
        cmp r1, #0
        jmp z, .loop
        mov r0, CA_CUR
        dec r0
        br .move
.right: mov r0, CA_CUR
        call ca_col
        cmp r1, #CA_COLS - 1
        jmp z, .loop
        mov r0, CA_CUR
        inc r0
.move:  mov r1, CA_CUR
        mov CA_CUR, r0
        mov r0, r1
        call ca_draw_key
        mov r0, CA_CUR
        call ca_draw_key
        jmp .loop

; r1 = key r0's column.
ca_col: mov r1, r0
.c:     cmp r1, #CA_COLS
        br c, .x
        sub r1, #CA_COLS
        br .c
.x:     ret

; The touch r0 (1-130): r0 = the key under it, carry clear; carry set if none.
ca_touch:
        dec r0
        mov r1, r0
        clr r0
        mov r3, #13
        div rr0, rr2            ; r1 = touch row, r2 = touch column
        sub r1, #CA_TROW
        cmp r1, #CA_ROWS
        br nc, .none
        clr r4
        mov r5, r2
        addw rr4, #ca_tcol
        mov r0, @rr4
        cmp r0, #CA_COLS
        br nc, .none
.row:   cmp r1, #0              ; r0 += row x 5
        br z, .ok
        add r0, #CA_COLS
        dec r1
        br .row
.ok:    clrc
        ret
.none:  setc
        ret

; r0 = the code of key r0 (ca_codes).
ca_key_code:
        clr r2
        mov r3, r0
        addw rr2, #ca_codes
        mov r0, @rr2
        ret

; ---------------------------------------------------------------- keys
; Act on key code r0: '0'-'9', '.', '+', '-', '*', '/', '=', 'C' (clear), 'E' (clear entry),
; '<' (delete), '~' (change sign).
ca_do:  cmp r0, #'C'
        jmp z, ca_clear
        mov r1, CA_ERR
        cmp r1, #0
        br z, .ok
        ret                     ; an error: only C
.ok:    cmp r0, #'0'
        br c, .notd
        cmp r0, #'9' + 1
        jmp c, ca_digit
.notd:  cmp r0, #'.'
        jmp z, ca_point
        cmp r0, #'E'
        jmp z, ca_clear_entry
        cmp r0, #'<'
        jmp z, ca_delete
        cmp r0, #'~'
        jmp z, ca_sign
        cmp r0, #'='
        jmp z, ca_equals
        jmp ca_operation

; C: everything back to 0.
ca_clear:
        movw rr8, #CA_A
        call ca_zero
        clr r0
        mov CA_OP, r0
        mov CA_ERR, r0
        jmp ca_clear_entry

; CE: the number keyed back to nothing (it shows 0).
ca_clear_entry:
        clr r0
        mov CA_ENT, r0
        mov CA_ELEN, r0
        mov CA_EDIG, r0
        mov CA_ENEG, r0
        mov r0, #1
        mov CA_KEYING, r0
        ret

; Start keying a number if one isn't being keyed.
ca_start:
        mov r0, CA_KEYING
        cmp r0, #0
        br nz, .x
        call ca_clear_entry
.x:     ret

; A digit r0: on the end of the number keyed, up to ten digits.
ca_digit:
        push r0
        call ca_start
        pop r0
        mov r1, CA_EDIG
        cmp r1, #10
        br nc, .x
        cmp r0, #'0'            ; no leading zeros before the point
        br nz, .add
        mov r1, CA_ELEN
        cmp r1, #1
        br nz, .add
        mov r1, CA_ENT
        cmp r1, #'0'
        br z, .x
.add:   mov r1, CA_ELEN         ; a lone 0 before a digit is replaced
        cmp r1, #1
        br nz, .app
        mov r1, CA_ENT
        cmp r1, #'0'
        br nz, .app
        clr r1
        mov CA_ELEN, r1
        mov CA_EDIG, r1
.app:   call ca_append
        mov r1, CA_EDIG
        inc r1
        mov CA_EDIG, r1
.x:     ret

; The point, once: "0." if nothing has been keyed.
ca_point:
        call ca_start
        movw rr2, #CA_ENT
.f:     mov r0, (rr2)+
        cmp r0, #'.'
        br z, .x
        cmp r0, #0
        br nz, .f
        mov r1, CA_EDIG
        cmp r1, #10
        br nc, .x
        mov r1, CA_ELEN
        cmp r1, #0
        br nz, .p
        mov r0, #'0'
        call ca_append
        mov r1, CA_EDIG
        inc r1
        mov CA_EDIG, r1
.p:     mov r0, #'.'
        jmp ca_append
.x:     ret

; Character r0 on the end of CA_ENT.
ca_append:
        clr r2
        mov r3, CA_ELEN
        addw rr2, #CA_ENT
        mov (rr2)+, r0
        clr r0
        mov @rr2, r0
        mov r0, CA_ELEN
        inc r0
        mov CA_ELEN, r0
        ret

; Delete: the last character keyed.
ca_delete:
        mov r0, CA_KEYING
        cmp r0, #0
        br z, .x
        mov r0, CA_ELEN
        cmp r0, #0
        br z, .x
        dec r0
        mov CA_ELEN, r0
        clr r2
        mov r3, r0
        addw rr2, #CA_ENT
        mov r0, @rr2
        clr r1
        mov @rr2, r1
        cmp r0, #'.'
        br z, .x
        mov r0, CA_EDIG
        dec r0
        mov CA_EDIG, r0
.x:     ret

; +/-: the number keyed, or the result.
ca_sign:
        mov r0, CA_KEYING
        cmp r0, #0
        br z, .res
        mov r0, CA_ELEN         ; nothing keyed yet: no -0
        cmp r0, #0
        br z, .x
        mov r0, CA_ENEG
        xor r0, #1
        mov CA_ENEG, r0
        ret
.res:   mov r0, CA_A + 2
        cmp r0, #0
        br z, .x
        mov r0, CA_A
        xor r0, #1
        mov CA_A, r0
.x:     ret

; An operation key r0: work out what is waiting, then wait with r0.
ca_operation:
        push r0
        mov r0, CA_KEYING
        cmp r0, #0
        br z, .set              ; no number keyed: only the operation changes
        call ca_apply
        mov r0, CA_ERR          ; an error: no operation waits beside the E
        cmp r0, #0
        br z, .set
        pop r0
        ret
.set:   pop r0
        mov CA_OP, r0
        ret

; =: work out what is waiting.
ca_equals:
        mov r0, CA_KEYING
        cmp r0, #0
        br z, .x
        call ca_apply
        clr r0
        mov CA_OP, r0
.x:     ret

; The number keyed into CA_B, then CA_A = CA_A (operation) CA_B, or CA_B if none waits.
ca_apply:
        call ca_parse
        clr r0
        mov CA_KEYING, r0
        mov r0, CA_OP
        cmp r0, #'+'
        br z, .add
        cmp r0, #'-'
        br z, .sub
        cmp r0, #'*'
        br z, .mul
        cmp r0, #'/'
        br z, .div
        movw rr8, #CA_B         ; none: the number keyed
        movw rr10, #CA_A
        jmp ca_copy
.sub:   mov r0, CA_B
        xor r0, #1
        mov CA_B, r0
.add:   call ca_add
        jmp ca_check
.mul:   call ca_mul
        jmp ca_check
.div:   call ca_div
        br nc, ca_check
        mov r0, #1              ; divided by 0
        mov CA_ERR, r0
        ret

; An error if CA_A is too large to show; too small becomes 0.
ca_check:
        mov r0, CA_A + 2
        cmp r0, #0
        br z, .x
        mov r0, CA_A + 1
        cmp r0, #CA_MAXE + 1
        br c, .small
        mov r0, #1
        mov CA_ERR, r0
        ret
.small: cmp r0, #CA_BIAS - 20
        br nc, .x
        movw rr8, #CA_A
        jmp ca_zero
.x:     ret

; The number keyed (CA_ENT, CA_ENEG) into CA_B.
ca_parse:
        movw rr8, #CA_B
        call ca_zero
        mov r0, CA_ENEG
        mov CA_B, r0
        mov r4, #CA_BIAS        ; the exponent
        clr r5                  ; 1 after the point
        clr r6                  ; 1 after the first digit that isn't 0
        movw rr10, #CA_B + 2    ; where the next digit goes
        mov r7, #CA_ND          ; room left
        movw rr2, #CA_ENT
.c:     mov r0, (rr2)+
        cmp r0, #0
        br z, .end
        cmp r0, #'.'
        br nz, .d
        mov r5, #1
        br .c
.d:     sub r0, #'0'
        cmp r6, #0
        br nz, .sig
        cmp r0, #0
        br nz, .first
        cmp r5, #0              ; a 0 before the first digit: after the point it scales
        br z, .c
        dec r4
        br .c
.first: mov r6, #1
.sig:   cmp r5, #0
        br nz, .st
        inc r4                  ; a digit before the point
.st:    cmp r7, #0
        br z, .c
        mov (rr10)+, r0
        dec r7
        br .c
.end:   cmp r6, #0
        br z, .zero
        mov CA_B + 1, r4
        ret
.zero:  movw rr8, #CA_B         ; 0, and never -0
        jmp ca_zero

; ---------------------------------------------------------------- arithmetic
; The number at rr8 = 0.
ca_zero:
        pushw rr8
        clr r0
        mov (rr8)+, r0
        mov r0, #CA_BIAS
        mov (rr8)+, r0
        clr r0
        mov r1, #CA_ND
.z:     mov (rr8)+, r0
        dbnz r1, .z
        popw rr8
        ret

; Copy the number at rr8 to rr10.
ca_copy:
        mov r1, #CA_ND + 2
.c:     mov r0, (rr8)+
        mov (rr10)+, r0
        dbnz r1, .c
        ret

; Swap CA_A and CA_B.
ca_swap:
        movw rr8, #CA_A
        movw rr10, #CA_B
        mov r2, #CA_ND + 2
.s:     mov r0, @rr8
        mov r1, @rr10
        mov (rr8)+, r1
        mov (rr10)+, r0
        dbnz r2, .s
        ret

; Shift the digits of the number at rr8 right r0 places (0-11), zeros in from the left.
ca_shr: cmp r0, #0
        br z, .x
        push r0
        mov r1, CA_ND + 1(rr8)  ; the digit about to drop off
        cmp r1, #0
        br z, .keep
        mov r1, #1
        mov CA_STICKY, r1
.keep:
        movw rr10, rr8
        addw rr10, #CA_ND + 1   ; the last digit
        mov r1, #CA_ND - 1
.m:     movw rr12, rr10
        decw rr12
        mov r2, @rr12
        mov @rr10, r2
        movw rr10, rr12
        dbnz r1, .m
        clr r2
        mov 2(rr8), r2
        pop r0
        dec r0
        br ca_shr
.x:     ret

; Normalise the number at rr8: shift its digits left until d1 isn't 0, one off the exponent
; each place. All zeros: 0.
ca_norm:
        mov r3, #CA_ND
.n:     mov r0, 2(rr8)
        cmp r0, #0
        br nz, .x
        movw rr10, rr8
        addw rr10, #2
        mov r1, #CA_ND - 1
.m:     mov r2, 1(rr10)
        mov (rr10)+, r2
        dbnz r1, .m
        clr r2
        mov @rr10, r2
        mov r0, 1(rr8)
        dec r0
        mov 1(rr8), r0
        dbnz r3, .n
        jmp ca_zero
.x:     ret

; CA_A += CA_B (CA_B is spoilt).
ca_add: clr r0
        mov CA_STICKY, r0
        mov r0, CA_B + 2
        cmp r0, #0
        br nz, .b
        ret
.b:     mov r0, CA_A + 2
        cmp r0, #0
        br nz, .both
        movw rr8, #CA_B
        movw rr10, #CA_A
        jmp ca_copy
.both:  mov r0, CA_A + 1        ; the larger exponent in CA_A
        mov r1, CA_B + 1
        cmp r0, r1
        br nc, .order
        call ca_swap
.order: mov r0, CA_A + 1
        mov r1, CA_B + 1
        sub r0, r1
        cmp r0, #CA_ND
        br c, .shift
        ret                     ; CA_B is too small to change CA_A
.shift: movw rr8, #CA_B
        call ca_shr
        mov r0, CA_A + 1
        mov CA_B + 1, r0
        mov r0, CA_A
        mov r1, CA_B
        cmp r0, r1
        br nz, .diff
        movw rr8, #CA_A + CA_ND + 1  ; the same sign: add, from the last digit
        movw rr10, #CA_B + CA_ND + 1
        clr r2                  ; carry
        mov r3, #CA_ND
.ad:    mov r0, @rr8
        mov r1, @rr10
        add r0, r1
        add r0, r2
        clr r2
        cmp r0, #10
        br c, .st
        sub r0, #10
        inc r2
.st:    mov @rr8, r0
        decw rr8
        decw rr10
        dbnz r3, .ad
        cmp r2, #0
        br z, .x
        movw rr8, #CA_A         ; a carry out: one place right, 1 in front
        mov r0, #1
        call ca_shr
        mov r0, #1
        mov CA_A + 2, r0
        mov r0, CA_A + 1
        inc r0
        mov CA_A + 1, r0
.x:     ret
.diff:  call ca_cmpmag          ; different signs: the smaller magnitude from the larger
        br nz, .ne
        movw rr8, #CA_A
        jmp ca_zero
.ne:    br nc, .sub
        call ca_swap            ; |B| > |A|: B - A, with B's sign
.sub:   movw rr8, #CA_A + CA_ND + 1
        movw rr10, #CA_B + CA_ND + 1
        clr r2                  ; borrow
        mov r3, #CA_ND
.sd:    mov r0, @rr8
        mov r1, @rr10
        add r1, r2
        clr r2
        sub r0, r1
        br nc, .ss
        add r0, #10
        inc r2
.ss:    mov @rr8, r0
        decw rr8
        decw rr10
        dbnz r3, .sd
        mov r0, CA_STICKY       ; digits of the smaller number fell off the end: the true
        cmp r0, #0              ; difference is a little less, so one off the last digit
        br z, .norm             ; (a tie at the display's rounding then rounds down)
        movw rr8, #CA_A + CA_ND + 1
.dec:   mov r0, @rr8
        cmp r0, #0
        br nz, .last
        mov r0, #9
        mov @rr8, r0
        decw rr8
        br .dec
.last:  dec r0
        mov @rr8, r0
.norm:  movw rr8, #CA_A
        jmp ca_norm

; Compare the digits of CA_A and CA_B: Z if equal, else carry set if CA_A's are smaller.
ca_cmpmag:
        movw rr8, #CA_A + 2
        movw rr10, #CA_B + 2
        mov r2, #CA_ND
.c:     mov r0, (rr8)+
        mov r1, (rr10)+
        cmp r0, r1
        br nz, .x
        dbnz r2, .c
.x:     ret

; CA_A x= CA_B.
ca_mul: mov r0, CA_B + 2
        cmp r0, #0
        br z, .zero
        mov r0, CA_A + 2
        cmp r0, #0
        br nz, .go
.zero:  movw rr8, #CA_A
        jmp ca_zero
.go:    mov r0, CA_A            ; the sign
        mov r1, CA_B
        xor r0, r1
        mov CA_A, r0
        mov r0, CA_A + 1        ; the exponent
        mov r1, CA_B + 1
        add r0, r1
        sub r0, #CA_BIAS
        mov CA_A + 1, r0
        movw rr8, #CA_P         ; the product, 24 digits, from 0
        mov r1, #CA_ND * 2
        clr r0
.cl:    mov (rr8)+, r0
        dbnz r1, .cl
        mov r4, #CA_ND - 1      ; i: CA_A's digit, last first
.i:     clr r6                  ; carry
        mov r5, #CA_ND - 1      ; j: CA_B's digit, last first
.j:     clr r8                  ; rr8: P + i + j + 1
        mov r9, r4
        add r9, r5
        inc r9
        addw rr8, #CA_P
        clr r10                 ; r11: A[i]
        mov r11, r4
        addw rr10, #CA_A + 2
        mov r0, @rr10
        mov r11, r0
        clr r12                 ; r3: B[j]
        mov r13, r5
        addw rr12, #CA_B + 2
        mov r3, @rr12
        clr r0                  ; r1 = A[i] x B[j]
        mov r1, r11
        mult rr0, r3
        mov r0, @rr8
        add r1, r0
        add r1, r6
        clr r0                  ; P = t mod 10, carry = t / 10
        mov r3, #10
        div rr0, rr2
        mov @rr8, r2
        mov r6, r1
        dec r5
        cmp r5, #$FF
        br nz, .j
        clr r8                  ; P[i] = carry
        mov r9, r4
        addw rr8, #CA_P
        mov @rr8, r6
        dec r4
        cmp r4, #$FF
        br nz, .i
        movw rr8, #CA_P         ; the top 12 digits, after a leading 0
        mov r0, CA_P
        cmp r0, #0
        br nz, .top
        incw rr8
        mov r0, CA_A + 1
        dec r0
        mov CA_A + 1, r0
.top:   movw rr10, #CA_A + 2
        mov r1, #CA_ND
.cp:    mov r0, (rr8)+
        mov (rr10)+, r0
        dbnz r1, .cp
        ret

; CA_A /= CA_B. Carry set if CA_B is 0 (CA_A is left).
ca_div: mov r0, CA_B + 2
        cmp r0, #0
        br nz, .b
        setc
        ret
.b:     mov r0, CA_A + 2
        cmp r0, #0
        br nz, .go
        clrc
        ret
.go:    mov r0, CA_A            ; the sign
        mov r1, CA_B
        xor r0, r1
        mov CA_A, r0
        mov r0, CA_A + 1        ; the exponent: A's - B's + 1
        mov r1, CA_B + 1
        sub r0, r1
        add r0, #CA_BIAS + 1
        mov CA_A + 1, r0
        clr r0                  ; the dividend W and divisor D: 0, then the digits
        mov CA_W, r0
        mov CA_D, r0
        movw rr8, #CA_A + 2
        movw rr10, #CA_W + 1
        movw rr12, #CA_B + 2
        movw rr2, #CA_D + 1
        mov r4, #CA_ND
.ld:    mov r0, (rr8)+
        mov (rr10)+, r0
        mov r0, (rr12)+
        mov (rr2)+, r0
        dbnz r4, .ld
        movw rr12, #CA_P        ; the quotient's digits, 13
        mov r7, #CA_ND + 1
.q:     clr r6                  ; this digit: how many times D goes into W
.try:   call ca_wcmp
        br c, .put
        call ca_wsub
        inc r6
        br .try
.put:   mov (rr12)+, r6
        movw rr8, #CA_W         ; W x 10
        mov r1, #CA_ND
.sh:    mov r0, 1(rr8)
        mov (rr8)+, r0
        dbnz r1, .sh
        clr r0
        mov @rr8, r0
        dbnz r7, .q
        movw rr8, #CA_P         ; the top 12 digits, after a leading 0
        mov r0, CA_P
        cmp r0, #0
        br nz, .top
        incw rr8
        mov r0, CA_A + 1
        dec r0
        mov CA_A + 1, r0
.top:   movw rr10, #CA_A + 2
        mov r1, #CA_ND
.cp:    mov r0, (rr8)+
        mov (rr10)+, r0
        dbnz r1, .cp
        clrc
        ret

; Compare W and D (13 digits each): carry set if W < D.
ca_wcmp:
        movw rr8, #CA_W
        movw rr10, #CA_D
        mov r2, #CA_ND + 1
.c:     mov r0, (rr8)+
        mov r1, (rr10)+
        cmp r0, r1
        br nz, .x
        dbnz r2, .c
        clrc                     ; equal: not smaller
.x:     ret

; W -= D (13 digits).
ca_wsub:
        movw rr8, #CA_W + CA_ND
        movw rr10, #CA_D + CA_ND
        clr r2
        mov r3, #CA_ND + 1
.s:     mov r0, @rr8
        mov r1, @rr10
        add r1, r2
        clr r2
        sub r0, r1
        br nc, .st
        add r0, #10
        inc r2
.st:    mov @rr8, r0
        decw rr8
        decw rr10
        dbnz r3, .s
        ret

; ---------------------------------------------------------------- display
; The text for CA_A in CA_TXT: ten significant digits at most, rounded, trailing zeros after
; the point dropped. Too small to show is 0.
ca_format:
        movw rr8, #CA_A
        movw rr10, #CA_W
        call ca_copy
        movw rr10, #CA_TXT      ; where the text goes
        mov r0, CA_W + 2
        cmp r0, #0
        jmp z, .zero
        mov r0, CA_W + 1        ; r4: the digits shown
        mov r4, #10
        cmp r0, #CA_BIAS + 1
        br nc, .round
        sub r0, #CA_BIAS - 9    ; 0.x shows 9 + exponent digits
        jmp c, .zero2
        cmp r0, #0
        jmp z, .zero2
        mov r4, r0
.round: cmp r4, #CA_ND
        br nc, .text
        clr r8                  ; round at digit r4: 5 or more carries in
        mov r9, r4
        addw rr8, #CA_W + 2
        mov r0, @rr8
        clr r1
        mov r2, #CA_ND
        sub r2, r4
.zr:    mov (rr8)+, r1          ; that digit and the rest: 0
        dbnz r2, .zr
        cmp r0, #5
        br c, .text
        clr r8
        mov r9, r4
        addw rr8, #CA_W + 2
        mov r2, r4
.up:    decw rr8
        mov r0, @rr8
        inc r0
        cmp r0, #10
        br c, .done
        clr r0
        mov @rr8, r0
        dbnz r2, .up
        mov r0, #1              ; 9.99... rounds up to 10.0
        mov CA_W + 2, r0
        mov r0, CA_W + 1
        inc r0
        mov CA_W + 1, r0
        br .text
.done:  mov @rr8, r0
.text:  mov r0, CA_W + 1        ; rounded up past ten digits: an error
        cmp r0, #CA_MAXE + 1
        br c, .sign
        mov r0, #1
        mov CA_ERR, r0
        mov r0, #'E'
        mov (rr10)+, r0
        br .end
.sign:  mov r0, CA_W
        cmp r0, #0
        br z, .pos
        mov r0, #'-'
        mov (rr10)+, r0
.pos:   movw rr8, #CA_W + 2
        mov r0, CA_W + 1
        cmp r0, #CA_BIAS + 1
        br c, .frac
        sub r0, #CA_BIAS        ; r5: the digits before the point (1-10)
        mov r5, r0
        mov r6, r5
.int:   mov r0, (rr8)+
        add r0, #'0'
        mov (rr10)+, r0
        dbnz r6, .int
        mov r0, #CA_ND          ; the digits after it, to the last that isn't 0
        sub r0, r5
        mov r6, r0
        call ca_tail
        br .end
.frac:  mov r0, #'0'            ; 0.000ddd
        mov (rr10)+, r0
        mov r0, #'.'
        mov (rr10)+, r0
        mov r0, CA_W + 1
        mov r6, #CA_BIAS
        sub r6, r0              ; zeros after the point
        cmp r6, #0
        br z, .digs
        mov r0, #'0'
.zs:    mov (rr10)+, r0
        dbnz r6, .zs
.digs:  mov r6, #CA_ND
        call ca_tail_nopoint
        br .end
.zero2: movw rr10, #CA_TXT
.zero:  mov r0, #'0'
        mov (rr10)+, r0
.end:   clr r0
        mov @rr10, r0
        ret

; The r6 digits from rr8, as text at rr10, with a point first, to the last that isn't 0
; (nothing, not even the point, if they are all 0).
ca_tail:
        call ca_last
        cmp r6, #0
        br z, .x
        mov r0, #'.'
        mov (rr10)+, r0
        br ca_copy_digits
.x:     ret

; The same without the point.
ca_tail_nopoint:
        call ca_last
; r6 digits from rr8 as text at rr10.
ca_copy_digits:
        cmp r6, #0
        br z, .x
.c:     mov r0, (rr8)+
        add r0, #'0'
        mov (rr10)+, r0
        dbnz r6, .c
.x:     ret

; r6 = how many of the r6 digits from rr8 come before the trailing zeros.
ca_last:
        movw rr2, rr8
        clr r7
        clr r1
.l:     cmp r1, r6
        br z, .x
        mov r0, (rr2)+
        inc r1
        cmp r0, #0
        br z, .l
        mov r7, r1
        br .l
.x:     mov r6, r7
        ret

; What the display shows: the error, the number keyed, or the result.
ca_show:
        mov r0, CA_ERR
        cmp r0, #0
        br z, .ok
        movw rr10, #CA_TXT
        mov r0, #'E'
        mov (rr10)+, r0
        clr r0
        mov @rr10, r0
        br .draw
.ok:    mov r0, CA_KEYING
        cmp r0, #0
        br z, .res
        movw rr10, #CA_TXT
        mov r0, CA_ENEG
        cmp r0, #0
        br z, .s
        mov r0, #'-'
        mov (rr10)+, r0
.s:     mov r0, CA_ELEN
        cmp r0, #0
        br nz, .copy
        mov r0, #'0'
        mov (rr10)+, r0
        br .e
.copy:  movw rr8, #CA_ENT
.c:     mov r0, (rr8)+
        cmp r0, #0
        br z, .e
        mov (rr10)+, r0
        br .c
.e:     clr r0
        mov @rr10, r0
        br .draw
.res:   call ca_format
.draw:  jmp ca_draw_display

; The display: CA_TXT right-aligned in small seven-segment digits, a point between two, and
; the operation waiting at the left.
ca_draw_display:
        mov r8, #2
        mov r9, #20
        mov r10, #196
        mov r11, #40
        mov r12, #PAPER
        call box
        mov r0, CA_OP           ; the operation waiting
        cmp r0, #0
        br z, .num
        cmp r0, #'*'
        br nz, .op
        mov r0, #'x'
.op:    mov r4, #6
        mov r5, #CA_DY
        mov r6, #INK
        mov r7, #PAPER
        call draw_char
.num:   movw rr2, #CA_TXT       ; the end of the text
.f:     mov r0, (rr2)+
        cmp r0, #0
        br nz, .f
        decw rr2
        mov r5, #CA_DR - CA_DW  ; the next digit's column
.ch:    cmpw rr2, #CA_TXT
        br z, .x
        decw rr2
        mov r0, @rr2
        cmp r0, #'.'
        br nz, .d
        sub r5, #CA_PT          ; the point: a narrow slot of its own
        mov r8, r5
        add r8, #CA_DW + 3
        mov r9, #CA_DY + CA_DH - 3
        mov r10, #3
        mov r11, #3
        mov r12, #INK
        call box
        br .ch
.d:     pushw rr2
        push r5
        call ca_char
        pop r5
        popw rr2
        sub r5, #CA_DW + 4
        br .ch
.x:     ret

; Draw character r0 ('0'-'9', '-', 'E') as a small seven-segment digit at column r5.
ca_char:
        mov r6, #$40            ; '-': the middle bar
        cmp r0, #'-'
        br z, .segs
        mov r6, #$79            ; 'E'
        cmp r0, #'E'
        br z, .segs
        sub r0, #'0'
        clr r2
        mov r3, r0
        addw rr2, #ca_segs
        mov r6, @rr2
.segs:  movw rr2, #ca_rects
        mov r4, #7
        mov r12, #INK
.seg:   srl r6
        br nc, .next
        mov r0, @rr2
        add r0, r5
        mov r8, r0
        mov r0, 1(rr2)
        add r0, #CA_DY
        mov r9, r0
        mov r0, 2(rr2)
        mov r10, r0
        mov r0, 3(rr2)
        mov r11, r0
        call box
.next:  addw rr2, #4
        dbnz r4, .seg
        ret

; The whole screen.
ca_draw_all:
        movw rr12, #str_ca_title
        call screen
        movw rr12, #str_ca_help
        call help
        mov r8, #0              ; the display's frame
        mov r9, #18
        mov r10, #200
        mov r11, #1
        mov r12, #INK
        call box
        mov r9, #61
        call box
        clr r0
.k:     call ca_draw_key
        inc r0
        cmp r0, #CA_KEYS
        br nz, .k
        jmp ca_show

; Draw key r0 (the cursor's inverted). Keeps r0.
ca_draw_key:
        push r0
        call ca_col             ; r1 = column, r2 = row
        clr r2
        mov r3, r0
.r:     cmp r3, #CA_COLS
        br c, .rc
        sub r3, #CA_COLS
        inc r2
        br .r
.rc:    clr r4                  ; the column's edges
        mov r5, r1
        sll r5
        addw rr4, #ca_kx
        mov r6, @rr4            ; left
        mov r8, r6
        mov r6, 1(rr4)          ; right
        mov r10, r6
        sub r10, r8
        dec r10                 ; a pixel's gap
        mov r9, r2              ; top: (touch row) x 16
        add r9, #CA_TROW
        swap r9
        mov r11, #15
        mov r6, #INK            ; ink, paper
        mov r7, #1
        mov r1, CA_CUR
        cmp r0, r1
        br nz, .pen
        mov r6, #PAPER
        mov r7, #INK
.pen:   mov r12, r7
        call box
        push r6                 ; the label, centred
        push r7
        clr r2
        mov r3, r0
        sll r3
        addw rr2, #ca_labels
        movw rr12, @rr2
        movw rr2, rr12
        clr r1
.n:     mov r0, (rr2)+
        cmp r0, #0
        br z, .w
        add r1, #6
        br .n
.w:     mov r4, r10
        sub r4, r1
        srl r4
        add r4, r8
        mov r5, r9
        add r5, #4
        pop r7
        pop r6
        call draw_string
        mov r6, #INK
        mov r7, #PAPER
        pop r0
        ret

; Each touch column's key column (FF: none).
ca_tcol:
        .db 0, 0, 1, 1, 2, 2, $FF, 3, 3, $FF, 4, 4, 4
; Each key column's left and right edges (touch column edges, about 15.4 pixels each).
ca_kx:  .db 1, 30
        .db 31, 61
        .db 62, 92
        .db 108, 138
        .db 154, 199

ca_codes:
        .db "789/C"
        .db "456*E"
        .db "123-<"
        .db "0.~+="
ca_labels:
        .dw str_ca_7, str_ca_8, str_ca_9, str_ca_div, str_ca_c
        .dw str_ca_4, str_ca_5, str_ca_6, str_ca_mul, str_ca_ce
        .dw str_ca_1, str_ca_2, str_ca_3, str_ca_sub, str_ca_del
        .dw str_ca_0, str_ca_pt, str_ca_neg, str_ca_add, str_ca_eq

; Seven segments for 0-9: bit 0 the top, then clockwise (1 upper right, 2 lower right, 3
; bottom, 4 lower left, 5 upper left), bit 6 the middle.
ca_segs:
        .db $3F, $06, $5B, $4F, $66, $6D, $7D, $07, $7F, $6F
; Each segment's rectangle in the small digit, in bit order: column, row, width, height.
ca_rects:
        .db 0, 0, CA_DW, 3
        .db CA_DW - 3, 0, 3, CA_DH / 2
        .db CA_DW - 3, CA_DH / 2, 3, CA_DH / 2
        .db 0, CA_DH - 3, CA_DW, 3
        .db 0, CA_DH / 2, 3, CA_DH / 2
        .db 0, 0, 3, CA_DH / 2
        .db 0, (CA_DH - 3) / 2, CA_DW, 3

str_ca_title:   .db "CALCULATOR", 0
str_ca_help:    .db "A KEY B DEL C CLEAR M BACK", 0
str_ca_0:       .db "0", 0
str_ca_1:       .db "1", 0
str_ca_2:       .db "2", 0
str_ca_3:       .db "3", 0
str_ca_4:       .db "4", 0
str_ca_5:       .db "5", 0
str_ca_6:       .db "6", 0
str_ca_7:       .db "7", 0
str_ca_8:       .db "8", 0
str_ca_9:       .db "9", 0
str_ca_pt:      .db ".", 0
str_ca_add:     .db "+", 0
str_ca_sub:     .db "-", 0
str_ca_mul:     .db "x", 0
str_ca_div:     .db "/", 0
str_ca_eq:      .db "=", 0
str_ca_c:       .db "C", 0
str_ca_ce:      .db "CE", 0
str_ca_del:     .db "DEL", 0
str_ca_neg:     .db "+/-", 0
