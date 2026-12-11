; Graphics: init, fills, blits, pages (spec section 5 Graphics, section 6 00, 1D, 57).
;
; The DMA has no fill mode: a fill copies the rectangle onto itself with every pen mapped to
; one colour (DMPL 00, 55, AA or FF).

; Run the DMA with control r0 and wait for it, with every interrupt but the DMA's masked;
; then the masks and the interrupt enable come back and latched requests are taken.
dma_run:
        push PS1
        push IE0
        push IE1
        di
        mov IE0, #$80
        mov IE1, #0
        mov DMC, r0
        halt
        bclr IR0, #7
        pop IE1
        pop IE0
        pop PS1
        ret

; dma_run for the raw services, cheaper (as the console's are): DMC = 81 (dma_raw81, 5C) or
; 0093 (dma_raw_blit, 60, 61). Keeps every register.
dma_raw81:
        push PS1
        pushw IE0               ; IE0 and IE1
        di
        movw IE0, #$8000
        mov DMC, #$81
        br dma_raw_wait
dma_raw_blit:
        push PS1
        pushw IE0
        di
        movw IE0, #$8000
        mov DMC, ZP_BLIT_DMC
dma_raw_wait:
        halt
        bclr IR0, #7
        popw IE0
        pop PS1
        ret

; Timing (spec: a cart's speed follows the service costs, so ours match the console's): `call
; spin` then `.db n` waits a fixed cost plus n loops. Keeps every register and the flags.
spin:   push PS1
        pushw rr0
        pushw rr2
        movw rr2, SP
        movw rr0, 5(rr2)        ; the return address: the count
        incw rr0
        movw 5(rr2), rr0        ; return past it
        decw rr0
        mov r0, @rr0
.loop:  dbnz r0, .loop
        popw rr2
        popw rr0
        pop PS1
        ret

; Fill a rectangle: column r8, row r9, width r10, height r11 (both non-zero), colour r12
; (0-3), page r13 (0 or 1). DMPL is put back. Keeps every register.
fill_rect:
        call spin
        .db 18
        pushw rr0
        push DMPL
        mov DMY1, r8
        mov DMX1, r9
        mov DMY2, r8
        mov DMX2, r9
        mov r0, r10
        dec r0
        mov DMDY, r0
        mov r0, r11
        dec r0
        mov DMDX, r0
        clr r0
        mov r1, r12
        and r1, #3
        mult rr0, #$55
        mov DMPL, r1
        clr r0
        cmp r13, #0
        br z, .page
        mov r0, #3
.page:  mov DMVP, r0
        mov DMBR, #4            ; any image bank: every pen maps to one colour
        mov r0, #$83            ; opaque, from an image bank
        call dma_run
        pop DMPL
        popw rr0
        ret

; A whole page (r13) in colour r12. Keeps every register.
fill_page:
        pushw rr8
        pushw rr10
        movw rr8, #0
        movw rr10, #$C8A0       ; 200 x 160
        call fill_rect
        popw rr10
        popw rr8
        ret

; ---------------------------------------------------------------- 00 graphics init
; Out: rr8 = 0000, rr10 = C8A0; everything else kept.
svc_gfx_init:
        call spin
        .db 35
        pushw rr0
        pushw rr12
        mov LCH, #$07
        mov LCV, #$27
        clr r12
        clr r13
        call fill_page
        inc r13
        call fill_page
        mov DMPL, #$E4
        mov LCDC, #$B0
        mov r0, #$83
        mov BLIT_DMC, r0
        clr r0
        mov SHOWN_PAGE, r0
        movw rr0, #0
        movw TEXT_COL, rr0      ; cursor 0, 0
        movw TEXT_WIN, rr0      ; window 0, 0, 200, 160
        movw rr0, #$C8A0
        movw TEXT_WIN + 2, rr0
        clr r8
        call font_mode
        mov r0, #$C0
        mov TEXT_ATTR, r0
        clr r0
        mov TEXT_FLAGS, r0
        mov DELAY_WAIT, r0
        mov DISPLAY_STATE, r0
        mov DISPLAY_STATE + 1, r0
        mov PAGE_BOOK, r0
        mov CROSS_SLOT, r0
        call svc_systimer_restart2
        movw rr8, #0
        movw rr10, #$C8A0
        popw rr12
        popw rr0
        clrc
        ret

; ---------------------------------------------------------------- fills
; 1B: fill page (r8 bit 4) with colour r8 bits 0-1.
svc_fill_screen:
        call spin
        .db 1
        pushw rr12
        mov r12, r8
        mov r13, r8
        swap r13
        and r13, #1
        call fill_page
        popw rr12
        ret

; 28, 29: clear page 0 or 1 to pen 0.
svc_clear_page0:
        pushw rr12
        clr r13
        br clear_page
svc_clear_page1:
        pushw rr12
        mov r13, #1
clear_page:
        clr r12
        call fill_page
        popw rr12
        ret

; 2E: fill the rectangle r8, r9, r10 x r11 with colour r12 bits 0-1 on page r12 bit 4.
svc_fill_rect:
        call spin
        .db 4
        pushw rr12
        mov r13, r12
        swap r13
        and r13, #1
        call fill_rect_checked
        popw rr12
        ret

; 23: clear the rectangle r8, r9, r10 x r11 on the shown page, if r10 and r11 aren't 0.
svc_clear_rect:
        pad 5                   ; timing parity (conformance/23)
        cmp r10, #0
        br z, .no
        cmp r11, #0
        br z, .no
        pushw rr12
        clr r12
        mov r13, SHOWN_PAGE
        call fill_rect
        popw rr12
        ret
.no:    pad 8
        ret

fill_rect_checked:
        cmp r10, #0
        br z, .no
        cmp r11, #0
        br z, .no
        jmp fill_rect
.no:    ret

; ---------------------------------------------------------------- copies within VRAM
; 20: copy column r8, row r9, r10 x r11 to column r12, row r13 on the shown page, opaque.
svc_copy_shown:
        pad 8                  ; timing parity (conformance/20)
        pushw rr0
        mov r0, SHOWN_PAGE
        cmp r0, #0
        br z, .p
        mov r0, #3
.p:     mov DMVP, r0
        mov DMY1, r8
        mov DMX1, r9
        mov DMY2, r12
        mov DMX2, r13
        mov r0, r10
        dec r0
        mov DMDY, r0
        mov r0, r11
        dec r0
        mov DMDX, r0
        mov r0, #$81
        call dma_run
        bset TEXT_FLAGS, #6     ; as the spec's 20 entry
        popw rr0
        ret

; 5C: as 20 with the arguments in r0-r5 and the pages as DMVP already selects them. r2 and r3
; come back one less (spec, 5C).
svc_copy_raw:
        mov DMY1, r0
        mov DMX1, r1
        mov DMY2, r4
        mov DMX2, r5
        dec r2
        mov DMDY, r2
        dec r3
        mov DMDX, r3
        jmp dma_raw81

; ---------------------------------------------------------------- 1D draw image
; Arguments in register-file 08-0F whatever the caller's PS0 (pattern B): column, row, sheet
; line, position, width, height, sheet bank, flags. See the spec's entry.
BLIT_MF = 14
svc_blit:
        call spin
        .db 12
        push PS0
        mov PS0, #BLIT_PS0      ; r0-r7 = the arguments; r8-r15 = this service's
        push DMPL
        mov DMY2, r0
        mov DMX2, r1
        mov r8, r4
        dec r8
        mov DMDY, r8
        mov r8, r5
        dec r8
        mov DMDX, r8
        mov DMBR, r6
        mov r9, #$83            ; DMC: from an image bank, opaque
        bbc r7, #0, .opaque
        mov r9, #$82
.opaque:
        bbc r7, #6, .nomirror   ; mirrored: from the last line backwards
        add r2, r4
        dec r2
        or r9, #$10
        cyc BLIT_MF             ; timing parity (conformance/1d): mirrored or flipped, once
.nomirror:
        bbc r7, #7, .noflip     ; flipped: from the last position backwards
        add r3, r5
        dec r3
        or r9, #$08
        bbs r7, #6, .noflip
        cyc BLIT_MF - 6
.noflip:
        mov DMY1, r2
        mov DMX1, r3
        mov r8, r7              ; palette shift: DMPL shifted left 2 bits per count
        swap r8
        and r8, #3
        br z, .norot
        mov r10, DMPL
.rot:   sll r10
        sll r10
        dec r8
        br nz, .rot
        mov DMPL, r10
.norot: bbc r7, #3, .nosil      ; silhouette: transparent, all pen 0
        mov r9, #$82
        bbc r7, #6, .sm
        or r9, #$10
.sm:    bbc r7, #7, .sf
        or r9, #$08
.sf:    mov DMPL, #0
.nosil: mov r8, r7              ; page: the shown one (bit 2), else bit 1
        srl r8
        and r8, #1
        bbc r7, #2, .page
        mov r8, SHOWN_PAGE
.page:  cmp r8, #0
        br z, .p0
        mov r8, #3
.p0:    mov DMVP, r8
        bset TEXT_FLAGS, #6
        mov r8, #1
        mov BLIT_SAVE, r8
        push r0
        mov r0, CROSS_SLOT      ; armed by 73: this one blit reads the other slot
        mov r11, r0
        cmp r11, #0
        br z, .run
        xor P3, #$C0
.run:   mov r0, r9
        call dma_run
        cmp r11, #0
        br z, .ran
        xor P3, #$C0
        clr r0
        mov CROSS_SLOT, r0
.ran:   pop r0
        pop DMPL
        and r7, #$C0
        pop PS0
        ret

; ---------------------------------------------------------------- pages and palette
; 57: flip the shown page. r0 = the page now shown, r10 = DMVP for the hidden one.
svc_flip:
        pad 1                  ; timing parity (conformance/57)
        mov r0, LCDC
        xor r0, #$40
        mov LCDC, r0
        bbs r0, #6, .p1
        clr r0
        mov r10, #3
        br .set
.p1:    mov r0, #1
        clr r10
.set:   mov SHOWN_PAGE, r0
        mov PAGE_BOOK, r0
        ret

; 54: show page 1. 55: show page 0.
svc_show1:
        mov ZP_SHOWN, #1
        mov LCDC, #$F0
        ret
svc_show0:
        mov ZP_SHOWN, #0
        mov LCDC, #$B0
        ret

; 53: DMPL back to E4.
svc_palette_reset:
        mov DMPL, #$E4
        ret

; 21, 24, 25: every pen draws colour r3 (0 -> 00, 1 -> 55, 2 -> AA, other -> FF). r3 is
; left holding the palette byte.
svc_solid_palette:
        cmp r3, #3
        br c, .pick
        mov r3, #3
.pick:  push r2
        clr r2
        mult rr2, #$55
        pop r2
        mov DMPL, r3
        nop                     ; timing parity
        nop
        nop
        nop
        clrc
        ret

; 2C: r8 = 0 sets 0093 bit 0, else clears it.
svc_transparency:
        cmp r8, #0
        br nz, .clr
        bset BLIT_DMC, #0
        ret
.clr:   bclr BLIT_DMC, #0
        ret

; 6C, 6D: page bookkeeping.
svc_page_book0:
        push r0
        clr r0
        br page_book
svc_page_book1:
        push r0
        mov r0, #1
page_book:
        mov PAGE_BOOK, r0
        pop r0
        ret

; 66: mark "inside a graphics call".
svc_gfx_flag:
        bset TEXT_FLAGS, #6
        ret
