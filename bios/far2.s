; Services that run at MMU2 (4000-5FFF) in kernel bank 5, through `far2` stubs (gate.s) or
; the short `far2s` stubs of graphics2.s. Code here must not read cart pointers in 4000-5FFF.

far2_start:

; Timing parity (docs/plan.md phase 5; conformance/*.toml): cycles added per unit of work.
TILE_PAD = 99                   ; 1C, per tile
FILL_C1 = 14
FILL_C2 = 10
FILL_C3 = 10
FILL_PAD = 190                  ; 26, 27
CWC_PAD = 324                   ; 69
CWC_ROWS_PAD = 130              ; 69, the rows above (0088 not 0)
CLC_PAD = 99                    ; 6A
CLR_FILL_PAD = 112              ; 69, 6A, each rectangle not empty
RLE_OTHER_PAD = 207             ; 70
BLIT_OTHER_PAD = 95             ; 71
WIN_PAD = 10                     ; 11
ATTR_PAD = 0                    ; 19
CEOL_PAD = 24                    ; 14
CEOW_PAD = 336                    ; 16

; ================================================================ graphics (spec 6, Graphics)
; The services below draw with the DMA through dma_run (graphics.s, bank 2), which masks every
; interrupt but the DMA's for each transfer and restores the masks after it.

; ---------------------------------------------------------------- the blit core (64)
; Column r0, row r1, sheet line r2, position r3, width r4, height r5, sheet bank r6, flags r7
; (as 1D's r15). Out: r7 = flags AND C0; r2 = r2 + r4 - 1 when mirrored, r3 = r3 + r5 - 1
; when flipped; others kept. Leaves 0091 = 0089, 0092 = the DMPL it started from, 0096 = 0,
; DMPL as it was. After the DMA, cross-slot drawing (0207) is disarmed and the slot swapped.
core:
        pushw rr8
        push r10
        push DMPL
        mov ZP_BLIT_BANK, ZP_FONT_BANK
        mov ZP_BLIT_PAL, DMPL
        clr ZP_BLIT_SAVE
        mov DMY2, r0
        mov DMX2, r1
        mov r8, r4
        dec r8
        mov DMDY, r8
        mov r8, r5
        dec r8
        mov DMDX, r8
        mov DMBR, r6
        mov r9, #$83            ; from an image bank, opaque
        bbc r7, #0, .opaque
        mov r9, #$82
.opaque:
        bbc r7, #6, .nomirror   ; mirrored: from the last line backwards
        add r2, r4
        dec r2
        or r9, #$10
.nomirror:
        bbc r7, #7, .noflip     ; flipped: from the last position backwards
        add r3, r5
        dec r3
        or r9, #$08
.noflip:
        mov DMY1, r2
        mov DMX1, r3
        mov r8, r7              ; palette rotation: DMPL shifted left 2 bits per count
        swap r8
        and r8, #3
        br z, .norot
        mov r10, DMPL
.rot:   sll r10
        sll r10
        dec r8
        br nz, .rot
        mov DMPL, r10
.norot: bbc r7, #3, .nosil      ; silhouette: transparent, every pen colour 0
        and r9, #$FE
        mov DMPL, #0
.nosil: mov r8, r7              ; page: the shown one (bit 2), else bit 1
        srl r8
        and r8, #1
        bbc r7, #2, .page
        mov r8, ZP_SHOWN
.page:  cmp r8, #0
        br z, .p0
        mov r8, #3
.p0:    mov DMVP, r8
        mov r8, r0
        mov r0, r9
        call dma_run
        mov r0, CROSS_SLOT      ; cross-slot drawing armed (73): disarm it, swap slots back
        cmp r0, #0
        br z, .ran
        call slot_after
.ran:   mov r0, r8
        pop DMPL
        and r7, #$C0
        pop r10
        popw rr8
        ret

; After a blit-core DMA: if cross-slot drawing is armed, disarm it and swap slots.
slot_after:
        push r0
        mov r0, CROSS_SLOT
        cmp r0, #0
        br z, .no
        clr r0
        mov CROSS_SLOT, r0
        xor P3, #$C0
.no:    pop r0
        ret

; A solid fill through the core: column r0, row r1, width r4, height r5, page flags r7, with
; DMPL already solid. Changes r2, r3, r6, r7.
fill_core:
        mov r2, r0
        mov r3, r1
        mov r6, #4              ; any image bank: every pen maps to one colour
        jmp core

; A clear as 23's: colour 0, column r0, row r1, width r4, height r5, page flags r7; nothing
; if the width or height is 0. 009A = DMPL either way. Changes r2, r3, r6, r7.
clear23:
        mov ZP_CELL_STEP, DMPL
        cmp r4, #0
        br z, .no
        cmp r5, #0
        br z, .no
        push DMPL
        mov DMPL, #0
        call fill_core
        pop DMPL
.no:    ret

; ---------------------------------------------------------------- 1C tile window
; Flags r8, sheet line r10, position r11, tile width r12, height r13, bank r14: tiles over the
; text window, the last tile of a band and the last band cut to it. Keeps every register.
tile:
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr6
        pushw rr12
        pushw rr14
        bset ZP_TEXT_FLAGS, #6
        mov ZP_TILE_FLAGS, r8
        mov r2, r10
        mov r3, r11
        mov r6, r14
        cmp r12, $84            ; tile width and height at most the window's
        br ule, .w
        mov r12, $84
.w:     cmp r13, $85
        br ule, .h
        mov r13, $85
.h:     mov ZP_CELL_STEP, r12
        mov r1, $83             ; row
        mov r15, $85            ; rows left
.band:  cmp r15, #0
        br z, .done
        mov r5, r13
        cmp r5, r15
        br ule, .bh
        mov r5, r15
.bh:    mov r0, $82             ; column
        mov r14, $84            ; columns left
.tile:  cmp r14, #0
        br z, .next
        mov r4, r12
        cmp r4, r14
        br ule, .tw
        mov r4, r14
.tw:    cyc TILE_PAD            ; timing parity: about 600 cycles a tile (spec 1C)
        mov r7, ZP_TILE_FLAGS
        call core               ; r2, r3 carry on from tile to tile when mirrored or flipped
        add r0, r4
        sub r14, r4
        br .tile
.next:  add r1, r5
        sub r15, r5
        br .band
.done:  popw rr14
        popw rr12
        popw rr6
        popw rr4
        popw rr2
        popw rr0
        ret

; ---------------------------------------------------------------- 26, 27 fill rectangle
; Column r8, row r9, colour r11, page r13 (0 or not); 27: width r10, height r12; 26: width
; r12, height r10. Keeps every register.
fill26:
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr6
        mov r4, r12
        mov r5, r10
        br fill_wh
fill27:
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr6
        mov r4, r10
        mov r5, r12
        nops 2                  ; 27 costs a little more than 26 (conformance/27)
fill_wh:
        cyc FILL_PAD            ; timing parity (conformance/26, 27)
        bset ZP_TEXT_FLAGS, #6
        mov r0, r8
        mov r1, r9
        clr r7
        cmp r13, #0
        br z, .p
        mov r7, #2
.p:     push DMPL
        mov r3, r11             ; 0 -> 00, 1 -> 55, 2 -> AA, other -> FF
        cmp r3, #3
        br c, .c
        mov r3, #3
.c:     cmp r3, #1              ; timing parity (conformance/26, 27): the console's fill costs
        br c, .k                ;   more for colours 1, 2 and 3
        br z, .k1
        cmp r3, #2
        br z, .k2
        cyc FILL_C3
        br .k
.k2:    cyc FILL_C2
        br .k
.k1:    cyc FILL_C1
.k:     clr r2
        mult rr2, #$55
        mov DMPL, r3
        call fill_core
        pop DMPL
        popw rr6
        popw rr4
        popw rr2
        popw rr0
        ret

; ---------------------------------------------------------------- 22 invert rectangle
; Column r8, row r9, width r10, height r11 of the shown page: copied to the hidden page with
; the pens reversed, then back (one column and one row less). Keeps every register.
invert:
        cyc 37                  ; timing parity (conformance/22)
        pushw rr0
        pushw rr2
        bset ZP_TEXT_FLAGS, #6
        mov ZP_BLIT_BANK, DMPL  ; 0091 = DMPL
        mov r1, DMPL            ; r2 = DMPL with its four pens in reverse order: swap the
        swap r1                 ; nibbles, then the two pens within each
        mov r2, r1
        and r1, #$33
        sll r1
        sll r1
        and r2, #$CC
        srl r2
        srl r2
        or r2, r1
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
        mov r1, #2              ; shown page 0: 0 -> 1, then 1 -> 0
        mov r3, #1
        mov r0, ZP_SHOWN
        cmp r0, #0
        br z, .p
        mov r1, #1
        mov r3, #2
.p:     mov DMVP, r1
        push DMPL
        mov DMPL, r2
        mov r0, #$81
        call dma_run
        pop DMPL
        mov DMVP, r3
        mov r1, r10
        sub r1, #2
        mov DMDY, r1
        mov r1, r11
        sub r1, #2
        mov DMDX, r1
        call dma_run
        popw rr2
        popw rr0
        ret

; ---------------------------------------------------------------- 58 copy between pages
; Source column r8, row r9, width r10, height r11, destination column r12, row r13, palette
; rotation r14 (not 0: once), flags r15 (0 source page 1, 1 destination page 1, 2 mirror,
; 3 flip). Opaque. Keeps every register.
page_copy:
        pushw rr0
        pushw rr2
        bset ZP_TEXT_FLAGS, #6
        push DMPL
        cmp r14, #0
        br z, .norot
        mov r0, DMPL
        sll r0
        sll r0
        mov DMPL, r0
.norot: mov r0, r15
        and r0, #3
        mov DMVP, r0
        mov r1, #$81
        mov r2, r8
        bbc r15, #2, .nomirror
        add r2, r10
        dec r2
        or r1, #$10
.nomirror:
        mov r3, r9
        bbc r15, #3, .noflip
        add r3, r11
        dec r3
        or r1, #$08
.noflip:
        mov DMY1, r2
        mov DMX1, r3
        mov DMY2, r12
        mov DMX2, r13
        mov r0, r10
        dec r0
        mov DMDY, r0
        mov r0, r11
        dec r0
        mov DMDX, r0
        mov r0, r1
        call dma_run
        pop DMPL
        popw rr2
        popw rr0
        ret

; ---------------------------------------------------------------- 5B page refresh
; Clear the hidden page, copy source column r0, row r1, width r2, height r3 of the shown page
; to column r4, row r5 of it, and show it. Out: r2, r3 one less.
page_refresh:
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr6
        bset ZP_TEXT_FLAGS, #6
        clr r0
        clr r1
        movw rr4, #$C8A0
        mov r7, ZP_SHOWN        ; page flags: bit 1 = the hidden page
        xor r7, #1
        sll r7
        call clear23
        popw rr6
        popw rr4
        popw rr2
        popw rr0
        push r6
        mov r6, #2              ; page 0 shown: 0 -> 1
        cmp ZP_SHOWN, #0
        br z, .p
        mov r6, #1
.p:     mov DMVP, r6
        mov DMY1, r0
        mov DMX1, r1
        mov DMY2, r4
        mov DMX2, r5
        dec r2
        mov DMDY, r2
        dec r3
        mov DMDX, r3
        push r0
        mov r0, #$81
        call dma_run
        pop r0
        xor LCDC, #$40
        xor ZP_SHOWN, #1
        pop r6
        ret

; ---------------------------------------------------------------- 62, 63 page 1 tiles
; Page 1 as 448 tiles of 8 x 8: screen columns 0-175 in bands of 8 columns, each band's 20
; tiles top to bottom, then rows 0-63 of columns 176-183. Tile t goes to extended-RAM
; surface line 128 + 8 (t / 32), position 8 (t mod 32): E000-FBFF, as the console's BIOS
; does it (conformance/63.toml; the spec's entry says t + 16, see its Questions). 63 saves,
; 62 restores. Keeps every register.
page1_save:
        pushw rr0
        clr r0
        mov DISPLAY_STATE + 1, r0  ; 0203 = 0
        mov r0, #$87            ; VRAM page 1 to extended RAM, opaque
        br page1_tiles
page1_restore:
        pushw rr0
        mov r0, #$85            ; extended RAM to VRAM page 1, opaque
page1_tiles:
        pushw rr2
        pushw rr4
        clr r2                  ; screen column
        clr r3                  ; screen row
        mov r4, #128            ; surface line (128: E000, with the 8 KiB wrap)
        clr r5                  ; surface position
        mov DMDX, #7
        mov DMDY, #7
        mov DMVP, #3            ; VRAM page 1 either way
.tile:
        bbc r0, #1, .in
        mov DMY1, r2            ; out: from the screen
        mov DMX1, r3
        mov DMY2, r4
        mov DMX2, r5
        br .go
.in:    mov DMY1, r4            ; in: from the surface
        mov DMX1, r5
        mov DMY2, r2
        mov DMX2, r3
.go:    call dma_run
        add r5, #8
        br nz, .sameline
        add r4, #8
.sameline:
        add r3, #8
        cmp r3, #160
        br nz, .samecol
        clr r3
        add r2, #8
.samecol:
        cmp r2, #176
        br nz, .tile
        cmp r3, #64
        br nz, .tile
        popw rr4
        popw rr2
        popw rr0
        ret

; ---------------------------------------------------------------- 69, 6A clear to cursor
; 6A: clear (colour 0, shown page) column 0082, row 0081 x 0088, width (0080 + 1) x 0087,
; height 0088. 69: that, then (if 0088 is not 0) the rows above: column 0082, row 0083,
; width 0084, height 0081 x 0088. Products are 8-bit. Out: r8-r11 = the last rectangle
; (column, row, width, height), as the console's BIOS leaves them (conformance/69.toml);
; other registers kept.
clear_win_cursor:
        cyc CWC_PAD             ; timing parity (conformance/69)
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr6
        bset ZP_TEXT_FLAGS, #6
        call clear_line_part
        mov r0, $88
        cmp r0, #0
        br z, cur_clear_done
        cyc CWC_ROWS_PAD
        mov r0, $82
        mov r1, $83
        mov r4, $84
        mov r3, $81
        mult rr2, $88
        mov r5, r3
        call clear_cursor_rect
        br cur_clear_done
clear_line_cursor:
        cyc CLC_PAD             ; timing parity (conformance/6a)
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr6
        bset ZP_TEXT_FLAGS, #6
        call clear_line_part
cur_clear_done:
        popw rr6
        popw rr4
        popw rr2
        popw rr0
        ret
clear_line_part:
        mov r0, $82
        mov r3, $81
        mult rr2, $88
        mov r1, r3
        mov r3, $80
        inc r3
        mult rr2, $87
        mov r4, r3
        mov r5, $88
clear_cursor_rect:              ; the rectangle is left in r8-r11, as the console's BIOS does
        mov r8, r0
        mov r9, r1
        mov r10, r4
        mov r11, r5
        mov r7, #4              ; the shown page
        cmp r4, #0
        br z, .skip
        cmp r5, #0
        br z, .skip
        cyc CLR_FILL_PAD        ; timing parity: each rectangle filled (conformance/69, 6a)
.skip:  jmp clear23

; ---------------------------------------------------------------- 56 draw compressed image
; Height r8, columns r9 (0: 256), flags r10, bank r11 (at MMU3, r11 + 1 at MMU4), data at
; rr12, destination column r14, row r15. Each column is decoded into FC00 and copied from
; there. Out: r8 = r9 = r11 = the column after the image, r12 = the height; others kept.
RLE_RAW_BYTE = 11               ; nops a raw byte, after a 5-cycle cmp: 27 cycles of padding
RLE_RAW_CALL = 86               ; cycles a raw call
RLE_RAW_COL = 9                 ; cycles a raw column
RLE_CODE = 2                    ; nops a code byte (compressed), both kinds
RLE_RUN_PAD = 0                 ; nops more for a short run code (C1-FF)
RLE_LONG_PAD = 0                ; nops more for a long run code (C0)
RLE_COL = 6                     ; cycles a compressed column
rle:
        cyc 34                  ; timing parity (conformance/56; raw adds RLE_RAW_CALL)
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr6
        push r13
        push r14
        push MMU3
        push MMU4
        push DMPL
        mov r0, CROSS_SLOT      ; armed by 73: read and draw from the other slot
        push r0
        cmp r0, #0
        br z, .slot
        xor P3, #$C0
.slot:  mov MMU3, r11
        mov r0, r11
        inc r0
        mov MMU4, r0
        bbs r10, #2, .black     ; silhouette: every pen colour 0
        mov r0, r10             ; palette shift k: DMPL shifted left 2k bits
        swap r0
        and r0, #$0F
        br z, .pal
        cmp r0, #4
        br uge, .over
        mov r2, DMPL
.shift: sll r2
        sll r2
        dbnz r0, .shift
        mov DMPL, r2
        br .pal
.over:  cyc 130                 ; timing parity (conformance/56, a shift of 4 or more)
.black: mov DMPL, #0
.pal:   mov r7, r14             ; r7 = the column
        mov r14, #$85           ; r14 = DMC: extended RAM to VRAM, opaque
        btst r10, #$06
        br z, .opq
        mov r14, #$84           ; flags bit 1 or 2: transparent
.opq:   mov r1, r8              ; r1 = the height - 1
        dec r1
        clr r11                 ; bytes a column: ceil(height / 4); height 0: 256
        cmp r8, #0
        br z, .n
        mov r11, r8
        dec r11
        srl r11
        srl r11
        inc r11
.n:     mov r5, r9              ; columns left (0: 256)
        movw rr8, #0            ; bytes left in the current run
        push r10                ; r10 = DMVP for every column (page 0: 00, page 1: 03)
        clr r0
        bbc r10, #0, .pg
        mov r0, #3
.pg:    bbs r10, #3, .raw       ; raw: its own loop (every byte is data, no runs)
        mov r10, r0
.col:   movw rr2, #$FC00
        mov r4, r11
.byte:  mov r0, r8
        or r0, r9
        br z, .code
        decw rr8                ; the run goes on (across columns too)
        cmp r0, r0              ; timing parity (conformance/56): 7 cycles a run byte
        nop
        mov (rr2)+, r6
        dbnz r4, .byte
        br .colend
.code:  mov r0, (rr12)+
        cmp r0, r0              ; 5 cycles (flags only, set again just below), then RLE_CODE nops:
        nops RLE_CODE           ;   timing parity (conformance/56)
        cmp r0, #$C0
        br ult, .put            ; 00-BF: itself
        br z, .long
        and r0, #$3F            ; C1-FF v: v, 1-63 times (count - 1 left after this byte)
        dec r0                  ; (r8 is 0: a code is read only when the run is done)
        mov r9, r0
        nops RLE_RUN_PAD        ; timing parity (conformance/56)
.run:   mov r0, (rr12)+
        mov r6, r0
.put:   mov (rr2)+, r0
        dbnz r4, .byte
        br .colend
.long:  mov r0, (rr12)+         ; C0 lo hi v: v, hi:lo times (0: 65536)
        mov r9, r0
        mov r0, (rr12)+
        mov r8, r0
        decw rr8
        nops RLE_LONG_PAD       ; timing parity (conformance/56; long codes are about 27 cycles
        br .run                 ;   over with a count under 256, less above: plan.md phase 5)
.colend:
        mov DMX1, #0            ; extended-RAM line F0 (FC00)
        mov DMY1, #$F0
        mov DMX2, r15
        mov DMY2, r7
        mov DMDX, r1
        mov DMDY, #0
        mov DMVP, r10
        cyc RLE_COL             ; timing parity (conformance/56)
        mov r0, r14
        call dma_run
        inc r7
        dbnz r5, .col
        br .end
; Raw columns: each byte copied as it is. Padded per byte and per column to the console's
; recorded costs (conformance/56, the two raw cases).
.raw:   mov r10, r0
        cyc RLE_RAW_CALL
.rcol:  movw rr2, #$FC00
        mov r4, r11
.rbyte: mov r0, (rr12)+
        mov (rr2)+, r0
        cmp r0, r0              ; 5 cycles (flags only): the odd part of the byte's padding
        nops RLE_RAW_BYTE
        dbnz r4, .rbyte
        cyc RLE_RAW_COL
        mov DMX1, #0            ; extended-RAM line F0 (FC00)
        mov DMY1, #$F0
        mov DMX2, r15
        mov DMY2, r7
        mov DMDX, r1
        mov DMDY, #0
        mov DMVP, r10
        mov r0, r14
        call dma_run
        inc r7
        dbnz r5, .rcol
.end:   pop r10
        mov r8, r7
        mov r9, r7
        mov r11, r7
        mov r12, r1
        inc r12                 ; the height
        pop r0
        cmp r0, #0
        br z, .back
        xor P3, #$C0
        clr r0
        mov CROSS_SLOT, r0
.back:  pop DMPL
        pop MMU4
        pop MMU3
        pop r14
        pop r13
        popw rr6
        popw rr4
        popw rr2
        popw rr0
        ret

; ---------------------------------------------------------------- 12 scroll (text.s helpers)
; 12: scroll the window r9 text rows (0 = 256), up if r8 = 0, else down, waiting 10 timer
; counts between steps. The copy is on page 0 over screen rows 0 .. H-1.
scroll:
        bset TEXT_FLAGS, #6
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr6
        pushw rr12
        mov r0, #1
        mov SCROLLING, r0
        call cursor_off         ; text.s (bank 2)
        mov r5, TEXT_WIN + 3    ; r4 = text rows in the window
        mov r7, CELL_H
        call quot
        mov r4, r5
        mov r2, r9              ; r2 = steps left
        mov r3, r8              ; r3 = direction
.step:  mov r5, r4              ; copy r4 - 1 rows, each one cell high
        dec r5
        br z, .copied
        clr r1                  ; up: row k+1 to row k, k = 0 ..
        cmp r3, #0
        br z, .row
        mov r1, r5              ; down: row k-1 to row k, k = last ..
.row:   clr r6
        mov r7, r1
        mult rr6, CELL_H        ; r7 = row k in pixels
        mov r0, TEXT_WIN
        mov DMY1, r0
        mov DMY2, r0
        mov DMX2, r7
        cmp r3, #0
        br nz, .down
        add r7, CELL_H
        inc r1
        br .copy
.down:  sub r7, CELL_H
        dec r1
.copy:  mov DMX1, r7
        mov r0, TEXT_WIN + 2
        dec r0
        mov DMDY, r0
        mov r0, CELL_H
        dec r0
        mov DMDX, r0
        clr DMVP
        mov r0, #$81
        call dma_run
        dbnz r5, .row
.copied:
        clr r8                  ; clear the row left behind
        cmp r3, #0
        br nz, .clear
        mov r8, r4
        dec r8
.clear: call text_row_rect
        call clear_shown
        dec r2
        br z, .done
        mov r0, #10             ; wait between steps, as 5E (r0 = low byte)
        clr r1
        call svc_system_delay
        br .step
.done:  clr r0
        mov SCROLLING, r0
        popw rr12
        popw rr6
        popw rr4
        popw rr2
        popw rr0
        ret

; ---------------------------------------------------------------- text state and clears (text.s)
; 11: text window r8, r9, r10 x r11.
text_window:
        cyc WIN_PAD             ; timing parity (conformance/11)
        mov TEXT_WIN, r8
        mov TEXT_WIN + 1, r9
        mov TEXT_WIN + 2, r10
        mov TEXT_WIN + 3, r11
        ret

; 19: foreground colour: 009C bits 6-7 = r8 bits 0-1.
text_attr:
        cyc ATTR_PAD            ; timing parity (conformance/19)
        push r0
        mov r0, r8
        swap r0
        sll r0
        sll r0
        and r0, #$C0
        and TEXT_ATTR, #$3F
        or TEXT_ATTR, r0
        pop r0
        ret

; 14: clear to the end of the cursor's row.
clear_eol:
        cyc CEOL_PAD            ; timing parity (conformance/14)
        bset TEXT_FLAGS, #6
        pushw rr12
        pushw rr6
        call rest_of_row
        jmp clear_done          ; text.s (bank 2)

; 16: clear to the end of the window.
clear_eow:
        cyc CEOW_PAD            ; timing parity (conformance/16)
        bset TEXT_FLAGS, #6
        pushw rr12
        pushw rr6
        call rest_of_row
        call clear_shown
        mov r7, TEXT_ROW        ; then every row below the cursor's
        inc r7
        clr r6
        mult rr6, CELL_H
        mov r8, TEXT_WIN
        mov r9, TEXT_WIN + 1
        add r9, r7
        mov r10, TEXT_WIN + 2
        mov r11, TEXT_WIN + 3
        sub r11, r7
        jmp clear_done          ; text.s (bank 2)

; ---------------------------------------------------------------- the cursor (text.s)
; The cell under the cursor is kept on page 1 at column 168, row 128.
; 67 and 68 (svc_cursor_restore, svc_cursor_save) are in text.s, in bank 2.

; 0D: cursor on (saves the cell; draws nothing).
cursor_on:
        cyc CUR_ON_PAD          ; (the pads first: bit 5 set and the save as close together as
        cyc CUR_PAD             ;   they can be, so a tick's blink between them is rare)
        bclr TEXT_FLAGS, #6
        bset TEXT_FLAGS, #5
        jmp cursor_save_raw

; 0E with the cursor on: puts the saved cell back.
cursor_off_on:
        bclr TEXT_FLAGS, #5
        cyc CUR_OFF_PAD
        jmp svc_cursor_restore

; 5A with the cursor on: toggles 009D bit 6; set draws the cursor glyph over the saved cell,
; clear puts the cell back. (The cyc lines: timing parity.)
blink_call:                     ; 5A's entry: the pads of its body (timing parity), which the
        bbs TEXT_FLAGS, #6, .restore    ; tick's blink doesn't have (spec 3.2: it costs 5A's body
        cyc CUR_PAD + BLINK_SET_PAD + CALL_SET_ADJ      ; less the console's call overhead)
        bbs TEXT_FLAGS, #7, blink_on
        cyc BLINK_BLOCK_PAD - 4
        br blink_on
.restore:
        cyc CUR_PAD + BLINK_OFF_PAD + CALL_OFF_ADJ
blink_on:
        xor TEXT_FLAGS, #$40
        bbc TEXT_FLAGS, #6, .off
        call cursor_save_raw
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr6
        mov r2, #$5F            ; underscore style: 5F normal
        clr r4
        bbs TEXT_FLAGS, #7, .draw
        mov r2, #$20            ; block style: a space, inverse
        inc r4
.draw:  call cursor_pixel
        mov r3, PAGE_BOOK
        call glyph_at
        popw rr6
        popw rr4
        popw rr2
        popw rr0
        ret
.off:   jmp cursor_restore_raw

; Timer 7's expiry (spec 3.2; called from the tick, irq.s, with MMU2 mapped here; keeps every
; register but rr0): a pending 5E wait ends and nothing else happens; otherwise, with the cursor
; on, 5A's own blink. The tick can land between the setup writes of the call it interrupted,
; so the DMA registers and 009A (the text calls' "next cell", 1C's tile width) are put back too;
; that is the open BIOS's own care (spec section 7).
CALL_SET_ADJ = -16
CALL_OFF_ADJ = -12
; Timing parity (spec 3.2; probe t7-tick): the expiry is +385 over a running count with the
; cursor off, and the blink adds +1,574 (block), +1,331 (underscore) or +521 (restore). The
; pad of the common part is taken out of whichever path runs, less what that path's own
; saves and checks cost.
T7_PAD = 282                    ; the plain expiry (cursor off), including irq.s's part
T7_WAIT_PAD = 167               ; ends a 5E wait (98 shorter: probe t7-tick)
T7_BLOCK_PAD = 239
T7_UNDER_PAD = 218
T7_REST_PAD = 208
tick_expiry:
        mov r0, DELAY_WAIT
        cmp r0, #0
        br nz, .wait
        bbs TEXT_FLAGS, #5, .blink
        cyc T7_PAD
        ret
.blink: push DMX1               ; 35-3D: one byte, then the even-addressed pairs (word
        pushw DMY1              ;   access at an odd I/O address is not known to work on
        pushw DMDY              ;   the hardware)
        pushw DMY2
        pushw DMBR              ; DMBR, DMVP
        push NEXT_CELL
        call blink_on
        pop NEXT_CELL
        popw DMBR
        popw DMY2
        popw DMDY
        popw DMY1
        pop DMX1
        bbc TEXT_FLAGS, #6, .rest
        bbs TEXT_FLAGS, #7, .under
        cyc T7_BLOCK_PAD
        ret
.under: cyc T7_UNDER_PAD
        ret
.rest:  cyc T7_REST_PAD
        ret
.wait:  clr r0
        mov DELAY_WAIT, r0
        cyc T7_WAIT_PAD
        ret

; ---------------------------------------------------------------- 70, 71 other-slot images
; 56 / 1D with the image read from the other cartridge slot.
rle_other:
        cyc RLE_OTHER_PAD       ; timing parity (conformance/70)
        xor P3, #$C0
        call rle
        xor P3, #$C0
        ret
blit_other:
        cyc BLIT_OTHER_PAD      ; timing parity (conformance/71)
        xor P3, #$C0
        call svc_blit
        xor P3, #$C0
        ret

; ---------------------------------------------------------------- start-screen pacing
; The Timer1 handler while the start screen paces Timer1 as a sample would (menu.s,
; pace_start): bank 38's rr2 counts the samples left. Entered at MMU2 = PACE_BANK.
PACE_TIMERS = 120
pace_irq:
        dec PLAY_DIV
        br z, .smp
        jmp irq_tail
.smp:   mov PLAY_DIV, #3
        decw rr2
        br nz, .tick
        call sample_stop
        or IR1, #$40            ; the tick that follows a sample's end (spec 2.5): a request
        jmp irq_tail            ;   the player raised just before it stopped
.tick:  dec PLAY_TICK
        br z, .sys
        jmp irq_tail
.sys:   mov PLAY_TICK, #40
        cmp TIMER_DIV, #1       ; a 10th tick: the timers count (systick)
        br nz, .go
        cyc PACE_TIMERS         ; timing parity: the start-screen samples' lengths (spec 2.5)
.go:    jmp systick

; At power-on, the system tick until the console's last menu sample would end (menu.s,
; boot_tick): counts bank 48's rr10 down on each tick, then restarts the tick as that sample's
; end does, sets 0112 = CA and raises the tick that follows it, and hands Timer1 back.
boot_irq:
        mov PS0, #SYSTICK_PS0   ; the count is bank 48's rr10 (boot_tick)
        decw rr10
        br z, .now
        jmp systick             ; which takes bank 48 itself
.now:   mov PS0, #TICK_PS0      ; back on bank 38 for irq_tail's r14
        stall BOOT_WAIT
        call timer1_normal
        mov r0, #$CA
        mov TICKS, r0
        movw rr0, #systick
        movw VEC_TIMER1, rr0
        mov BANK_TIMER1, #KERNEL_BANK
        stall 4900
        or IR1, #$40            ; the tick that follows a sample's end
        jmp irq_tail
