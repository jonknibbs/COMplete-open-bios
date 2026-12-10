; Sound (spec section 6, "Sound and link"; 3.1): the sample player and services 33, 34, 4E,
; 4F, 84; the tone sequencer, 48, 49, 4A, 4B and the default tick hook.
;
; The player state is register bank 38 as the spec lays it out (carts run their own players
; on it): r1 decoder state (0-7; 9 and 8 are the two start-up steps), rr2/r4 the next data
; byte, r5 L's high byte, rr6/r8 the end, r9-r11 the Timer1 handler to put back. The ADPCM,
; note and envelope tables and the waveform are in kernel bank SND_BANK, read through MMU4.

; ---------------------------------------------------------------- 34 sound control
; r0 bit 2 -> 00A8 bit 1; bits 0-1: 0 stop, 1 start, 2 stop without restore. Out: r0 & 3.
svc_sound:
        push PS1
        di
        bclr SYS_FLAGS, #1
        bbc r0, #2, .mode
        bset SYS_FLAGS, #1
.mode:  and r0, #3
        br z, .stop
        cmp r0, #2
        br z, .halt
        cmp r0, #1
        br nz, .out
        call sample_start
        movw rr0, VEC_TIMER1
        br .out
.stop:  call sample_stop
        br .out
.halt:  call timer1_normal
        movw rr0, #systick      ; r0:r1 = the new Timer1 vector (modes 1, 2)
        movw VEC_TIMER1, rr0
        mov SGC, #0
.out:   pop PS1
        ret

; Timer1 back at the system tick's rate, the dividers restarted.
timer1_normal:
        mov TM1D, #$18
        mov TM1C, #$81
        mov SCAN_DIV, #4
        mov TIMER_DIV, #10
        bclr SYS_FLAGS2, #6
        ret

; Stop as 34 mode 0. Keeps every register.
sample_stop:
        push PS1
        di
        push PS0
        mov PS0, #TICK_PS0
        and SYS_FLAGS, #$F8
        call timer1_normal
        movw VEC_TIMER1, rr10
        mov BANK_TIMER1, r9
        mov r0, SGC             ; no tone on: ramp the DAC down, then sound off
        and r0, #7
        br nz, .keep
        mov r0, SGDA
.down:  cmp r0, #0
        br z, .off
        dec r0
        mov SGDA, r0
        nop                     ; 32 cycles a step (spec 6, Sound, 84 end)
        nop
        nop
        br .down
.off:   mov SGC, #0
.keep:  pop PS0
        pop PS1
        ret

; Start (or resume) the player on bank 38's position (34 mode 1). Interrupts are off.
sample_start:
        push r0
        push PS0
        mov PS0, #TICK_PS0
        movw rr10, VEC_TIMER1
        mov r9, BANK_TIMER1
        movw rr12, #sample_irq
        movw VEC_TIMER1, rr12
        mov r1, #9              ; the two start-up steps first
        pop PS0
        mov BANK_TIMER1, #KERNEL_BANK
        mov TM1D, #$D0
        mov TM1C, #$80
        bset SYS_FLAGS2, #6
        mov PLAY_DIV, #3
        mov PLAY_TICK, #118
        mov PLAY_LEVEL, #$80
        bclr SYS_FLAGS, #2      ; the low nibble first
        bbs SYS_FLAGS2, #5, .muted
        mov r0, SGC
        and r0, #$88
        br nz, .on
        mov SGC, #$88
.up:    mov SGDA, r0
        inc r0
        cmp r0, #$80
        br nz, .up
.on:    mov SGC, #$88
.muted: bset SYS_FLAGS, #0
        pop r0
        ret

; The player: Timer1 at about 24 kHz, on bank 38. Every 3rd interrupt: SGDA = V, then decode
; the next code into V; at the end stop and post A0; every 40 samples, the system tick.
sample_irq:
        dec PLAY_DIV
        br z, .play
        jmp irq_tail
.play:  mov PLAY_DIV, #3
        mov SGDA, PLAY_LEVEL
        mov r15, MMU3
        mov MMU3, r4
        mov r0, @rr2
        mov MMU3, r15
        bbs SYS_FLAGS, #2, .high
        bset SYS_FLAGS, #2
        br .code
.high:  swap r0
        bclr SYS_FLAGS, #2
        incw rr2
        cmp r2, #$80
        br nz, .code
        mov r2, #$60
        inc r4
.code:  and r0, #$0F
        mov r15, r0             ; bit 0: the sign
        srl r0                  ; the magnitude
        mov r13, r1
        sll r13
        sll r13
        sll r13
        add r13, r0
        clr r12
        push MMU4
        mov MMU4, #SND_BANK
        mov r0, ADPCM_NEXT(rr12)
        mov r1, r0
        mov r0, ADPCM_STEP(rr12)
        pop MMU4
        mov r12, PLAY_LEVEL
        bbs r15, #0, .sub
        add r12, r0
        br nc, .level
        mov r12, #$FF
        br .level
.sub:   sub r12, r0
        br nc, .level
        clr r12
.level: mov PLAY_LEVEL, r12
        cmp r4, r8
        br nz, .tick
        cmpw rr2, rr6
        br c, .tick
        call sample_stop
        mov r0, #EV_SAMPLE      ; the parameter (r1) is the decoder state
        call event_post
.tail:  jmp irq_tail
.tick:  dec PLAY_TICK
        br nz, .tail
        mov PLAY_TICK, #40
        jmp systick

; Power-on and wake set-up (bank 8).
sound_init:
        far2 sound_init_far

; ---------------------------------------------------------------- 4E click
svc_click:
        pushw rr0
        pushw rr2
        mov r1, #$03            ; kernel 3FDC6: bank 1F, 1DC6
        movw rr2, #$FDC6
        call svc_sample_load
        mov r0, #5
        call svc_sound
.wait:  call svc_sample_done
        br nc, .wait
        popw rr2
        popw rr0
        ret

; The stream's end: the first interrupt that finds 00A8 bit 1 clear.
stream_end:
        and SGC, #$FC
        call sample_stop
        mov r0, #EV_SAMPLE
        clr r1
        call event_post
        jmp systick

; The stream's Timer1 handler, on bank 38.
stream_irq:
        bbc SYS_FLAGS, #1, stream_end
        mov SGC, #$88
        mov SGDA, r8
        mov r15, MMU3
        push MMU4
        mov MMU3, r4
        mov r0, r4
        inc r0
        mov MMU4, r0
        movw rr12, #$0060       ; 16 bytes to each generator's wave RAM
        movw rr0, (rr2)+        ; unrolled, by words: the copy fits SGDA's 636-cycle hold of b
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        movw rr0, (rr2)+
        movw (rr12)+, rr0
        mov r0, (rr2)+
        mov r5, (rr2)+
        mov r8, r5              ; for the next interrupt
        pop MMU4
        mov MMU3, r15
        mov r1, #3              ; b held 635 cycles, spec 636 (spec 6, Sound, 84 step timing)
.d1:    dbnz r1, .d1
        nop
        mov SGC, #$8B
        mov SGDA, r0
        mov r1, #62             ; a held 630 cycles
.d2:    dbnz r1, .d2
        nop
        nop
        mov SGDA, #$88
        cmp r2, #$80
        br c, .count
        sub r2, #$20
        inc r4
.count: decw rr6
        br nz, .tick
        bclr SYS_FLAGS, #1
.tick:  jmp systick

; ---------------------------------------------------------------- 33, 4F, 4A, 4B, 48, 84: in kernel bank 8 (far2)
svc_sample_load:
        far2 sample_load_far
svc_sample_done:
        far2 sample_done_far
svc_tone_done0:
        far2 tone_done0_far
svc_tone_done1:
        far2 tone_done1_far
svc_tone_seq:
        far2 tone_seq_far
svc_wave_stream:
        far2 wave_stream_far

; ---------------------------------------------------------------- 49 tone control
; r0 channel, r1: 0 stop, 1 play the entry, 3 mute, 4 unmute, other: refresh. Keeps every
; register.
svc_tone_ctl:
        push PS1
        di
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr6
        pushw rr12
        call tone_ctl
        popw rr12
        popw rr6
        popw rr4
        popw rr2
        popw rr0
        pop PS1
        ret

tone_ctl:
        call tone_channel
        cmp r1, #1
        br z, tone_play
        cmp r1, #0
        br z, tone_stop
        cmp r1, #3
        br nz, .unmute
        bset SYS_FLAGS2, #5
        br tone_refresh
.unmute:
        cmp r1, #4
        br nz, tone_refresh
        bclr SYS_FLAGS2, #5
        br tone_refresh

; Channel r0 (0, or anything else for 1): r0 and rr12 = 0 or 1, r4 its "running" bit in 0169,
; r5 its running and sounding bits, r7 its generator's bit in SGC.
tone_channel:
        clr r12
        mov r4, #$01
        mov r5, #$09
        mov r7, #$01
        cmp r0, #0
        br z, .c0
        mov r0, #1
        mov r4, #$10
        mov r5, #$90
        mov r7, #$02
.c0:    mov r13, r0
        ret

; Stop the channel, then refresh SGC bit 7.
tone_stop:
        mov r2, SEQ_FLAGS
        mov r3, r5
        com r3
        and r2, r3
        mov SEQ_FLAGS, r2
        mov r3, r7
        com r3
        and SGC, r3
        bbs SYS_FLAGS, #0, tone_refresh
        bclr SGC, #3
; SGC bit 7 on if not muted and a generator or the DAC is on.
tone_refresh:
        mov r2, SGC
        and r2, #$7F
        bbs SYS_FLAGS2, #5, .set
        mov r3, r2
        and r3, #$0F
        br z, .set
        or r2, #$80
.set:   mov SGC, r2
        ret

; Play the entry at the channel's address (49 r1 = 1).
tone_play:
        clr r2
        mov ENV_POS(rr12), r2
        mov ENV_DONE(rr12), r2
        mov ENV_LEVEL(rr12), r2
        mov r2, ENV_FLAGS
        or r2, r4
        mov ENV_FLAGS, r2
        call tone_entry
        mov SEQ_STEPS(rr12), r3
        cmp r1, #0
        br z, tone_stop
        mov r3, r7
        com r3
        cmp r1, #$80
        br nz, .note
        and SGC, r3             ; a rest: generator off, only "running"
        mov r2, SEQ_FLAGS
        mov r3, r5
        com r3
        and r2, r3
        or r2, r4
        mov SEQ_FLAGS, r2
        ret
.note:  clr r2
        mov r3, r1
        sll r3
        rlc r2
        push MMU4
        mov MMU4, #SND_BANK
        movw rr2, NOTE_TABLE(rr2)
        pop MMU4
        sll r13
        movw $0046(rr12), rr2   ; SGnTH, SGnTL
        srl r13
        mov SGDA, #$80
        mov r2, r7
        or r2, #$88
        bbc SYS_FLAGS2, #5, .loud
        and r2, #$7F
.loud:  or SGC, r2
        mov r2, SGC             ; k: SGC bits 0-3 set
        clr r3
        mov r6, #4
.bits:  srl r2
        br nc, .nb
        inc r3
.nb:    dbnz r6, .bits
        mov SEQ_K, r3           ; the other channel takes the new k at its next envelope step
        sll r13
        clr r2
        mov $0042(rr12), r2     ; this level: 0 until the envelope's first step
        srl r13
        mov r2, SEQ_FLAGS
        or r2, r5
        mov SEQ_FLAGS, r2
        ret

; The channel's current entry: r1 note, r2 volume, r3 duration. Uses r6.
tone_entry:
        sll r13
        movw rr2, SEQ_ADDR(rr12)
        srl r13
        mov r1, SEQ_BANK(rr12)
        push MMU2
        mov MMU2, r1
        mov r1, (rr2)+
        mov r6, (rr2)+
        mov r3, @rr2
        pop MMU2
        mov r2, r6
        ret

; The default tick hook: every 5th tick a step (count each running channel's entry down and
; play the next at 0), the other ticks an envelope step. 0176 counts down: a tick that finds
; it 0 or 1 is the step and sets it to 5 (spec 6, default tick hook, Phase). On the system
; tick's bank.
tone_hook:
        mov r0, SEQ_TICK
        cmp r0, #2
        br nc, .env
        mov r0, #5
        mov SEQ_TICK, r0
        clr r0
        call .step
        mov r0, #1
.step:  call tone_channel
        mov r2, SEQ_FLAGS
        and r2, r4
        br z, .ret
        mov r2, SEQ_STEPS(rr12)
        dec r2
        mov SEQ_STEPS(rr12), r2
        br nz, .ret
        sll r13
        movw rr2, SEQ_ADDR(rr12)
        addw rr2, #3
        movw SEQ_ADDR(rr12), rr2
        srl r13
        jmp tone_play
.ret:   ret
.env:   dec r0
        mov SEQ_TICK, r0
        clr r0
        call .ch
        mov r0, #1
.ch:    call tone_channel
        mov r2, SEQ_FLAGS
        and r2, r4
        br z, .ret
        mov r2, ENV_DONE(rr12)
        cmp r2, #0
        br nz, .ret
        mov r2, SEQ_FLAGS       ; the instrument
        cmp r0, #0
        br z, .i0
        swap r2
.i0:    srl r2
        and r2, #3
        mov r3, ENV_POS(rr12)
        cmp r2, #0              ; instrument 0 reads RAM from 0000 (spec)
        br z, .read
        add r2, #hi(ENV_BASE)
.read:  push MMU4
        mov MMU4, #SND_BANK
        mov r1, @rr2
        pop MMU4
        mov r6, #3              ; channel 0 moves 3 a step, channel 1 one
        cmp r0, #0
        br z, .adv
        mov r6, #1
.adv:   add r3, r6
        br nc, .pos
        mov r3, #$FF
.pos:   mov ENV_POS(rr12), r3
        cmp r1, #0
        br z, .fin
        sub r1, #$80
        sll r1
        br nz, .lev
.fin:   clr r1
        mov r2, #1
        mov ENV_DONE(rr12), r2
        mov r2, ENV_FLAGS
        and r2, #$FE
        mov ENV_FLAGS, r2
.lev:   mov ENV_LEVEL(rr12), r1
        push r1                 ; SGnL = volume / k * e / 255
        call tone_entry
        pop r1
        mov r6, SEQ_K
        mov r7, r6
        cmp r7, #0
        br nz, .k
        mov r7, #1
.k:     mov r3, r2
        clr r2
        div rr2, rr6
        mult rr2, r1
        div rr2, #255
        sll r13
        mov $0042(rr12), r3
        ret

; ---------------------------------------------------------------- kernel bank 8
; Set-up code that neither runs at interrupt time nor reads cart memory, at MMU2 through
; `far2` stubs (gate.s: interrupts are safe there). The `.data` counter holds this place;
; uart.s continues it.
        .data
        .bank 8
        .org $4000

; ---------------------------------------------------------------- 33 load sample
; The header at 24-bit address r1:rr2 into bank 38. Out: r4 = the header's bank.
sample_load_far:
        push PS1
        di
        bbc SYS_FLAGS, #0, .idle
        call sample_stop
.idle:  pushw rr0
        pushw rr2
        push r5
        pushw rr6
        pushw rr8
        mov r8, r1              ; bank = A >> 13
        mov r9, r2
        mov r0, #3
.bank:  sll r9
        rlc r8
        dbnz r0, .bank
        mov r4, r8
        call .wrap
        push MMU3
        mov MMU3, r4
        mov r5, (rr2)+          ; L, high byte first
        mov r6, (rr2)+
        mov r7, (rr2)+
        pop MMU3
        call .wrap              ; the first data byte, wrapped inside the header's bank
        movw rr8, rr2           ; the end: (offset of the data + L) in 8 KiB banks, plus
        and r8, #$1F            ; L's high byte as banks (spec: Errors)
        addw rr8, rr6
        clr r1
        rlc r1
        sll r1
        sll r1
        sll r1
        mov r0, r8
        swap r0
        srl r0
        and r0, #7
        add r0, r1
        add r0, r5
        add r0, r4
        and r8, #$1F
        or r8, #$60
        movw rr6, rr8
        mov r8, r0
        push PS0                ; r2-r8 into the player's bank
        pushw rr2
        pushw rr4
        pushw rr6
        push r8
        mov PS0, #TICK_PS0
        pop r8
        popw rr6
        popw rr4
        popw rr2
        pop PS0
        popw rr8
        popw rr6
        pop r5
        popw rr2
        popw rr0
        pop PS1
        ret
.wrap:  and r2, #$1F
        or r2, #$60
        ret

; ---------------------------------------------------------------- 4F sample done?
sample_done_far:
        bbs SYS_FLAGS, #0, done_busy
        push r0
        mov r0, #EV_SAMPLE
done_remove:
        call queue_remove_one
        pop r0
        setc
        ret
done_busy:
        clrc
        ret

; 4A, 4B: channel 0 / 1 still running: carry clear; otherwise remove the oldest A5 / A6.
tone_done0_far:
        push r0
        mov r0, SEQ_FLAGS
        bbs r0, #0, .busy
        mov r0, #$A5
        br done_remove
.busy:  pop r0
        br done_busy
tone_done1_far:
        push r0
        mov r0, SEQ_FLAGS
        bbs r0, #4, tone_done0_far.busy
        mov r0, #$A6
        br done_remove

; Remove the oldest queued event with code r0, keeping the others in order. Keeps every
; register.
queue_remove_one:
        push PS1
        di
        pushw rr2
        pushw rr4
        pushw rr6
        push r8
        clr r8                  ; removed one
        movw rr2, QUEUE_READ    ; read from rr2, write back at rr4
        movw rr4, rr2
.next:  movw rr6, QUEUE_WRITE
        cmpw rr2, rr6
        br z, .end
        mov r6, (rr2)+
        mov r7, (rr2)+
        cmpw rr2, #QUEUE_END
        br nz, .chk
        movw rr2, #QUEUE
.chk:   cmp r8, #0
        br nz, .keep
        cmp r6, r0
        br nz, .keep
        inc r8
        br .next
.keep:  mov (rr4)+, r6
        mov (rr4)+, r7
        cmpw rr4, #QUEUE_END
        br nz, .next
        movw rr4, #QUEUE
        br .next
.end:   movw QUEUE_WRITE, rr4
        pop r8
        popw rr6
        popw rr4
        popw rr2
        pop PS1
        ret

; ---------------------------------------------------------------- 48 set tone sequence
; Channel r0, instrument r1 bits 0-1, 24-bit address r4:rr2. Out: r1 * 2, r2 the window
; address's high byte, r4 the bank.
tone_seq_far:
        push r1
        clr r1
        call svc_tone_ctl       ; stop the channel
        pop r1
        and r1, #3              ; only the instrument bits come back (spec 6, 48)
        sll r1
        push PS1
        di
        push r5
        push r6
        mov r5, r2              ; bank = r4 * 8 + r2 >> 5
        swap r5
        srl r5
        and r5, #7
        sll r4
        sll r4
        sll r4
        add r4, r5
        and r2, #$1F
        add r2, #$40
        mov r5, r1
        and r5, #6
        mov r6, SEQ_FLAGS
        cmp r0, #0
        br nz, .c1
        movw SEQ_ADDR, rr2
        mov SEQ_BANK, r4
        and r6, #$F9
        br .set
.c1:    movw SEQ_ADDR + 2, rr2
        mov SEQ_BANK + 1, r4
        swap r5
        swap r1                 ; channel 1: r1 comes back swapped (conformance/48.toml)
        and r6, #$9F
.set:   or r6, r5
        mov SEQ_FLAGS, r6
        pop r6
        pop r5
        pop PS1
        ret

; ---------------------------------------------------------------- 84 wave stream
; rr2/r4 the first 34-byte frame, rr6 the number of frames.
wave_stream_far:
        push PS1
        di
        push PS0
        pushw rr2
        push r4
        pushw rr6
        mov PS0, #TICK_PS0
        popw rr6
        pop r4
        popw rr2
        movw rr10, VEC_TIMER1
        mov r9, BANK_TIMER1
        movw rr12, #stream_irq
        movw VEC_TIMER1, rr12
        pop PS0
        mov BANK_TIMER1, #KERNEL_BANK
        or SYS_FLAGS, #3
        mov TM1D, #$15
        mov TM1C, #$81
        mov SG0L, #$1F
        mov SG1L, #$02
        pushw rr0
        movw rr0, #$278
        movw SG0TH, rr0
        movw SG1TH, rr0
        popw rr0
        pop PS1
        ret

; Power-on and wake: the default link rings, the waveform in both generators, and the
; player's saved Timer1 handler (so a 34 stop before any start puts the tick back).
sound_init_far:
        movw rr0, #TX_RING
        movw TX_BASE, rr0
        movw TX_READ, rr0
        movw TX_WRITE, rr0
        movw rr0, #RX_RING
        movw RX_BASE, rr0
        movw RX_READ, rr0
        movw RX_WRITE, rr0
        movw rr0, #8
        movw TX_SIZE, rr0
        movw RX_SIZE, rr0
        mov URTC, #0
        push MMU3
        mov MMU3, #SND_BANK
        movw rr2, #0
.wave:  mov r0, WAVE_TABLE - $2000(rr2)
        mov $0060(rr2), r0
        mov $0070(rr2), r0
        incw rr2
        cmp r3, #16
        br nz, .wave
        pop MMU3
        push PS0
        mov PS0, #TICK_PS0
        movw rr10, #systick
        mov r9, #KERNEL_BANK
        pop PS0
        ret
        .program
