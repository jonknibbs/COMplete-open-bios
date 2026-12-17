; The open BIOS. A clean-room replacement for the console's BIOS, written from
; docs/bios-spec.md and black-box conformance results (docs/plan.md). No Tiger code or data.
;
; It builds two images: the 4 KiB internal ROM (internal.s) and the 256 KiB kernel. Kernel
; bank 2 stays mapped at 2000-3FFF (MMU1): carts jump to three addresses in it, the gate
; (20F1), the interrupt tail (2142) and the event post (22FA), and the internal ROM enters it
; at fixed points (vectors.s). Service code that doesn't fit in bank 2 goes in kernel banks 5-8
; and runs at MMU2 (4000-5FFF) through a `far2` stub (gate.s); bank 3 holds the BIOS's own
; screens, run at MMU4, and banks from 9 up the apps (apps.s), run at MMU3 (6000-7FFF).

        .kernel
        .include "defs.s"
        .include "internal.s"

        .bank KERNEL_BANK
        .org $2000
        .db "COMplete", 0       ; our name
        .include "vectors.s"    ; 202F-2056 fixed, then the interrupt stubs

        .org $20F0              ; with 2580 and kernel bank 4's first byte, sums to 00
        .db (0 - hi(ent_svc_uart_receive)) & $FF
        .include "gate.s"       ; 20F1, 2142, 22FA, then the dispatcher
        .include "musicstub.s"  ; the menu music's hook and entries, in the gap before the table
        .include "mixerstub.s"  ; the mixer's tick hook

        .include "table.s"      ; 2500-2613
        .include "events.s"
        .include "irq.s"
        .include "graphics.s"
        .include "text.s"
        .include "graphics2.s"
        .include "timers.s"
        .include "system.s"
        .include "shell.s"
        .include "sound.s"
        .include "uart.s"
        .include "extras.s"

        .bank 3                 ; at MMU4 while the BIOS itself runs
        .org $8000
        .include "menu.s"
        .include "power.s"
        .include "store.s"
        .include "carts.s"
        .include "apps.s"
        .include "keys.s"
        .include "boot.s"       ; power-on only

        .bank 4
        .org $4000
        .db 0                   ; kernel bank 4's first byte (spec 1.8)

        .bank 5                 ; far2 services, at MMU2 while they run (gate.s)
        .org $4000
        .include "far2.s"

        .bank 6                 ; system dialogs and pop-ups, at MMU2 (far2 stubs, system.s)
        .org $4000
        .include "sysfar.s"

        .bank 7                 ; more far2 code (gate.s): the save records
        .org $4000
        .include "save.s"

        .bank SCORES_BANK       ; apps, at MMU3 (6000-7FFF) while they run (apps.s)
        .org $6000
        .include "scores.s"
        .include "online.s"
        .include "board.s"      ; the Board shares this bank for the link code (online.s)

        .bank TERM_BANK         ; apps, at MMU3 (6000-7FFF) while they run (apps.s)
        .org $6000
        .include "term.s"

        .bank MINES_BANK        ; apps, at MMU3 (6000-7FFF) while they run (apps.s)
        .org $6000
        .include "mines.s"

        .bank CLOCK_BANK        ; apps, at MMU3 (6000-7FFF) while they run (apps.s)
        .org $6000
        .include "clock.s"

        .bank CALC_BANK         ; apps, at MMU3 (6000-7FFF) while they run (apps.s)
        .org $6000
        .include "calc.s"

        .bank INTRO_BANK        ; the start-up intro, at MMU3 (power_on_show, menu.s)
        .org $6000
        .include "intro.s"

        .bank LINK_BANK         ; the Test screen's link loopback test and saves over the link, at MMU3 (menu.s)
        .org $6000
        .include "linktest.s"
        .include "savelink.s"   ; Saved games over the link (menu.s's Saved games screen)

        .bank MUSIC_BANK        ; the menu music, at MMU3 (musicstub.s)
        .org $6000
        .include "music.s"

        .bank MIXER_BANK        ; the mixer for games, at MMU4 (mixerstub.s)
        .org $8000
        .include "mixer.s"

        .bank SPRITE_BANK       ; the extension services 8A and up: their gate, the mixer's trampolines and the sprites
        .org $4000
        .include "sprites.s"
        .include "textwin.s"    ; the text window 91-94
        .if $ > $6000
        .error "bank SPRITE_BANK overflows 6000"
        .endif

        .bank TEXTWIN_BANK      ; the text window's read of text in 4000-5FFF, at MMU3 (textwin.s, tw_fetch)
        .org $6000
tw_fetch_a:
        mov MMU2, r11
        mov r0, (rr12)+
        mov MMU2, #SPRITE_BANK
        ret

        .bank VOICE_BANK        ; its voice, a sample played from offset 0 (the header's address
        .org $6000              ;   is VOICE_BANK * 2000 in intro.s)
voice_start:
        .incbin "voice.snd"     ; runs on into bank 14
voice_end:
        .if voice_end - voice_start > $4000
        .error "the voice runs past kernel banks 13 and 14 (banks 15 and 17 are the link test and the music, 16 holds Lights Out samples)"
        .endif

        .bank $0A               ; our art on sheet DMBR 05: Lights Out blits it (spec 6, Text)
        .org $4000
        .incbin "art-sheet-0.bin"
        .bank $0B
        .org $4000
        .incbin "art-sheet-1.bin"

        .bank $0C               ; the built-in font sheet, DMBR 06 (spec section 6, Text)
        .org $4000
        .incbin "font-sheet-0.bin"
        .bank $0D
        .org $4000
        .incbin "font-sheet-1.bin"

        .bank SND_BANK          ; the sound tables and the click (sound.rs; spec 6, Sound)
        .org $8000
        .incbin "soundtab.bin"
        .org $8000 + $1DC6      ; kernel 3FDC6: the click 4E plays (and Duke Nukem 3D)
        .incbin "click.snd"
        .bank $16               ; the samples Lights Out plays from kernel 2D023 and 2D6D4
        .org $8000 + $1023
        .incbin "blip.snd"
        .org $8000 + $16D4
        .incbin "chime.snd"
