; The menu music (docs/plan.md section 6, item 1): two voices on the two tone generators, played
; from a score of our own (assets/music.txt, made into music-data.s by crates/obios/src/music.rs;
; the header of that file says how to change the tune). Kernel bank MUSIC_BANK, at MMU3 (6000).
;
; It plays on the tick hook (0169 bit 0, the hook at 01AC; musicstub.s in kernel bank 2) and
; plays nothing the sequencer (services 48/49) keeps: its own state is in MUS (defs.s), and
; 0169, 01AC, SGC, the generators' levels and periods and the wave RAM are put back as they
; were when it stops (music_stop), so a cart finds the machine as spec 2.4 gives it.
;
; The hook is called on every tick but the one that sets "a key scan is due" (musicstub.s), so
; the tick that decides when the foreground first sees a key or a touch costs what it does
; without the music, and a cart's launch keeps its timing (menu.s, launch_blink). A tick is
; 5 ms: the tune's time is counted in ticks, two for the call that follows the skipped one.
;
; Voice block (MUS_V0, MUS_V1): +0 pointer to the next note (word), +2 sixteenths left in the
; note, +3 ticks since the note began (stops at 255), +4 the note's full level, +5 its
; instrument, +6 the level written to SGnL, +7 1 once the note has ended in a rest (it fades).
; A voice's generator offset (0, 2) is in rr4 and the block's address in rr12 while it runs.

        .include "music-data.s"      ; the score, made from assets/music.txt (constants first)

; ---------------------------------------------------------------- the tick (called by music_hook)
; On the system tick's registers (r0-r9, r12 and r13 are free there; rr10 is not: the power-on
; tick count lives in it). Keeps the two voices going: r6 = ticks since the last call, r7 = 1
; when a sixteenth begins.
music_tick:
        mov r0, MUS_PLAY
        cmp r0, #0
        br nz, .go
        ret
.go:    mov r6, #1              ; the call after the skipped scan tick (SCAN_DIV = 3) is 2 ticks on
        mov r0, SCAN_DIV
        cmp r0, #3
        br nz, .dt
        mov r6, #2
.dt:    mov r0, MUS_PHASE
        clr r7
        cmp r0, r6
        br ugt, .run
        add r0, #MUSIC_TPS      ; a sixteenth begins
        inc r7
.run:   sub r0, r6
        mov MUS_PHASE, r0
        movw rr12, #MUS_V0
        movw rr4, #0
        call voice_tick
        movw rr12, #MUS_V1
        movw rr4, #2
voice_tick:
        cmp r7, #0
        br z, .env
        mov r0, 2(rr12)         ; a sixteenth of the note has gone
        dec r0
        mov 2(rr12), r0
        br nz, .env
        call music_next
.env:   mov r0, 7(rr12)
        cmp r0, #0
        br z, .play
        mov r0, 6(rr12)         ; after a rest begins: the level halves each tick (about 15 ms)
        srl r0
        br .write
.play:  mov r0, 3(rr12)         ; the note's age, and the envelope step it is at (20 ms each)
        add r0, r6
        br nc, .age
        mov r0, #$FF
.age:   mov 3(rr12), r0
        srl r0
        srl r0
        cmp r0, #MUSIC_ENV_LEN - 1
        br ule, .idx
        mov r0, #MUSIC_ENV_LEN - 1
.idx:   mov r1, r0
        clr r2
        mov r3, 5(rr12)         ; this instrument's envelope: music_env + instrument x length + step
        mult rr2, #MUSIC_ENV_LEN
        add r3, r1
        addw rr2, #music_env
        mov r1, @rr2            ; 0-16
        mov r3, 4(rr12)         ; level x envelope / 16
        clr r2
        mult rr2, r1
        swap r3
        and r3, #$0F
        swap r2
        or r3, r2
        mov r0, r3
.write: mov r1, 6(rr12)         ; SGnL, only when it changes
        cmp r0, r1
        br z, .done
        mov 6(rr12), r0
        mov $0042(rr4), r0
.done:  ret

; The voice's next note (when the last has run out): rr12 = its block, rr4 = its generator offset.
; The list ends in 00; the voice then goes back to its first note (both lists are the same
; length, so the two voices loop together).
music_next:
        movw rr2, @rr12
.rd:    mov r0, (rr2)+          ; the length in sixteenths
        cmp r0, #0
        br nz, .got
        movw rr2, music_streams(rr4)
        br .rd
.got:   mov 2(rr12), r0
        mov r0, (rr2)+          ; the note (the BIOS's number; 00 a rest)
        mov r1, (rr2)+          ; instrument (bits 5-7) and level (0-4)
        movw @rr12, rr2
        cmp r0, #0
        br z, .rest
        sub r0, #MUSIC_NOTE_MIN
        clr r2
        mov r3, r0
        addw rr2, rr2
        addw rr2, #music_periods
        movw rr8, @rr2
        movw $0046(rr4), rr8    ; SGnTH, SGnTL
        mov r0, r1
        and r0, #$1F
        mov 4(rr12), r0
        and r1, #$E0
        swap r1
        srl r1
        mov 5(rr12), r1
        clr r0
        mov 3(rr12), r0         ; a new note: its age 0, no fade
        mov 7(rr12), r0
        ret
.rest:  mov r0, #1
        mov 7(rr12), r0
        ret

; ---------------------------------------------------------------- start, stop, duck
; Copy r4 bytes from rr0 to rr2.
copy_n: mov r5, (rr0)+
        mov (rr2)+, r5
        dbnz r4, copy_n
        ret

; Start the music if it is not running; running or ducked, leave it as it is (a move between
; the shell's screens does not restart it). Then put Settings > Music into effect.
; Keeps every register.
music_start:
        pushw rr0
        pushw rr2
        pushw rr4
        push r5
        mov r0, MUS_STATE
        cmp r0, #0
        jmp nz, .apply
        mov r0, SEQ_FLAGS       ; what to put back
        mov MUS_SAVE_FLAGS, r0
        movw rr0, TICK_HOOK
        movw MUS_SAVE_HOOK, rr0
        movw rr0, #$0042
        movw rr2, #MUS_REGS
        mov r4, #8
        call copy_n
        movw rr0, #music_wave0  ; our waveforms
        movw rr2, #$0060
        mov r4, #16
        call copy_n
        movw rr0, #music_wave1
        movw rr2, #$0070
        mov r4, #16
        call copy_n
        movw rr2, #MUS_V0       ; the voices at their first notes, one sixteenth to go
        mov r4, #16
        clr r0
.z:     mov (rr2)+, r0
        dbnz r4, .z
        movw rr0, #music_stream0
        movw MUS_V0, rr0
        movw rr0, #music_stream1
        movw MUS_V1, rr0
        mov r0, #1
        mov MUS_V0 + 2, r0
        mov MUS_V1 + 2, r0
        mov MUS_PHASE, r0
        clr r0
        mov MUS_SHIFT, r0       ; a click's mark from before (an app's launch path) is stale
        mov SG0L, r0            ; both generators silent until the first note
        mov SG1L, r0
        push PS1
        di
        movw rr0, #music_hook
        movw TICK_HOOK, rr0
        mov r0, #1
        mov MUS_STATE, r0
        mov r0, SEQ_FLAGS
        or r0, #1
        mov SEQ_FLAGS, r0
        pop PS1
.apply: call music_apply
        pop r5
        popw rr4
        popw rr2
        popw rr0
        ret

; Clear the music's RAM whatever it holds: a cart may have left anything there. Called on every way
; into the shell, before anything reads it. Keeps every register.
music_reset:
        pushw rr2
        push r4
        push r0
        movw rr2, #MUS
        mov r4, #MUS_END - MUS
        clr r0
.z:     mov (rr2)+, r0
        dbnz r4, .z
        pop r0
        pop r4
        popw rr2
        ret

; Settings > Music: sound the notes or not (at once). Does nothing if the music is stopped.
; Keeps every register.
music_apply:
        push r0
        push r1
        mov r0, MUS_STATE
        cmp r0, #0
        br z, .out
        mov r1, #0
        mov r0, SET_MUSIC       ; 1 is off
        cmp r0, #1
        br z, .set
        mov r1, #$83            ; the generators and the master enable (bit 7)
        bbc SYS_FLAGS2, #5, .set
        mov r1, #$03            ; muted by a cart's 49: no master enable
.set:   mov r0, r1
        mov MUS_SGC, r0
        cmp r0, #0
        br z, .quiet
        mov r0, #1
        br .play
.quiet: clr r0
.play:  mov MUS_PLAY, r0
        mov r0, MUS_STATE
        cmp r0, #1
        br nz, .out             ; ducked: music_resume writes SGC
        mov r0, r1
        mov SGC, r0
        cmp r1, #0
        br nz, .out
        clr r0                  ; off: no level left on a generator
        mov SG0L, r0
        mov SG1L, r0
        mov MUS_V0 + 6, r0
        mov MUS_V1 + 6, r0
.out:   pop r1
        pop r0
        ret

; Stop the music and leave the machine as it was before it started (and as spec 2.4 has it at a
; cart's start): the hook and 0169 back, SGC = 00, the generators' levels and periods back, the
; power-on waveform in both wave RAMs, the music's RAM all 00 (but MUS_SHIFT, which the launch
; reads next). Does nothing if it is stopped. Keeps every register.
music_stop:
        pushw rr0
        pushw rr2
        push r4
        push r5
        push PS1
        di
        mov r0, MUS_STATE
        cmp r0, #0
        br z, .out
        mov r0, MUS_SAVE_FLAGS  ; no hook runs after this
        mov SEQ_FLAGS, r0
        movw rr0, MUS_SAVE_HOOK
        movw TICK_HOOK, rr0
        mov SGC, #0
        movw rr0, #MUS_REGS
        movw rr2, #$0042
        mov r4, #8
        call copy_n
        pop PS1                 ; the rest may take its time
        push PS1
        movw rr0, #music_poweron
        movw rr2, #$0060
        mov r4, #16
        call copy_n
        movw rr0, #music_poweron
        movw rr2, #$0070
        mov r4, #16
        call copy_n
        mov r5, MUS_SHIFT
        movw rr2, #MUS
        mov r4, #MUS_END - MUS
        clr r0
.z:     mov (rr2)+, r0
        dbnz r4, .z
        mov MUS_SHIFT, r5
.out:   pop PS1
        pop r5
        pop r4
        popw rr2
        popw rr0
        ret

; Silence the music for a key click, which has the generators to itself (4E); music_resume puts
; it back. The same instructions whether or not the notes sound, and no work if it is stopped.
; Keeps every register.
music_pause:
        push r0
        mov r0, MUS_STATE
        cmp r0, #1
        br nz, .out
        push PS1
        di
        mov r0, SEQ_FLAGS
        and r0, #$FE
        mov SEQ_FLAGS, r0
        mov SGC, #0
        mov r0, #2
        mov MUS_STATE, r0
        mov r0, #1
        mov MUS_SHIFT, r0       ; the click and what follows start a little later (menu.s)
        pop PS1
.out:   pop r0
        ret

music_resume:
        push r0
        mov r0, MUS_STATE
        cmp r0, #2
        br nz, .out
        push PS1
        di
        mov r0, MUS_SGC
        mov SGC, r0
        mov r0, #1
        mov MUS_STATE, r0
        clr r0
        mov MUS_SHIFT, r0
        mov r0, SEQ_FLAGS
        or r0, #1
        mov SEQ_FLAGS, r0
        pop PS1
.out:   pop r0
        ret

