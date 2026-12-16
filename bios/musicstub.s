; The menu music's part of kernel bank 2 (bios/music.s has the rest, in MUSIC_BANK at MMU3).
; The tick hook must be in bank 2, which is always mapped; the player is brought in at MMU3
; for the length of a call. Bank 2 is full but for the gap before the service table.

; The tick hook while the music is armed (0169 bit 0, TICK_HOOK), called by systick on the
; tick's registers. Not on the tick that sets "a key scan is due" (SCAN_DIV was just reloaded
; to 4): that tick's cost decides when the foreground first sees a key or touch, and so when a
; cart launched from the menu starts, and the music must not move it (menu.s, launch_blink).
music_hook:
        mov r0, SCAN_DIV
        cmp r0, #4
        br z, .out
        push MMU3
        mov MMU3, #MUSIC_BANK
        call music_tick
        pop MMU3
.out:   ret

; The shell's way in, from bank 3 (each keeps every register, as the routines do).
        .macro mus_entry name
        push MMU3
        mov MMU3, #MUSIC_BANK
        call \name
        pop MMU3
        ret
        .endm
mus_start:
        mus_entry music_start
mus_stop:
        mus_entry music_stop
mus_apply:
        mus_entry music_apply
mus_pause:
        mus_entry music_pause
mus_resume:
        mus_entry music_resume
mus_reset:
        mus_entry music_reset

        .if $ > $2500
        .error "the menu music's stubs have run into the service table at 2500"
        .endif
