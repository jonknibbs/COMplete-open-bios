; The three fixed entry points carts jump to (20F1, 2142, 22FA) and the service dispatch.
;
; A cart calls service N with `call stub`, where the stub is `pushw rr6 / mov r7, #N /
; jmp 20F1`. The gate pops the cart's rr6 again before the service runs, so a service starts
; with every register as the cart had it and returns with `ret` straight to the cart
; (spec 1.1). The table holds each service's gate entry (ent_*, below), which pops the cart's
; rr6 and jumps to the service: the dispatch keeps the address in rr6 only, so an interrupt
; handler that calls a service while the foreground is mid-dispatch cannot change which
; service the foreground runs (Wheel of Fortune's does; spec section 7). A new service needs
; an entry as well as its table word: put it at the end of part 2 (part 1 has 11 bytes left;
; an overflow there fails the build with an overlap). A service whose code is outside kernel
; bank 2 is reached through a `far2` stub in bank 2, which maps its bank at MMU2 for the call.

        .org $20F1
; The dispatch runs in place, up to 2142 (no jump to it): its cost is part of every service's,
; so it is kept short (docs/plan.md phase 5, timing).
gate:   cmp r7, #SERVICE_COUNT
        br uge, .none
        clr r6
        addw rr6, rr6
        movw rr6, svc_table(rr6)        ; the service's gate entry (below)
        cyc 10                  ; timing parity: the console's dispatch, to the cycle (30, 35)
        jmp rr6
.none:  jmp ext_none            ; numbers past the table: our own 8A and up, else nothing (below)

        .org $2142
; The end of the Timer1 handler (spec 1.2).
irq_tail:
        mov MMU2, r14
        mov PS0, SAVED_PS0
        iret

; Gate entries, part 1 (2149-22F9; part 2 follows svc_none).
ent_svc_gfx_init:       popw rr6
        jmp svc_gfx_init
ent_svc_put_char:       popw rr6
        jmp svc_put_char
ent_svc_put_char_inv:   popw rr6
        jmp svc_put_char_inv
ent_svc_put_cell:       popw rr6
        jmp svc_put_cell
ent_svc_put_cell_inv:   popw rr6
        jmp svc_put_cell_inv
ent_svc_string:         popw rr6
        jmp svc_string
ent_svc_string_n:       popw rr6
        jmp svc_string_n
ent_svc_string_inv:     popw rr6
        jmp svc_string_inv
ent_svc_string_n_inv:   popw rr6
        jmp svc_string_n_inv
ent_svc_string_cell:    popw rr6
        jmp svc_string_cell
ent_svc_string_cell_n:  popw rr6
        jmp svc_string_cell_n
ent_svc_string_cell_inv: popw rr6
        jmp svc_string_cell_inv
ent_svc_string_cell_n_inv: popw rr6
        jmp svc_string_cell_n_inv
ent_svc_cursor_on:      popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_cursor_on
ent_svc_cursor_off:     popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_cursor_off
ent_svc_text_flag:      popw rr6
        jmp svc_text_flag
ent_svc_cursor:         popw rr6
        jmp svc_cursor
ent_svc_window:         popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_window
ent_svc_scroll:         popw rr6
        jmp svc_scroll
ent_svc_clear_line:     popw rr6
        jmp svc_clear_line
ent_svc_clear_eol:      popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_clear_eol
ent_svc_clear_window:   popw rr6
        jmp svc_clear_window
ent_svc_clear_eow:      popw rr6
        jmp svc_clear_eow
ent_svc_clear_shown:    popw rr6
        jmp svc_clear_shown
ent_svc_font_mode:      popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_font_mode
ent_svc_text_attr:      popw rr6
        jmp svc_text_attr
ent_svc_font_register:  popw rr6
        jmp svc_font_register
ent_svc_fill_screen:    popw rr6
        jmp svc_fill_screen
ent_svc_tile:           popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_tile
ent_svc_blit:           popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_blit
ent_svc_none:           popw rr6
        jmp svc_none
ent_svc_copy_shown:     popw rr6
        jmp svc_copy_shown
ent_svc_solid_palette:  popw rr6
        jmp svc_solid_palette
ent_svc_invert:         popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_invert
ent_svc_clear_rect:     popw rr6
        jmp svc_clear_rect
ent_svc_fill26:         popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_fill26
ent_svc_fill27:         popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_fill27
ent_svc_clear_page0:    popw rr6
        jmp svc_clear_page0
ent_svc_clear_page1:    popw rr6
        jmp svc_clear_page1
ent_svc_put_pixel:      popw rr6
        jmp svc_put_pixel
ent_svc_skip_cell:      popw rr6
        jmp svc_skip_cell
ent_svc_transparency:   popw rr6
        jmp svc_transparency
ent_svc_text_back:      popw rr6
        jmp svc_text_back
ent_svc_fill_rect:      popw rr6
        jmp svc_fill_rect
ent_svc_get_event:      popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_get_event
ent_svc_input_mode:     popw rr6
        jmp svc_input_mode
ent_svc_timer_start:    popw rr6
        jmp svc_timer_start
ent_svc_timer_ctl:      popw rr6
        jmp svc_timer_ctl
ent_svc_sample_load:    popw rr6
        jmp svc_sample_load
ent_svc_sound:          popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_sound
ent_svc_get_time:       popw rr6
        jmp svc_get_time
ent_svc_get_date:       popw rr6
        jmp svc_get_date
ent_svc_set_time:       popw rr6
        jmp svc_set_time
ent_svc_set_date:       popw rr6
        jmp svc_set_date
ent_svc_uart_init:      popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_uart_init
ent_svc_link_open:      popw rr6
        jmp svc_link_open
ent_svc_link_reset:     popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_link_reset
ent_svc_link_send:      popw rr6
        jmp svc_link_send
ent_svc_uart_receive:   popw rr6
        jmp svc_uart_receive
ent_svc_lines_write:    popw rr6
        jmp svc_lines_write
ent_svc_lines_read:     popw rr6
        jmp svc_lines_read
ent_svc_far_read:       popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_far_read
ent_svc_map_bank:       popw rr6
        jmp svc_map_bank
ent_svc_far_copy:       popw rr6
        jmp svc_far_copy
ent_svc_tone_seq:       popw rr6
        jmp svc_tone_seq
ent_svc_tone_ctl:       popw rr6
        jmp svc_tone_ctl
ent_svc_tone_done0:     popw rr6
        jmp svc_tone_done0
ent_svc_tone_done1:     popw rr6
        jmp svc_tone_done1
ent_svc_record:         popw rr6
        jmp svc_record
ent_svc_click:          popw rr6
        jmp svc_click
ent_svc_sample_done:    popw rr6
        jmp svc_sample_done
ent_svc_timer_done:     popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_timer_done
ent_svc_delay:          popw rr6
        jmp svc_delay
ent_svc_systimer_restart: popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_systimer_restart

        .org $22FA
; Post the event r0 with parameter r1 (spec 1.3).
post_event:
        jmp event_post

; Services not written yet do nothing: registers as they were.
svc_none:
        ret

; Gate entries, part 2 (to 24FF; the table is at 2500).
ent_svc_palette_reset:  popw rr6
        jmp svc_palette_reset
ent_svc_show1:          popw rr6
        jmp svc_show1
ent_svc_show0:          popw rr6
        jmp svc_show0
ent_svc_rle:            popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_rle
ent_svc_flip:           popw rr6
        jmp svc_flip
ent_svc_page_copy:      popw rr6
        jmp svc_page_copy
ent_svc_cell_to_pixel:  popw rr6
        jmp svc_cell_to_pixel
ent_svc_cursor_blink:   popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_cursor_blink
ent_svc_refresh:        popw rr6
        jmp svc_refresh
ent_svc_copy_raw:       popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_copy_raw
ent_svc_systimer_restart2: popw rr6
        jmp svc_systimer_restart2
ent_svc_system_delay:   popw rr6
        jmp svc_system_delay
ent_svc_mode2_code:     popw rr6
        jmp svc_mode2_code
ent_svc_raw60:          popw rr6
        jmp svc_raw60
ent_svc_raw61:          popw rr6
        jmp svc_raw61
ent_svc_page1_restore:  popw rr6
        jmp svc_page1_restore
ent_svc_page1_save:     popw rr6
        jmp svc_page1_save
ent_svc_blit_core:      popw rr6
        jmp svc_blit_core
ent_svc_gfx_flag:       popw rr6
        jmp svc_gfx_flag
ent_svc_cursor_restore: popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_cursor_restore
ent_svc_cursor_save:    popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_cursor_save
ent_svc_clear_win_cur:  popw rr6
        jmp svc_clear_win_cur
ent_svc_clear_line_cur: popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_clear_line_cur
ent_svc_page_book0:     popw rr6
        jmp svc_page_book0
ent_svc_page_book1:     popw rr6
        jmp svc_page_book1
ent_svc_power_off:      popw rr6
        jmp svc_power_off
ent_svc_set_vector:     popw rr6
        jmp svc_set_vector
ent_svc_rle_other:      popw rr6
        jmp svc_rle_other
ent_svc_blit_other:     popw rr6
        jmp svc_blit_other
ent_svc_swap_slot:      popw rr6
        jmp svc_swap_slot
ent_svc_cross_slot:     popw rr6
        jmp svc_cross_slot
ent_svc_slot_in:        popw rr6
        jmp svc_slot_in
ent_svc_slot_out:       popw rr6
        jmp svc_slot_out
ent_svc_vram_read:      popw rr6
        jmp svc_vram_read
ent_svc_vram_write:     popw rr6
        jmp svc_vram_write
ent_svc_sys_keys:       popw rr6
        jmp svc_sys_keys
ent_svc_exit_dialog:    popw rr6
        jmp svc_exit_dialog
ent_svc_key_lines:      popw rr6
        cyc 6                   ; fitted with the old gate's cost (phase 5)
        jmp svc_key_lines
ent_svc_raw_ports:      popw rr6
        jmp svc_raw_ports
ent_svc_auto_off_on:    popw rr6
        jmp svc_auto_off_on
ent_svc_auto_off_off:   popw rr6
        jmp svc_auto_off_off
ent_svc_call_app:       popw rr6
        jmp svc_call_app
ent_svc_auto_off_reset: popw rr6
        jmp svc_auto_off_reset
ent_svc_big_slot:       popw rr6
        jmp svc_big_slot
ent_svc_yes_no:         popw rr6
        jmp svc_yes_no
ent_svc_pause_on:       popw rr6
        jmp svc_pause_on
ent_svc_pause_off:      popw rr6
        jmp svc_pause_off
ent_svc_wave_stream:    popw rr6
        jmp svc_wave_stream
ent_svc_identify:       popw rr6
        jmp svc_identify
ent_svc_random:         popw rr6
        jmp svc_random
ent_svc_decimal:        popw rr6
        jmp svc_decimal
ent_svc_draw_number:    popw rr6
        jmp svc_draw_number
ent_svc_wait_ticks:     popw rr6
        jmp svc_wait_ticks

; The numbers past the table: 8A and up are the open BIOS's own (docs/extensions.md), kept in
; kernel bank SPRITE_BANK (sprites.s: ext_gate, the table of them, ext_exit) so that each costs
; bank 2 nothing. They run at MMU2 with the cart's rr6 still on the stack under the saved MMU2
; (so r6 and r7 are free for them to use, and ext_exit puts all three back). A number it has no
; service for does nothing.
ext_none:
        push MMU2
        mov MMU2, #SPRITE_BANK
        jmp ext_gate
; Their way out, in bank 2 because it unmaps the bank they run in: the cart's MMU2 and rr6 back.
ext_exit:
        pop MMU2
        popw rr6
        ret

; Far services. Code that reads cart pointers or runs at interrupt time stays in bank 2
; (2000-3FFF). Other service code lives in kernel banks 5-8, assembled at 4000-5FFF and run at
; MMU2 through a `far2` stub in bank 2. While it runs, 4000-5FFF is BIOS code, so it must not
; read cart pointers there; it suits services that map their own source at MMU3/MMU4 (56).
; Interrupts are safe: their stubs map MMU2 from the bank bytes and put it back.
; Kernel bank 3 (8000-9FFF at MMU4) holds only the BIOS's own screens, run with no cart
; running: an interrupt remaps only MMU2, so a cart's tick hook or handler at 8000-9FFF would
; run BIOS code while bank 3 is mapped there.
; Two exceptions, as the console's 56 maps MMU3/MMU4 with interrupts on too: the mixer (8A-8D)
; runs from MMU4 behind its trampolines (sprites.s), and the text window reads text in 4000-5FFF
; through a routine at MMU3 (tw_fetch_a). A cart handler at 6000-9FFF must not rely on its own
; bank there while an extension service runs.
; A stub that runs `target`, in another kernel bank, at MMU2 (4000-5FFF), and puts MMU2 back.
        .macro far2 target
        push MMU2
        mov MMU2, #bank(\target)
        call \target
        pop MMU2
        ret
        .endm
; The same for a target reached only this way, which ends with `jmp far2_ret` in place of `ret`
; (cheaper by a call and a return: docs/plan.md phase 5, timing).
        .macro far2j target
        push MMU2
        mov MMU2, #bank(\target)
        jmp \target
        .endm
far2_ret:
        pop MMU2
        ret
