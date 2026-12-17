; The mixer for games (docs/extensions.md, services 8A-8D): a game's own music on the two tone
; generators, with sound effects over it. Kernel bank MIXER_BANK, at MMU4 (8000-9FFF). The services
; are entered through the extension gate's trampolines (mx_go_*, sprites.s, bank 19) and the tick
; hook from bank 2 (mixerstub.s); each maps this bank for the length of a call.
;
; The music is the menu music's engine (music.s: two voices, sixteenths of a tempo, an envelope
; row for each instrument, notes 3 bytes each) as a copy that keeps its state in the game's
; block instead of fixed RAM, and reads the game's tune through MMU3. Why a copy: music.s runs
; at MMU3 (the menu's tunes are in its own bank), and here the game's data needs that window. The
; tune is a *far pointer*: a bank (MMU3) and an address in 6000-7FFF, which on running past 7FFF
; goes on at 6000 of the next bank (mx_fp_rd_inc, mx_fp_add). Registers of the tick (r0-r9, r12, r13 are
; free there) are all this uses. The block's address is in 016A-016B (the tone sequencer's, so
; 48 and 49 are not for use while the mixer runs).
;
; The block (96 bytes, MX_SIZE). What 8A saves comes first, then the state, zeroed by 8A.
MX_SAVE_FLAGS = $00             ; 0169
MX_SAVE_HOOK = $01              ; 01AC (word)
MX_SAVE_SGC = $03               ; SGC
MX_SAVE_REGS = $04              ; 0042-004D: the generators' levels and periods (12 bytes)
MX_SAVE_WAVE = $10              ; 0060-007F: the wave RAM (32 bytes)
MX_FLAGS = $30                  ; bit 0 music paused, bit 1 a tune is loaded
MX_VOL = $31                    ; the music's volume, 0-16
MX_LOOPS = $32                  ; times the tune has looped (stops at 255)
MX_PHASE = $33                  ; ticks to the next sixteenth
MX_TEMPO = $34                  ; ticks to a sixteenth
MX_BASE = $35                   ; the tune: bank, address (far pointer, 3 bytes)
MX_ENV = $38                    ; its envelope rows (far pointer)
MX_V0 = $3B                     ; the voices, 11 bytes each:
MX_V1 = $46                     ;   +0 far pointer to the next note (bank, address), +3 sixteenths
                                ;   left in the note, +4 its age in ticks (stops at 255), +5 its full
                                ;   level, +6 its instrument, +7 the music's level now (written to the
                                ;   generator unless an effect has it), +8 1 once the note has ended in
                                ;   a rest (it fades), +9 its period (word)
MX_FX = $51                     ; the effects, 5 bytes each for channels 0, 1, 2: +0 far pointer to
                                ;   the next step, +3 ticks left in this step (0: nothing plays), +4
                                ;   the priority
MX_END = $60
MX_SIZE = $60

MXF_PAUSED = $01
MXF_TUNE = $02

        .include "mixer-periods.s"      ; MIXER_NOTE_MIN, MIXER_ENV_LEN, mixer_periods (music.rs)

; ---------------------------------------------------------------- the tick (called by mixer_hook)
; Runs the effects, then the two voices, then SGC. r5 = bit 1 the music plays (a tune is loaded
; and it is not paused), bit 0 a sixteenth begins; rr6 = the block; rr8 = the generator's offset
; (0, 2, 4: 2 x its number) and rr12 = its voice or effect while one runs.
mixer_tick:
        movw rr6, SEQ_ADDR
        clr r5
        mov r0, MX_FLAGS(rr6)
        and r0, #MXF_PAUSED | MXF_TUNE
        cmp r0, #MXF_TUNE
        br nz, .fx
        mov r5, #2
        mov r0, MX_PHASE(rr6)
        dec r0
        br nz, .ph
        mov r0, MX_TEMPO(rr6)   ; a sixteenth begins
        or r5, #1
.ph:    mov MX_PHASE(rr6), r0
.fx:    movw rr12, rr6          ; effects first: one that ends hands its generator back to the
        addw rr12, #MX_FX       ; voice, which then writes its level this tick
        movw rr8, #0
        call mx_effect_tick
        addw rr12, #5
        movw rr8, #2
        call mx_effect_tick
        addw rr12, #5
        movw rr8, #4
        call mx_effect_tick
        movw rr12, rr6
        addw rr12, #MX_V0
        movw rr8, #0
        call mx_voice_tick
        movw rr12, rr6
        addw rr12, #MX_V1
        movw rr8, #2
        call mx_voice_tick
        ; SGC: the two tone generators on (SG2 while an effect plays on it) and the master enable
        ; unless a cart's 49 muted the sound. A sample owns SGC (the DAC sounds only with the tone
        ; generators off): the mixer keeps time and sounds again when the sample ends.
        bbs SYS_FLAGS, #0, .out
        mov r0, #$03
        bbs SYS_FLAGS2, #5, .nm
        or r0, #$80
.nm:    mov r1, MX_FX + 13(rr6)
        cmp r1, #0
        br z, .set
        or r0, #$04
.set:   mov r1, SGC
        cmp r0, r1
        br z, .out
        mov SGC, r0
.out:   ret

; One tick of the effect at rr12 (offset rr8). Its step ends when the ticks run out: the next
; step's ticks (00 ends the effect), period (word) and level.
mx_effect_tick:
        mov r0, 3(rr12)
        cmp r0, #0
        br nz, .run
        ret
.run:   dec r0
        br z, .step
        mov 3(rr12), r0
        ret
.step:  mov r4, @rr12
        mov r2, 1(rr12)
        mov r3, 2(rr12)
        call mx_fp_rd_inc
        cmp r0, #0
        br z, .end
        mov 3(rr12), r0
        call mx_fp_rdw
        cmp r9, #4
        br z, .p2
        movw $0046(rr8), rr0
        br .lv
.p2:    mov SG2TH, r0
        mov SG2TL, r1
.lv:    call mx_fp_rd_inc
        cmp r9, #4
        br z, .l2
        mov $0042(rr8), r0
        br .keep
.l2:    mov SG2L, r0
.keep:  mov @rr12, r4
        mov 1(rr12), r2
        mov 2(rr12), r3
        ret
.end:   clr r0                  ; over: the generator goes back to what the music has on it
        mov 3(rr12), r0
        cmp r9, #4
        br z, .quiet
        movw rr2, rr6
        addw rr2, #MX_V0
        cmp r9, #0
        br z, .v
        addw rr2, #MX_V1 - MX_V0
.v:     movw rr0, 9(rr2)
        movw $0046(rr8), rr0
        mov r0, 7(rr2)
        mov $0042(rr8), r0
        ret
.quiet: clr r0
        mov SG2L, r0
        ret

; Ticks left in the effect on the tone generator of offset r9 (0, 2): r0. Uses rr2.
mx_fx_busy:
        mov r0, r9
        srl r0
        add r0, r9
        add r0, r9              ; 5 x the channel
        clr r2
        mov r3, r0
        addw rr2, rr6
        mov r0, MX_FX + 3(rr2)
        ret

; One tick of the voice at rr12 (generator offset rr8), as music.s's mx_voice_tick.
mx_voice_tick:
        clr r0                  ; r0 = the level wanted
        bbc r5, #1, .write      ; the music is off or paused: silent
        bbc r5, #0, .env
        mov r0, 3(rr12)         ; a sixteenth of the note has gone
        dec r0
        mov 3(rr12), r0
        br nz, .env
        call mx_next
.env:   mov r0, 8(rr12)
        cmp r0, #0
        br z, .play
        mov r0, 7(rr12)         ; after a rest begins: the level halves each tick (about 5 ms)
        srl r0
        br .write
.play:  mov r0, 4(rr12)         ; the note's age, held at 255
        inc r0
        br nz, .age
        mov r0, #$FF
.age:   mov 4(rr12), r0
        clr r0                  ; its instrument's row of the tune's envelopes: 1 + length each
        mov r1, 6(rr12)
        mult rr0, #MIXER_ENV_LEN + 1
        mov r4, MX_ENV(rr6)
        mov r2, MX_ENV + 1(rr6)
        mov r3, MX_ENV + 2(rr6)
        call mx_fp_add
        call mx_fp_rd              ; the row's first byte: the age is halved 1, 2 or 3 times (10, 20, 40 ms)
        mov r1, r0
        mov r0, 4(rr12)
.step:  srl r0
        dbnz r1, .step
        cmp r0, #MIXER_ENV_LEN - 1
        br ule, .idx
        mov r0, #MIXER_ENV_LEN - 1
.idx:   inc r0                  ; past the step byte
        mov r1, r0
        clr r0
        call mx_fp_add
        call mx_fp_rd              ; 0-16
        mov r1, r0
        mov r0, 5(rr12)         ; level x envelope / 16, then x volume / 16
        call mx_scale
        mov r1, MX_VOL(rr6)
        call mx_scale
.write: mov r1, r0
        call mx_fx_busy
        cmp r0, #0
        br nz, .own
        mov r0, 7(rr12)         ; SGnL, only when it changes
        cmp r0, r1
        br z, .done
        mov r0, r1
        mov 7(rr12), r0
        mov $0042(rr8), r0
        ret
.own:   mov r0, r1              ; an effect has the generator: keep the music's level for its end
        mov 7(rr12), r0
.done:  ret

; r0 = r0 x r1 / 16 (r1 0-16). Uses rr2.
mx_scale:  clr r2
        mov r3, r0
        mult rr2, r1
        swap r3
        and r3, #$0F
        swap r2
        or r3, r2
        mov r0, r3
        ret

; The voice's next note (when the last has run out): rr12 = its voice, rr8 = its generator's
; offset. The list ends in 00; the voice then goes back to its first note (both lists are the same
; length, so the two voices loop together), and the first voice counts the loop.
mx_next:
        mov r4, @rr12
        mov r2, 1(rr12)
        mov r3, 2(rr12)
.rd:    call mx_fp_rd_inc          ; the length in sixteenths
        cmp r0, #0
        br nz, .got
        cmp r9, #0
        br nz, .go
        mov r0, MX_LOOPS(rr6)
        inc r0
        br z, .go               ; 255 stays
        mov MX_LOOPS(rr6), r0
.go:    call mx_stream_ptr
        br .rd
.got:   mov 3(rr12), r0
        call mx_fp_rd_inc          ; the note (the BIOS's number; 00 a rest)
        mov r1, r0
        call mx_fp_rd_inc          ; instrument (bits 5-7) and level (0-4)
        mov @rr12, r4
        mov 1(rr12), r2
        mov 2(rr12), r3
        cmp r1, #0
        br z, .rest
        mov r2, r0
        and r0, #$1F
        mov 5(rr12), r0
        and r2, #$E0
        swap r2
        srl r2
        mov 6(rr12), r2
        clr r0
        mov 4(rr12), r0         ; a new note: its age 0, no fade
        mov 8(rr12), r0
        sub r1, #MIXER_NOTE_MIN
        clr r2
        mov r3, r1
        addw rr2, rr2
        addw rr2, #mixer_periods
        movw rr0, @rr2
        movw 9(rr12), rr0
        call mx_fx_busy
        cmp r0, #0
        br nz, .done            ; an effect has the generator: the period waits for its end
        movw rr0, 9(rr12)
        movw $0046(rr8), rr0
.done:  ret
.rest:  mov r0, #1
        mov 8(rr12), r0
        ret

; The start of this voice's note list (offset r9: 0 or 2) as a far pointer in r4:rr2.
mx_stream_ptr:
        mov r1, r9

; The far pointer in r4:rr2 = the tune plus the word at header offset r1. Uses rr0.
mx_hdr_ptr:
        call mx_fp_base
        clr r0
        call mx_fp_add
        call mx_fp_rdw
        call mx_fp_base
        jmp mx_fp_add

; ---------------------------------------------------------------- far pointers
; A far pointer is a bank in r4 and an address in 6000-7FFF in rr2. Reads map the bank at MMU3
; (the caller of the tick or the service puts it back). Going past 7FFF goes to 6000 of the
; next bank.

; r0 = the byte at r4:rr2.
mx_fp_rd:  mov MMU3, r4
        mov r0, @rr2
        ret

; r0 = the byte at r4:rr2, and the pointer moves on one.
mx_fp_rd_inc:
        mov MMU3, r4
        mov r0, (rr2)+
        cmp r2, #$80
        br nz, .ok
        mov r2, #$60
        inc r4
.ok:    ret

; rr0 = the big-endian word at r4:rr2, and the pointer moves on two.
mx_fp_rdw: call mx_fp_rd_inc
        push r0
        call mx_fp_rd_inc
        mov r1, r0
        pop r0
        ret

; r4:rr2 moves on by rr0 (the tune is under 32 KB, so no carry out of 16 bits).
mx_fp_add: addw rr2, rr0
.n:     cmp r2, #$80
        br c, .ok
        sub r2, #$20
        inc r4
        br .n
.ok:    ret

; r4:rr2 = the tune's start (the block's MX_BASE).
mx_fp_base:
        mov r4, MX_BASE(rr6)
        mov r2, MX_BASE + 1(rr6)
        mov r3, MX_BASE + 2(rr6)
        ret

; ---------------------------------------------------------------- the services
; Each runs with interrupts masked, and keeps every register but its outputs (docs/extensions.md).

; Leave a service: the registers back (mx_push's pushes), the flags as they were, carry clear.
        .macro mx_push
        push PS1
        di
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr6
        pushw rr8
        pushw rr12
        .endm
        .macro mx_pop
        popw rr12
        popw rr8
        popw rr6
        popw rr4
        popw rr2
        popw rr0
        pop PS1
        .endm

; rr6 = the running mixer's block (016A); Z set if the mixer runs (the tick hook is its own).
mx_block:
        movw rr6, TICK_HOOK
        cmpw rr6, #mixer_hook
        movw rr6, SEQ_ADDR
        ret

; 8A: rr0 = the block, r4:rr2 = a tune (r4 = 0: none).
mixer_start:
        cmp r4, #0              ; a tune must be a far address (6000-7FFF), as the tick reads it
        br z, .addr_ok          ;   through MMU3: anything else is refused, carry set, nothing done
        cmp r2, #$60
        br c, .addr_bad
        cmp r2, #$80
        br c, .addr_ok
.addr_bad:
        setc
        ret
.addr_ok:
        mx_push
        movw rr6, rr0
        movw rr0, TICK_HOOK
        cmpw rr0, #mixer_hook
        br nz, .first
        movw rr6, SEQ_ADDR      ; running: a second 8A changes the tune in the block it began
        br .tune
.first: call mx_save
.tune:  mov r0, MX_FLAGS(rr6)
        and r0, #$FF ^ (MXF_PAUSED | MXF_TUNE)
        mov MX_FLAGS(rr6), r0
        cmp r4, #0
        br z, .done
        clr r0                  ; the tune's address as a far pointer
        clr r1
        call mx_fp_add
        mov MX_BASE(rr6), r4
        mov MX_BASE + 1(rr6), r2
        mov MX_BASE + 2(rr6), r3
        mov r1, #10             ; the tempo
        call mx_hdr_byte
        mov MX_TEMPO(rr6), r0
        mov r1, #4              ; the envelopes
        call mx_hdr_ptr
        mov MX_ENV(rr6), r4
        mov MX_ENV + 1(rr6), r2
        mov MX_ENV + 2(rr6), r3
        mov r1, #6              ; the two voices' waveforms
        call mx_hdr_ptr
        movw rr8, #$0060
        call mx_wave_copy
        mov r1, #8
        call mx_hdr_ptr
        movw rr8, #$0070
        call mx_wave_copy
        movw rr12, rr6          ; the voices: at their first notes, one sixteenth to go
        addw rr12, #MX_V0
        clr r1
        call .voice
        movw rr12, rr6
        addw rr12, #MX_V1
        mov r1, #2
        call .voice
        mov r0, #1
        mov MX_PHASE(rr6), r0
        clr r0
        mov MX_LOOPS(rr6), r0
        mov r0, MX_FLAGS(rr6)
        or r0, #MXF_TUNE
        mov MX_FLAGS(rr6), r0
.done:  mx_pop
        clrc
        ret
.voice: call mx_hdr_ptr
        mov @rr12, r4
        mov 1(rr12), r2
        mov 2(rr12), r3
        mov r0, #1
        mov 3(rr12), r0
        clr r0
        mov 4(rr12), r0
        mov 8(rr12), r0
        ret

; r0 = the byte at the tune plus r1 (0-255).
mx_hdr_byte:
        call mx_fp_base
        clr r0
        call mx_fp_add
        jmp mx_fp_rd

; Copy 16 bytes from r4:rr2 to rr8 (wave RAM).
mx_wave_copy:
        mov r5, #16
.l:     call mx_fp_rd_inc
        mov (rr8)+, r0
        dbnz r5, .l
        ret

; The first 8A: rr6 = the block. Saves what the game had (0169, the hook, SGC, the generators'
; levels and periods, the wave RAM), clears the state, silences the generators and arms the hook.
; Keeps r4 and rr2 (the tune).
mx_save:
        mov r0, SEQ_FLAGS
        mov MX_SAVE_FLAGS(rr6), r0
        movw rr0, TICK_HOOK
        movw MX_SAVE_HOOK(rr6), rr0
        mov r0, SGC
        mov MX_SAVE_SGC(rr6), r0
        push r4
        pushw rr2
        movw rr0, #$0042
        movw rr8, rr6
        addw rr8, #MX_SAVE_REGS
        mov r5, #12
        call mx_copy
        movw rr0, #$0060
        movw rr8, rr6
        addw rr8, #MX_SAVE_WAVE
        mov r5, #32
        call mx_copy
        movw rr8, rr6           ; the state, all 00 but the volume
        addw rr8, #MX_FLAGS
        mov r5, #MX_END - MX_FLAGS
        clr r0
.z:     mov (rr8)+, r0
        dbnz r5, .z
        mov r0, #16
        mov MX_VOL(rr6), r0
        popw rr2
        pop r4
        clr r0                  ; silent until the first note
        mov SG0L, r0
        mov SG1L, r0
        mov SG2L, r0
        movw SEQ_ADDR, rr6
        movw rr0, #mixer_hook
        movw TICK_HOOK, rr0
        mov r0, SEQ_FLAGS
        or r0, #1
        mov SEQ_FLAGS, r0
        ret

; Copy r5 bytes from rr0 to rr8. Uses rr2 and r0.
mx_copy: movw rr2, rr0
.l:     mov r0, (rr2)+
        mov (rr8)+, r0
        dbnz r5, .l
        ret

; 8B: rr0 = the block, r2 = 0 stop, 1 pause, 2 resume, 3 volume r3 (0-16).
mixer_control:
        mx_push
        call mx_block
        br nz, .out
        cmp r2, #0
        br nz, .not0
        call mx_stop
        br .out
.not0:  mov r0, MX_FLAGS(rr6)
        cmp r2, #1
        br nz, .n1
        or r0, #MXF_PAUSED
        br .setf
.n1:    cmp r2, #2
        br nz, .n2
        and r0, #$FF ^ MXF_PAUSED
        br .setf
.n2:    cmp r2, #3
        br nz, .out
        cmp r3, #17
        br c, .vol
        mov r3, #16
.vol:   mov MX_VOL(rr6), r3
        br .out
.setf:  mov MX_FLAGS(rr6), r0
.out:   mx_pop
        clrc
        ret

; Stop the mixer (rr6 = its block): the hook and 0169 back, the generators silent and then as
; the game had them, the wave RAM back, SGC back unless a sample has it. The tone sequencer's
; address (016A-016B), which held the block's, is 0000, so when the hook was the BIOS's tone
; sequencer a channel 0 sequence that ran at 8A comes back stopped (running and sounding off, SGC
; bit 0 off, as 49 r1 = 0 leaves it). A cart's own hook keeps its 0169 bits as they were.
mx_stop:
        movw rr0, MX_SAVE_HOOK(rr6)
        movw TICK_HOOK, rr0
        mov r4, #$FF            ; the mask for 0169 and SGC
        cmpw rr0, #tone_hook
        br nz, .own
        mov r0, MX_SAVE_FLAGS(rr6)
        bbc r0, #0, .own        ; channel 0 was not running
        mov r4, #$F6
.own:   mov r0, MX_SAVE_FLAGS(rr6)
        and r0, r4
        mov SEQ_FLAGS, r0
        movw rr0, #0
        movw SEQ_ADDR, rr0
        bbs SYS_FLAGS, #0, .sample
        mov SGC, #0
.sample:
        movw rr8, rr6
        addw rr8, #MX_SAVE_REGS
        movw rr2, #$0042
        mov r5, #12
        call mx_copy_back
        movw rr8, rr6
        addw rr8, #MX_SAVE_WAVE
        movw rr2, #$0060
        mov r5, #32
        call mx_copy_back
        bbs SYS_FLAGS, #0, .out
        mov r0, MX_SAVE_SGC(rr6)
        bbs r4, #0, .sgc        ; the sequencer's channel 0 stopped: its generator off too
        and r0, #$FE
.sgc:   mov SGC, r0
.out:   ret

; Copy r5 bytes from rr8 to rr2.
mx_copy_back:
        mov r0, (rr8)+
        mov (rr2)+, r0
        dbnz r5, mx_copy_back
        ret

; 8C: rr0 = the block, r4:rr2 = the effect. Carry set if refused: no mixer running, a channel
; other than 0-2, or a priority lower than what plays on that channel.
mixer_effect:
        mx_push
        call mx_block
        br nz, .refuse
        clr r0
        clr r1
        call mx_fp_add             ; the address as a far pointer
        call mx_fp_rd_inc          ; +0 the channel
        cmp r0, #3
        br uge, .refuse
        mov r5, r0
        call mx_fp_rd_inc          ; +1 the priority
        mov r8, r0
        clr r12                 ; the channel's record: 5 bytes each
        mov r13, r5
        sll r13
        sll r13
        add r13, r5
        addw rr12, rr6
        addw rr12, #MX_FX
        mov r0, 3(rr12)
        cmp r0, #0
        br z, .go
        mov r0, 4(rr12)         ; something plays: only a priority no higher than the new one gives way
        cmp r0, r8
        br ugt, .refuse
.go:    mov @rr12, r4           ; the first step, which the next tick begins
        mov 1(rr12), r2
        mov 2(rr12), r3
        mov r0, r8
        mov 4(rr12), r0
        mov r0, #1
        mov 3(rr12), r0
        mx_pop
        clrc
        ret
.refuse:
        mx_pop
        setc
        ret

; 8D: rr0 = the block. r2: bit 0 the music sounds, bits 1-3 an effect plays on channel 0-2;
; r3 = the loops. Not running: both 00. Keeps all but rr2.
mixer_status:
        pushw rr0
        pushw rr4
        pushw rr6
        pushw rr8
        call mx_block
        br nz, .none
        clr r2
        mov r0, MX_FLAGS(rr6)
        and r0, #MXF_PAUSED | MXF_TUNE
        cmp r0, #MXF_TUNE
        br nz, .f0
        mov r2, #1
.f0:    mov r0, MX_FX + 3(rr6)
        cmp r0, #0
        br z, .f1
        or r2, #2
.f1:    mov r0, MX_FX + 8(rr6)
        cmp r0, #0
        br z, .f2
        or r2, #4
.f2:    mov r0, MX_FX + 13(rr6)
        cmp r0, #0
        br z, .loops
        or r2, #8
.loops: mov r3, MX_LOOPS(rr6)
        br .out
.none:  clr r2
        clr r3
.out:   popw rr8
        popw rr6
        popw rr4
        popw rr0
        clrc
        ret

        .if $ > $A000
        .error "the mixer has run past its bank (8000-9FFF)"
        .endif
