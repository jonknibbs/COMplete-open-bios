; The link port (spec 3.5 and section 6, "Sound and link"): services 3C-40 and the default
; UART handler. Two rings in RAM, each a base, a size and read/write pointers (words); equal
; pointers mean empty, so a ring holds size - 1 bytes.

; ---------------------------------------------------------------- 3C, 3D, 3E: in kernel bank 8 (far2)
svc_uart_init:
        far2 uart_init_far
svc_link_open:
        far2j link_open_far
svc_link_reset:
        far2 link_reset_far

; ---------------------------------------------------------------- 3F send byte
; r0: straight to URTT if idle, else queued. Carry set: the ring is full, r0 dropped. When a
; queued byte goes out, r0 returns it.
svc_link_send:
        push PS1
        di
        pushw rr2
        pushw rr4
        movw rr2, TX_WRITE
        movw rr4, TX_READ
        cmpw rr2, rr4
        br nz, .queue
        bbc URTS, #1, .queue
        mov URTT, r0
        br .ok
.queue: pushw rr6
        movw rr6, #0
        call ring_next
        movw rr4, TX_READ
        cmpw rr2, rr4
        br z, .full
        cyc 140                 ; timing parity (conformance/3f)
        movw rr4, TX_WRITE
        mov @rr4, r0
        movw TX_WRITE, rr2
        bbc URTS, #1, .ok6
        call tx_next
.ok6:   popw rr6
.ok:    popw rr4
        popw rr2
        pop PS1
        clrc
        ret
.full:  popw rr6
        popw rr4
        popw rr2
        pop PS1
        setc
        ret

; The oldest queued byte to URTT, and in r0 (3F returns it there, as observed:
; conformance/3f.toml). Uses rr2-rr6.
tx_next:
        movw rr2, TX_READ
        mov r0, @rr2
        mov URTT, r0
        movw rr6, #0
        call ring_next
        movw TX_READ, rr2
        ret

; ---------------------------------------------------------------- 40 receive byte
; Carry clear and r0 = the oldest received byte; carry set if there is none.
svc_uart_receive:
        pushw rr2
        pushw rr4
        pushw rr6
        movw rr2, RX_READ
        movw rr4, RX_WRITE
        cmpw rr2, rr4
        br z, .none
        mov r0, @rr2
        movw rr6, #2
        call ring_next
        movw RX_READ, rr2
        popw rr6
        popw rr4
        popw rr2
        clrc
        ret
.none:  popw rr6
        popw rr4
        popw rr2
        setc
        ret

; rr2 + 1, back to the ring's base at base + size. rr6 = 0 the transmit ring, 2 the receive
; ring. Uses rr4.
ring_next:
        incw rr2
        movw rr4, TX_BASE(rr6)
        subw rr2, rr4
        movw rr4, TX_SIZE(rr6)
        cmpw rr2, rr4
        br nz, .in
        movw rr2, #0
.in:    movw rr4, TX_BASE(rr6)
        addw rr2, rr4
        ret

; ---------------------------------------------------------------- the UART handler
; Called on the interrupted code's registers; works on bank 28 (its r0-r7 only: carts keep
; data in its r8-r15, spec 1.5). Lives in kernel bank 2, so it works with any MMU2.
;
; Carts that put their own handler in front of this one do these first three instructions
; themselves and jump to [0100] + 8 (spec 3.5, "Entering at + 8"), so they must take exactly
; 8 bytes and leave: PS0 pushed, bank 28 (PS0 bits 0-2 kept), r7 = URTS, the only read of it.
uart_irq:
        push PS0                        ; 2 bytes
        movm PS0, #$07, #UART_PS0       ; 4
        mov r7, URTS                    ; 2
uart_irq8:                              ; + 8: s in r7, URTS not read again
        .if uart_irq8 - uart_irq != 8
        .error "the UART handler's + 8 entry must be 8 bytes in"
        .endif
        mov r1, r7
        mov r0, r1
        and r0, #$1F
        br z, .out
        mov r0, r1
        and r0, #3
        cmp r0, #3
        br nz, .rx
        bclr IR0, #3            ; both served by this run
.rx:    bbc r1, #0, .tx
        movw rr2, RX_WRITE
        movw rr6, #2
        call ring_next
        mov r0, URTR
        movw rr4, RX_READ
        cmpw rr2, rr4
        br z, .tx               ; full: the byte is dropped
        movw rr4, RX_WRITE
        mov @rr4, r0
        movw RX_WRITE, rr2
.tx:    bbc r1, #1, .err
        movw rr2, TX_READ
        movw rr4, TX_WRITE
        cmpw rr2, rr4
        br z, .err
        call tx_next
.err:   and r1, #$1C
        br z, .out
        mov r0, #EV_UART
        clr r1
        call event_post
.out:   pop PS0
        ret

; ---------------------------------------------------------------- 41, 42 control lines
; 41: P3 bit 0 = r0 bit 0 (DTR), bit 1 = r0 bit 1 (RTS); other P3 bits and every register kept.
svc_lines_write:                ; bit by bit: each P3 write is one instruction (carry kept). DTR
        bmov BF, r0, #0         ; then RTS, a few cycles apart (spec question: does the console
        bmov P3, #0, BF         ; change both in one write?)
        bmov BF, r0, #1
        bmov P3, #1, BF
        ret

; 42: r0 bit 0 = P3 bit 2 (far end's DTR), bit 1 = P3 bit 3 (far end's RTS); r0 bits 2-7 kept.
svc_lines_read:
        bmov BF, P3, #2
        bmov r0, #0, BF
        bmov BF, P3, #3
        bmov r0, #1, BF
        clrc                    ; carry clear, as on the console
        ret

; ---------------------------------------------------------------- kernel bank 8 (after sound.s's)
        .data
; ---------------------------------------------------------------- 3C UART init
; r0 bits 0-2 rate index (Timer0), bits 3-5 frame format. Out: r0 = URTC, r2:r3 = 00:2i+1,
; r7 = r0.
uart_init_far:
        mov URTC, #0
        mov r7, r0
        clr r2
        mov r3, r0
        and r3, #7
        sll r3
        mov r0, uart_rates(rr2)
        mov TM0D, r0
        mov r0, uart_rates + 1(rr2)
        mov TM0C, r0
        inc r3
        mov r0, r7
        srl r0
        srl r0
        srl r0
        and r0, #7
        mov URTC, r0
        ret

uart_rates:                     ; TM0D, TM0C per rate index
        .db $0F, $80, $20, $80, $41, $80, $80, $80, $10, $81, $07, $80, $21, $81, $21, $81

; ---------------------------------------------------------------- 3D open link
; r0 flags (spec table); rr2/rr8 transmit buffer and size, rr4/rr10 receive buffer and size.
; Out: rr2, rr8, rr10 (spec); r0 = URTC as written, the frame bits included (spec, 3D).
link_open_far:
        push PS1
        di
        bbc r0, #2, .rx
        bclr LINK_FLAGS, #3
        bbs r0, #3, .txown
        movw rr2, #TX_RING
        movw rr8, #8
        br .txset
.txown: bset LINK_FLAGS, #3
.txset: movw TX_BASE, rr2
        movw TX_SIZE, rr8
        movw TX_READ, rr2
        movw TX_WRITE, rr2
.rx:    bbc r0, #4, .vec
        bclr LINK_FLAGS, #4
        bbs r0, #5, .rxown
        movw rr10, #8
        movw rr2, #RX_RING
        br .rxset
.rxown: bset LINK_FLAGS, #4
.rxset: movw RX_BASE, rr4
        movw RX_SIZE, rr10
        movw RX_READ, rr4
        movw RX_WRITE, rr4
.vec:   bbc r0, #6, .flags      ; bit 6: bit 7 set puts rr2 in the vector; clear leaves the
        bclr LINK_FLAGS, #2     ;   vector as it is (spec, 3D)
        bbc r0, #7, .flags
        bset LINK_FLAGS, #2
        movw VEC_UART, rr2
.flags: and LINK_FLAGS, #$FC
        or LINK_FLAGS, r0
        bmov BF, r0, #1         ; receive enable -> URTC bit 3
        bbs r0, #0, .t
        mov r0, URTC
        and r0, #$E7
        br .r
.t:     mov r0, URTC            ; transmit enable -> URTC bit 4
        and r0, #$E7
        bset r0, #4
.r:     bmov r0, #3, BF
        mov URTC, r0            ; r0 = the whole of URTC (spec, 3D: frame bits not masked)
        btst r0, #$18
        br z, .out
        mov IE0, #$08           ; the UART the only IE0 source, and a request raised now
        mov IR0, #$08
.out:   pop PS1
        jmp far2_ret

; ---------------------------------------------------------------- 3E reset rings
link_reset_far:
        cyc 39                  ; timing parity (conformance/3e)
        push PS1
        di
        pushw rr2
        movw rr2, #TX_RING
        bbc LINK_FLAGS, #3, .tx
        movw rr2, TX_BASE
.tx:    movw TX_READ, rr2
        movw TX_WRITE, rr2
        movw rr2, #RX_RING
        bbc LINK_FLAGS, #4, .rx
        movw rr2, RX_BASE
.rx:    movw RX_READ, rr2
        movw RX_WRITE, rr2
        popw rr2
        pop PS1
        ret

        .program
