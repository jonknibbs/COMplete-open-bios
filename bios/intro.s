; The start-up intro (docs/plan.md section 6, item 1): at power-on, a short animation of our own
; and a robot voice saying "completely reactivated" (assets/voice.pcm, made by tools/voice.sh,
; encoded into kernel bank VOICE_BANK by crates/obios). Our own design in the four shades: a
; line draws across the screen and opens into a dark band, the wordmark spells itself in it
; as the voice speaks, a bar fills below it, then the band closes to a line and the line to
; nothing. About 3.95 seconds from power-on to the menu (the voice alone is 2.35). Any key or touch skips it (and is used up: it does not reach the
; menu); Power turns the console off. Settings has a row to turn it off (SET_INTRO, menu.s).
;
; Runs from kernel bank INTRO_BANK at MMU3 (6000-7FFF), with bank 3 at MMU4, called by
; `power_on_show` (menu.s) before the greeting. Power-on only: not on a wake or after a cart.
;
; It keeps the tick's power-on history (the console's, which the cart launch timing follows:
; spec 2.5, menu.s `boot_tick`): while the voice plays Timer1 belongs to the sample player,
; whose ticks do not reach the power-on count in bank 48's rr10, so the count is brought
; back to what it would be had every tick been counted, plus INTRO_E ticks, with the voice's start
; held INTRO_PRE cycles after a tick so that the count's end falls on the same cycle as without
; the intro (the figures measured with `trace`, in docs/provenance.md). The clock's seconds
; that come while the voice plays are held back (its interrupt masked, the requests counted)
; and made up afterwards through the clock handler's own second entry, so the clock and the
; auto-off count are what they would have been.
;
; The animation runs on ticks (TICKS, about 203 a second), counted in I_T, and polls the
; event queue without waiting for a key. The key click setting has no part in it.

INTRO_PER = 66                  ; ticks of the voice that cost one more (a full voice: 7)
INTRO_E = 3                     ; ticks more than every tick counted (measured)
INTRO_TAIL = 20                  ; a blank wait at the end (ticks), so the menu comes up a whole
                                ;   number of its refresh periods (200 ticks) after power-on (measured)
INTRO_PRE = 11330                   ; cycles from a tick to the voice's start (measured)
VOICE_AT = 60                   ; the voice starts after the line has drawn (ticks)
WORD_Y = 68                     ; the wordmark (str_title, "COMplete"): 3 x the 8 x 8 font,
WORD_N = 8                      ;   WORD_N letters of 18 pixels, centred
WORD_X = (200 - 18 * WORD_N) / 2
WORD_PER = 51                   ; ticks from one letter to the next, so the last comes as the
                                ;   voice ends (70 + 7 x 51 = 427)

I = $0360                       ; the intro's RAM (cart RAM; the shell's screens are not running)
I_T = I + 0                     ; word: ticks since the intro began
I_LAST = I + 2                  ; TICKS at the last look
I_CLK = I + 3                   ; clock seconds that came while the voice played
I_STATE = I + 4                 ; 1 while the voice and its books are open
I_TS = I + 5                    ; word: I_T when the voice started
I_R10 = I + 7                   ; word: the power-on count then
I_SKIP = I + 9                  ; 0, or the event that ended it (Power)
I_STEP = I + 10
I_LET = I + 11                  ; letters drawn
I_SEG = I + 12                  ; bar segments drawn
I_UT = I + 13                   ; word: the tick `intro_until` is waiting for
I_NL = I + 15                   ; word: when the next letter is due (ticks from the voice's start)
I_NB = I + 17                   ;   and the next bar segment
I_END = I + 19

        .macro upto n            ; wait until the intro's tick count reaches n
        movw rr2, #\n
        call intro_until
        jmp c, .out
        .endm
        .macro pause n           ; wait n more ticks
        movw rr2, I_T
        addw rr2, #\n
        call intro_until
        jmp c, .out
        .endm

; Out: r0 = 0, or EV_POWER if the Power key ended it.
intro:  call queue_clear
        movw rr0, #I
        clr r2
        mov r3, #I_END - I
.z:     mov (rr0)+, r2
        dbnz r3, .z
        mov r0, TICKS
        mov I_LAST, r0
        bset INPUT_FLAGS, #2    ; the input mode once, bit by bit as 30 does (the tick sets bit 3, a
        bclr INPUT_FLAGS, #0    ;   scan due: a write of the whole byte would lose it): no wait,
        bclr INPUT_FLAGS, #1    ;   touch and buttons, no auto-repeat
        bclr INPUT_FLAGS, #4
        call svc_gfx_init

        ; the line draws across, 20 pixels a step, 6 ticks a step
        mov r0, #1
        mov I_STEP, r0
.line:  clr r2
        mov r3, I_STEP
        mult rr2, #6
        call intro_until
        jmp c, .out
        clr r2
        mov r3, I_STEP
        mult rr2, #20
        mov r10, r3             ; width 20 k, centred
        mov r8, r3
        srl r8
        mov r0, #100
        sub r0, r8
        mov r8, r0
        mov r0, #2
        call band
        mov r0, I_STEP
        inc r0
        mov I_STEP, r0
        cmp r0, #11
        br nz, .line
        upto VOICE_AT

        ; the voice: on a tick's edge, INTRO_PRE cycles later, with interrupts off from the load to
        ; the books (the count in bank 48's rr10 and I_T are taken together)
        di
        mov r0, TICKS
.edge:  cmp r0, TICKS
        br nz, .go
        halt
        ei
        di
        br .edge
.go:    ei
        stall INTRO_PRE
        di
        mov r1, #(VOICE_BANK * $2000) >> 16
        movw rr2, #(VOICE_BANK * $2000) & $FFFF
        call svc_sample_load
        mov r0, #5
        call svc_sound
        bclr IE1, #4            ; the clock's requests are held back (and counted) from here
        call intro_ticks
        push PS0
        mov PS0, #SYSTICK_PS0
        movw I_R10, rr10        ; the power-on count (menu.s, boot_tick)
        pop PS0
        movw rr0, I_T
        movw I_TS, rr0
        mov r0, #1
        mov I_STATE, r0
        ei
        mov r8, #20             ; the bar's track
        mov r9, #116
        mov r10, #160
        mov r11, #6
        mov r12, #1
        call box

        ; the band opens, 4 ticks a step
        mov r0, #1
        mov I_STEP, r0
.band:  clr r2
        mov r3, I_STEP
        mult rr2, #4
        movw rr4, I_TS
        addw rr2, rr4
        call intro_until
        jmp c, .out
        mov r0, I_STEP
        sll r0
        sll r0
        add r0, #2              ; core height 4 k + 2
        clr r8
        mov r10, #200
        call band
        mov r0, I_STEP
        inc r0
        mov I_STEP, r0
        cmp r0, #11
        br nz, .band

        ; the letters (every WORD_PER ticks from 70 on) and the bar's segments (every 21 from 40 on)
        movw rr0, #70
        movw I_NL, rr0
        movw rr0, #40
        movw I_NB, rr0
.main:  call intro_now
        jmp c, .out
        movw rr4, I_T
        movw rr6, I_TS
        subw rr4, rr6           ; rr4 = ticks since the voice began
        mov r0, I_LET
        cmp r0, #WORD_N
        br nc, .noletter
        movw rr6, I_NL
        cmpw rr4, rr6
        br c, .noletter
        call letter
        br .main
.noletter:
        mov r0, I_SEG
        cmp r0, #20
        br nc, .nobar
        movw rr6, I_NB
        cmpw rr4, rr6
        br c, .nobar
        call segment
        br .main
.nobar: bbs SYS_FLAGS, #0, .main
        mov r0, I_LET
        cmp r0, #WORD_N
        br c, .main
        mov r0, I_SEG
        cmp r0, #20
        br c, .main

        ; the voice is done: its books closed, then a short hold
        call intro_voice_end
        pause 170

        ; the band closes from its edges to the middle, 3 rows and 4 ticks a step on each side
        clr r8                  ; the bar goes
        mov r9, #112
        mov r10, #200
        mov r11, #14
        clr r12
        call box
        clr r0
        mov I_STEP, r0
.close: pause 4
        clr r2
        mov r3, I_STEP
        mult rr2, #3
        clr r8
        mov r10, #200
        mov r11, #3
        clr r12
        mov r9, #55
        add r9, r3
        call box
        mov r9, #102
        sub r9, r3
        call box
        mov r0, I_STEP
        inc r0
        mov I_STEP, r0
        cmp r0, #8
        br nz, .close
        clr r8                  ; a plain line of the middle two rows
        mov r9, #79
        mov r10, #200
        mov r11, #2
        mov r12, #3
        call box

        ; and the line shortens to nothing, 20 pixels a step, 3 ticks a step
        mov r0, #9
        mov I_STEP, r0
.short: pause 3
        clr r8
        mov r9, #75
        mov r10, #200
        mov r11, #10
        clr r12
        call box
        mov r0, I_STEP
        cmp r0, #0
        br z, .fin
        clr r2
        mov r3, r0
        mult rr2, #20
        mov r10, r3
        mov r8, r3
        srl r8
        mov r0, #100
        sub r0, r8
        mov r8, r0
        mov r0, #2
        call band
        mov r0, I_STEP
        dec r0
        mov I_STEP, r0
        br .short
.fin:   pause INTRO_TAIL

.out:   call intro_voice_end
        mov r0, I_SKIP
        push r0
        movw rr0, #I            ; nothing of ours left in RAM for a cart to find
        clr r2
        mov r3, #I_END - I
.zero:  mov (rr0)+, r2
        dbnz r3, .zero
        pop r0
        ret

; The core band: height r0 (even, from 2), from column r8, width r10, centred on row 80, with a
; ring of the second shade 2 pixels wide round it and one of the first shade round that.
band:   mov r1, r0
        srl r1
        mov r9, #76
        sub r9, r1
        mov r11, r0
        add r11, #8
        mov r12, #1
        call box
        mov r9, #78
        sub r9, r1
        mov r11, r0
        add r11, #4
        mov r12, #2
        call box
        mov r9, #80
        sub r9, r1
        mov r11, r0
        mov r12, #3
        call box
        ret

; The next letter of the wordmark (str_title) in the first shade, in the band; the space draws
; nothing. Moves the next letter's time on WORD_PER ticks.
letter: mov r0, I_LET
        mov r3, r0
        clr r2
        mult rr2, #18
        mov r4, r3
        add r4, #WORD_X
        movw rr2, #str_title
        clr r6
        mov r7, I_LET
        addw rr2, rr6
        mov r0, @rr2
        cmp r0, #' '
        br z, .space
        mov r5, #WORD_Y
        mov r12, #0
        call big_char
.space: mov r0, I_LET
        inc r0
        mov I_LET, r0
        movw rr0, I_NL
        addw rr0, #WORD_PER
        movw I_NL, rr0
        ret

; The next segment of the bar: 7 wide, every 8 pixels from column 20, the darkest shade. Moves
; the next one's time on 21 ticks.
segment:
        mov r0, I_SEG
        mov r3, r0
        clr r2
        mult rr2, #8
        mov r8, r3
        add r8, #20
        mov r9, #116
        mov r10, #7
        mov r11, #6
        mov r12, #3
        call box
        mov r0, I_SEG
        inc r0
        mov I_SEG, r0
        movw rr0, I_NB
        addw rr0, #21
        movw I_NB, rr0
        ret

; Character r0 at 3 x its size, column r4, row r5, shade r12: each row's runs of pixels as
; boxes 3 high. (The 8 x 8 glyph's six columns, as draw_glyph; font8 is in bank 3.)
big_char:
        sub r0, #$20
        cmp r0, #95
        br c, .in
        clr r0
.in:    clr r2
        mov r3, r0
        mult rr2, #8
        addw rr2, #font8        ; rr2: the glyph's rows
        mov r1, #8
.row:   mov r0, (rr2)+
        clr r6                  ; r6: the column, r7: the run's length
        clr r7
.col:   bbc r0, #7, .gap
        inc r7
        br .next
.gap:   call .flush
.next:  sll r0
        inc r6
        cmp r6, #6
        br nz, .col
        call .flush
        add r5, #3
        dbnz r1, .row
        ret
; The run that ends before column r6, r7 long (nothing if r7 is 0), at row r5.
.flush: cmp r7, #0
        br z, .none
        mov r8, r6
        sub r8, r7
        mov r9, r8
        sll r8
        add r8, r9              ; 3 x its first column
        add r8, r4
        mov r10, r7
        sll r10
        add r10, r7             ; 3 x its length
        mov r9, r5
        mov r11, #3
        call box
        clr r7
.none:  ret

; Update the tick count I_T from TICKS. Uses r0, r1, r4, r5.
intro_ticks:
        mov r0, TICKS
        mov r1, I_LAST
        mov I_LAST, r0
        sub r0, r1
        movw rr4, I_T
        add r5, r0
        adc r4, #0
        movw I_T, rr4
        ret

; One look: the tick count, the event queue (no waiting), and the clock's held-back request.
; Carry set if a key or touch (or Power: I_SKIP) ended the intro. Uses r0-r7.
intro_now:
        call intro_ticks
        call svc_get_event
        cmp r0, #0
        br z, .none
        cmp r0, #EV_POWER
        br z, .power
        cmp r0, #$8F
        br c, .key
.none:  mov r0, I_STATE         ; the clock's request, while the voice plays and its interrupt is
        cmp r0, #1              ;   held back: counted here (only then: it is made up at the end)
        br nz, .noclk
        bbc IR1, #4, .noclk
        bclr IR1, #4
        mov r0, I_CLK
        inc r0
        mov I_CLK, r0
.noclk: clrc
        ret
.power: mov r0, #EV_POWER
        mov I_SKIP, r0
.key:   setc
        ret

; Wait until the tick count reaches rr2. Carry set if skipped.
intro_until:
        movw I_UT, rr2
.l:     call intro_now
        br c, .ret
        movw rr2, I_T
        movw rr4, I_UT
        cmpw rr2, rr4
        br c, .l
        clrc
.ret:   ret

; The voice's books, once: stop it if it still plays (a skip), count a clock request that
; is waiting and let the clock's interrupt through again, take the sample's end event off the
; queue, bring the power-on count to what counting every tick would give (plus INTRO_E), and
; make up the seconds the clock missed.
intro_voice_end:
        mov r0, I_STATE
        cmp r0, #1
        br nz, .ret
        clr r0
        mov I_STATE, r0
        di                      ; the test and the stop together: the voice cannot end between them
        bbc SYS_FLAGS, #0, .ended
        call svc_sound          ; r0 = 0: stop, the DAC ramped down, Timer1 back as it was
.ended: call intro_ticks
        movw rr0, I_R10         ; the count then, less every tick since, less INTRO_E
        movw rr2, I_T
        movw rr4, I_TS
        subw rr2, rr4           ; rr2 = K, the ticks since the voice began
        subw rr0, rr2
        subw rr0, #INTRO_E
.slow:  cmpw rr2, #INTRO_PER    ; and one more for each INTRO_PER of them: the player's ticks
        br c, .slowed           ;   come a little slower than the system tick's
        subw rr2, #INTRO_PER
        subw rr0, #1
        br .slow
.slowed:
        movw I_R10, rr0
        push PS0
        mov PS0, #SYSTICK_PS0
        movw rr10, I_R10
        pop PS0
        call svc_sample_done    ; the A0 the end posted
        ; The seconds the clock missed, through its handler's second entry (it enables interrupts
        ; itself, so the clock's own interrupt stays masked until the last one is made up). A
        ; request that came meanwhile is counted before the interrupt is let through.
.mk:    di
        bbc IR1, #4, .none
        bclr IR1, #4
        mov r0, I_CLK
        inc r0
        mov I_CLK, r0
.none:  mov r0, I_CLK
        cmp r0, #0
        br z, .done
        dec r0
        mov I_CLK, r0
        call clock_irq + 4
        br .mk
.done:  bset IE1, #4
        ei
.ret:   ret
