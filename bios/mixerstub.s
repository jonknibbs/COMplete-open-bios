; The mixer's tick hook, the one part of it in kernel bank 2 (bios/mixer.s has the rest, in MIXER_BANK at
; MMU4; the services' entries are trampolines in sprites.s's ext_table).
; It has to be in bank 2, which is always mapped; the mixer is brought in at MMU4 for the length
; of a call, and the game's tune is read through MMU3 (a far address, as 33 takes a sample), so
; both windows are put back afterwards.

; The tick hook while the mixer runs (0169 bit 0, TICK_HOOK), called by systick on the tick's
; registers. Unlike the menu music's it runs on every tick: a game has no launch to keep timed.
mixer_hook:
        push MMU3
        push MMU4
        mov MMU4, #MIXER_BANK
        call mixer_tick
        pop MMU4
        pop MMU3
        ret

        .if $ > $2500
        .error "the mixer's stubs have run into the service table at 2500"
        .endif
