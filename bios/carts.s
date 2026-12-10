; Finding the carts (kernel bank 3): which slots hold a runnable cart (spec 2.1).

; Find the carts: a header (TigerDMGC at +5, and the checksum) in bank 20, 40 or 80 of each
; slot. Sets 017C-017E (spec 1.6, 2.1).
detect_carts:
        clr r0
        mov CART_PRESENT, r0
        mov SLOT1_BANK, r0
        mov SLOT2_BANK, r0
        call p3_slot1            ; slot 1
        call find_header
        br nc, .s2
        mov SLOT1_BANK, r0
        call header_flags
        bbc r1, #0, .s1flag
        bset r4, #0
.s1flag:
        bbc r1, #2, .s2pre
        bset r4, #3
.s2pre: mov r5, CART_PRESENT
        or r5, r4
        mov CART_PRESENT, r5
.s2:    call p3_slot2            ; slot 2
        call find_header
        br nc, .done
        mov SLOT2_BANK, r0
        call header_flags
        clr r4
        bbc r1, #1, .s2flag
        bset r4, #1
.s2flag:
        bbc r1, #2, .s2set
        bset r4, #4
.s2set: mov r5, CART_PRESENT
        or r5, r4
        mov CART_PRESENT, r5
        bbs r5, #0, .done       ; slot 2 the only runnable one
        bbc r5, #1, .done
        bset r5, #2
        mov CART_PRESENT, r5
.done:  call p3_slot1
        ret

; r1 = the header flags of the bank in r0 (mapped at MMU2), r4 = 0.
header_flags:
        mov MMU2, r0
        mov r1, $4004
        clr r4
        ret

; Look for a valid header in banks 20, 40, 80 of the selected slot: carry set and r0 = its
; bank if found.
find_header:
        mov r0, #$20
.bank:  mov MMU2, #4            ; a kernel bank first, so an empty slot can't show the last cart
        mov MMU2, r0
        movw rr2, #$4005
        movw rr4, #magic
        mov r6, #9
.cmp:   mov r1, (rr2)+
        mov r7, (rr4)+
        cmp r1, r7
        br nz, .next
        dbnz r6, .cmp
        mov r1, $401A           ; ([1A] + [1B]) xor A5 = [1C]
        mov r7, $401B
        add r1, r7
        xor r1, #$A5
        mov r7, $401C
        cmp r1, r7
        br z, .yes
.next:  sll r0
        br nc, .bank
        clrc
        ret
.yes:   setc
        ret

magic:  .db "TigerDMGC"         ; carts carry it in their header (spec 2.1); never shown

