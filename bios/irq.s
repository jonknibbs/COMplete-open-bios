; The default interrupt handlers: the system tick (spec 3.1), the software timers (3.2), the
; clock (3.3) and auto power-off (3.4).

; ---------------------------------------------------------------- system tick (Timer1)
; Entered by the Timer1 stub on register bank 38; runs on bank 48 and ends at 2142.
TICK_POST_PAD = 112             ; the console's post tick is 12 longer (2f-pass2, 2f-race-nowait2)
systick:
        mov PS0, #SYSTICK_PS0
        dec SCAN_DIV            ; every 4th tick: a key scan is due, and the hold timers run
        br nz, .noscan
        bset INPUT_FLAGS, #3
        bbc INPUT_FLAGS, #5, .lock      ; the repeat hold-off (00BD bit 5) and the touch lock-out
        mov r1, HOLD_COUNT              ;   (bit 6) count 017F down, each on its own, in that
        dec r1                          ;   order (spec 3.1): with both set it drops by 2
        mov HOLD_COUNT, r1
        br nz, .lock
        bclr INPUT_FLAGS, #5
.lock:  bbc INPUT_FLAGS, #6, .held
        mov r1, HOLD_COUNT
        dec r1
        mov HOLD_COUNT, r1
        br nz, .held
        bclr INPUT_FLAGS, #6
        bset INPUT_FLAGS, #5
        mov r1, #40
        mov HOLD_COUNT, r1
.held:  mov SCAN_DIV, #4        ; (inline: the 4th tick's cost is the console's, spec 6)
.noscan:
        mov r0, SYS_FLAGS       ; bits 4 and 7 stop the tick count and the timers
        and r0, #$90
        br nz, .stopped
        mov r0, TICKS
        inc r0
        mov TICKS, r0
        mov r0, TIMER_DIV       ; every 10th tick: the software timers count
        dec r0
        br nz, .notimers
        movw rr2, #TIMERS       ; count every running timer down (inline: its cost is the
        mov r4, #8              ;   console's, spec 6, the sample player's timing per interrupt)
.timer: mov r0, @rr2
        dec r0
        br nz, .next
        movw rr0, 1(rr2)
        decw rr0
        bbc r4, #7, .run        ; timing parity: a running timer (r4 is 1-8: always taken,
.run:   br nz, .store           ;   10 cycles, flags kept)
        cmp r4, #1
        br z, .system
        mov r0, #EV_TIMER + 8   ; timers 0-6 post 90+n at zero and stop (or stay at 1 if the
        sub r0, r4              ;   queue is full); timer 7 restarts at 10 and ends a 5E wait
        clr r1
        call event_post
        cyc TICK_POST_PAD       ; timing parity: a post costs more than a running count (spec 6,
        movw rr0, #1            ;   about +288); fitted to 2F's zones (see TICK_POST_PAD)
        br c, .store
        clr r0
        mov @rr2, r0
        clr r1
        br .store
.store: movw 1(rr2), rr0
.next:  add r3, #3               ; (the block is in one page: no carry)
        .if ((TIMERS + 23) >> 8) != (TIMERS >> 8)
        .error "the timer block crosses a page: systick's add r3 needs a carry"
        .endif
        dbnz r4, .timer
        mov r0, #10
.notimers:
        mov TIMER_DIV, r0
.hook:  mov r0, SEQ_FLAGS       ; the tick hook (the tone sequencer by default)
        and r0, #$11
        br z, .done
        movw rr0, TICK_HOOK
        call rr0
.done:  mov PS0, #TICK_PS0
        jmp irq_tail
.stopped:
        bbs SYS_FLAGS2, #4, .hook
        br .done
.system:                        ; (out of line: keeps .stopped in reach) timer 7 expired
        push MMU2               ; its expiry (far2.s): ends a 5E wait, or else blinks the cursor
        mov MMU2, #bank(far2_start)     ;   (spec 3.2). Not through a far2s stub, whose
        call tick_expiry        ;   GATE_SCRATCH word an interrupted far2s call may be using
        pop MMU2
        movw rr0, #10
        br .store               ; (timing parity: tick_expiry's pads, far2.s)

; ---------------------------------------------------------------- the clock (once a second)
; Called on the interrupted code's registers. While a sample plays it does nothing; the entry
; at clock_irq + 4 skips that check (carts chain to it there, spec 1.4).
clock_irq:
        bbs SYS_FLAGS, #0, .skip
        nop
.clock4:
        push PS0
        mov PS0, #CLOCK_PS0
        ei
        call auto_off_second
        movw rr2, #CLOCK + 5
        mov r1, #60             ; seconds
        clr r4
        call .roll
        br nc, .done
        mov r1, #60             ; minutes
        call .roll
        br nc, .done
        mov r1, #24             ; hours
        call .roll
        br nc, .done
        clr r8                  ; days: 1 again once the day reaches the month's length, so
        mov r5, CLOCK + 1       ; the last day is never shown; February is always 28 (3.3)
        mov r9, r5
        movw rr0, #month_days - 1
        addw rr0, rr8
        mov r1, @rr0
        mov r0, @rr2
        inc r0
        cmp r0, r1
        br nc, .newmonth
        mov @rr2, r0
        br .done
.newmonth:
        mov r0, #1
        mov @rr2, r0
        decw rr2
        mov r1, #13             ; months
        mov r4, #1
        call .roll
        br nc, .done
        mov r0, CLOCK           ; years
        inc r0
        mov CLOCK, r0
.done:  pop PS0
.skip:  ret
; Count up the byte at rr2; at r1 it goes back to r4, with carry set. Then on to the one before.
; A field already past its limit keeps counting and carries every second until it wraps past
; 255 (3.3).
.roll:  mov r0, @rr2
        inc r0
        br z, .keep             ; from 255 to 0: no carry
        cmp r0, r1
        br c, .keep
        br nz, .over
        mov r0, r4
.over:  mov @rr2, r0
        decw rr2
        setc
        ret
.keep:  mov @rr2, r0
        clrc
        ret

        .if .clock4 - clock_irq != 4
        .error "the clock handler's second entry must be 4 bytes in"
        .endif

month_days:
        .db 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31

; Auto power-off, once a second unless 00A8 bit 5: every other second count 012F down; at 0
; post 88 and reload; below 15 and odd, post the warning A8.
auto_off_second:
        bbs SYS_FLAGS, #5, .ret
        mov r0, SYS_FLAGS2
        xor r0, #$08
        mov SYS_FLAGS2, r0
        bbc SYS_FLAGS2, #3, .ret        ; counts on the second that sets bit 3 (probe auto-off-parity)
        mov r0, AUTO_OFF
        dec r0
        br nz, .warn
        mov r0, #EV_POWER
        clr r1
        call event_post
        call auto_off_reload
        ret
.warn:  mov AUTO_OFF, r0
        cmp r0, #15
        br uge, .ret
        bbc r0, #0, .ret
        mov r0, #EV_OFF_WARN
        clr r1
        call event_post
.ret:   ret

; Reload the auto-off countdown: 90, or 150 with 00BC bit 2. Keeps every register.
auto_off_reload:
        push r0
        mov r0, #AUTO_OFF_SHORT
        bbc SYS_FLAGS2, #2, .set
        mov r0, #AUTO_OFF_LONG
.set:   mov AUTO_OFF, r0
        pop r0
        ret

; Handlers for sources the BIOS doesn't use.
irq_ignore:
        ret
