; Services whose code is in kernel bank 5 (far2.s): 0D, 0E, 11, 12, 14, 16, 19, 22, 56, 58,
; 5A (cursor on), 5B, 62-64, 69, 6A, 70, 71 (spec section 6) have a 5-byte `far2s` stub here;
; 1C, 26 and 27 use the cheaper `far2` stub. 60 and 61, a few instructions each, are here in
; full. far2_go's GATE_SCRATCH window (below) is reachable from all of these, 0E and 5A
; included, which carts may call often.

; A stub that runs `target` (in far2.s) at MMU2 and puts MMU2 back, keeping every register.
        .macro far2s target
        call far2_go
        .dw \target
        .endm

svc_invert:         far2s invert            ; 22
svc_rle:            far2s rle               ; 56
svc_page_copy:      far2s page_copy         ; 58
svc_refresh:        far2s page_refresh         ; 5B
svc_page1_restore:  far2s page1_restore     ; 62
svc_page1_save:     far2s page1_save        ; 63
svc_blit_core:      far2s core              ; 64
svc_clear_win_cur:  far2s clear_win_cursor  ; 69
svc_clear_line_cur: far2s clear_line_cursor ; 6A
svc_rle_other:      far2s rle_other         ; 70
svc_blit_other:     far2s blit_other        ; 71
svc_window:         far2s text_window       ; 11
svc_text_attr:      far2s text_attr         ; 19
svc_clear_eol:      far2s clear_eol         ; 14
svc_clear_eow:      far2s clear_eow         ; 16
svc_scroll:         far2s scroll            ; 12 (code in far2.s, helpers in text.s)
svc_cursor_on:      far2s cursor_on         ; 0D
svc_cursor_off_on:  far2s cursor_off_on     ; 0E, cursor on (text.s)
svc_blink_on:       far2s blink_on          ; 5A, cursor on (text.s)

; 1C, 26 and 27 use gate.s's longer `far2` stub, which costs less (timing: their costs are
; mostly per tile or per fill, spec 1C, 26).
svc_tile:       far2 tile               ; 1C
svc_fill26:     far2 fill26             ; 26
svc_fill27:     far2 fill27             ; 27

; The stub's return address points at the target's address. The word at 012A holds rr0
; meanwhile (spec 1.1 lets every service call clobber it). The gate no longer uses it, so only
; a cart interrupt handler that calls one of these far2s services inside this short window
; could overwrite it, and rr0 with it (known risk, much narrower than the old gate's).
far2_go:
        movw GATE_SCRATCH, rr0
        popw rr0
        movw rr0, @rr0
        push MMU2
        mov MMU2, #bank(far2_start)
        call .jump
        pop MMU2
        ret
.jump:  pushw rr0               ; "return" into the target, with rr0 as the cart had it
        movw rr0, GATE_SCRATCH
        ret

; ---------------------------------------------------------------- 60, 61 raw blit
; DMX2 = r0, DMY2 = r1, DMBR = 0089, DMC = 0093, the rest as the cart set them; 61 first sets
; DMVP to draw on the shown page. Keeps every register.
svc_raw61:
        mov DMVP, #0
        cmp ZP_SHOWN, #0        ; any non-zero 0094 shows page 1 (spec 61)
        br z, svc_raw60
        mov DMVP, #3
svc_raw60:
        mov DMX2, r0
        mov DMY2, r1
        mov DMBR, ZP_FONT_BANK
        jmp dma_raw_blit
