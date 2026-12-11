; Software timers, the clock and auto power-off: services 31, 32, 35-38, 50-52, 5D, 5E, 7C,
; 7D, 7F (spec 3.2-3.4, section 5).

; rr2 = timer r1's three bytes.
timer_addr:
        clr r2
        mov r3, r1
        mult rr2, #3
        addw rr2, #TIMERS
        ret

; 31: start the first free timer 0-6 (whose last expiry isn't still queued) with count rr0.
; r0 = its number, or FF if none is free.
svc_timer_start:
        push PS1
        di
        pushw rr2
        pushw rr4
        movw rr2, #TIMERS
        clr r4
.find:  mov r5, @rr2
        cmp r5, #0
        br nz, .next
        push r0
        mov r0, #EV_TIMER
        add r0, r4
        call queue_has
        pop r0
        br c, .next
        movw 1(rr2), rr0
        mov r5, #1
        mov @rr2, r5
        mov r0, #EV_TIMER       ; remove any queued event for it (none is: its cost)
        add r0, r4
        call queue_remove
        mov r0, r4
        br .out
.next:  addw rr2, #3
        inc r4
        cmp r4, #7
        br nz, .find
        mov r0, #$FF
.out:   popw rr4
        popw rr2
        pop PS1
        ret

; 32: timer r1, operation r0: 0 read, 1 pause, 2 stop, 3 resume. Carry clear and rr0 = the
; count left on success; carry set if the timer isn't in the state the operation needs, or
; r1 >= 8.
svc_timer_ctl:
        cmp r1, #8
        br uge, .big
        push PS1
        di
        pushw rr2
        pushw rr4
        call timer_addr
        mov r4, @rr2
        cmp r0, #1
        br z, .pause
        cmp r0, #2
        br z, .stop
        cmp r0, #3
        br z, .resume
        br .ok
.pause: cmp r4, #1
        br nz, .fail
        mov r4, #2
        br .set
.resume:
        cmp r4, #2
        br nz, .fail
        mov r4, #1
        br .set
.stop:  cmp r4, #1
        br nz, .fail
        clr r4
        mov @rr2, r4
        mov r0, #EV_TIMER
        add r0, r1
        call queue_remove
        br .ok
.set:   mov @rr2, r4
.ok:    movw rr0, 1(rr2)
        popw rr4
        popw rr2
        pop PS1
        clrc
        ret
.fail:  popw rr4
        popw rr2
        pop PS1
        clr r0
.bad:   setc
        ret
.big:   pad 6                   ; timing parity
        br .bad

; 50: has timer r1 expired? Carry clear while it isn't free; when free, its queued expiry event
; is removed and carry set.
svc_timer_done:
        pad 1                   ; timing parity
        push r0
        pushw rr2
        call timer_addr
        mov r0, @rr2
        cmp r0, #0
        br nz, .running
        mov r0, #EV_TIMER
        add r0, r1
        call queue_remove
        popw rr2
        pop r0
        setc
        ret
.running:
        popw rr2
        pop r0
        clrc
        ret

; 51: wait rr0 timer counts (10 ticks each). Keeps r0-r3.
svc_delay:
        pushw rr0
        pushw rr2
        call svc_timer_start
        cmp r0, #$FF
        br z, .out
        mov r1, r0
.wait:  call svc_timer_done
        br nc, .wait
.out:   popw rr2
        popw rr0
        ret

; 52: restart system timer 7 at 10 counts and end a 5E wait. 5D: the restart only.
svc_systimer_restart:
        clr r2                  ; r2 comes back 0
        mov DELAY_WAIT, r2
        pad 2                   ; timing parity
svc_systimer_restart2:
        pushw rr0
        movw rr0, #10
        call systimer_set
        popw rr0
        ret

; Timer 7 running with count rr0.
systimer_set:
        push PS1
        di
        movw TIMERS + 22, rr0
        push r0
        mov r0, #1
        mov TIMERS + 21, r0
        pop r0
        pop PS1
        ret

; 5E: run timer 7 for r1:r0 counts and wait until it expires.
svc_system_delay:
        pushw rr0
        push r2
        mov r2, r0              ; rr0 = r1:r0
        mov r0, r1
        mov r1, r2
        pop r2
        push PS1                ; count, state and 0201 together, so no tick falls between
        di
        call systimer_set
        push r0
        mov r0, #1
        mov DELAY_WAIT, r0
        pop r0
        pop PS1
.wait:  mov r0, DELAY_WAIT
        cmp r0, #0
        br nz, .wait
        popw rr0
        ret

; 35: r0 hours, r1 minutes, r2 seconds. 36: r0 year, r1 month, r2 day.
svc_get_time:
        mov r0, CLOCK + 3
        mov r1, CLOCK + 4
        mov r2, CLOCK + 5
        ret
svc_get_date:
        mov r0, CLOCK
        mov r1, CLOCK + 1
        mov r2, CLOCK + 2
        ret

; 37: set the time from r0 hours, r1 minutes, r2 seconds; carry set and nothing stored if one
; is out of range. A value fails when value - limit is not negative as a signed byte, so
; hours 98-FF and minutes or seconds BC-FF pass (spec 6, 37).
svc_set_time:
        cmp r0, #24
        br pl, clock_bad
        cmp r1, #60
        br pl, clock_bad
        cmp r2, #60
        br pl, clock_bad
        push PS1
        di
        movw CLOCK + 3, rr0
        mov CLOCK + 5, r2
        pop PS1
        clrc
        ret
clock_bad:
        setc
        ret

; 38: the same test on r1 month (limit 13) and r2 day (limit 32), 0 failing too; a date that
; passes is stored as r0 year, r1 month, r2 day. Never returns, as the spec gives it: the
; console's leftovers (stack and carry) are kept so a probe sees the same.
svc_set_date:
        cmp r1, #0
        br z, .bad
        cmp r1, #13
        br pl, .bad
        cmp r2, #0
        br z, .bad
        cmp r2, #32
        br pl, .bad
        mov CLOCK, r0
        mov CLOCK + 1, r1
        mov CLOCK + 2, r2
        popw rr0
        setc
        br .hang
.bad:   clrc
.hang:  br .hang

; 7C: auto-off back on (if it was off), with a fresh countdown. 7D: off. 7F: fresh countdown.
svc_auto_off_on:
        bbc SYS_FLAGS, #5, .ret
        bclr SYS_FLAGS, #5
        pad 1                   ; timing parity
        call auto_off_reload
.ret:   ret
svc_auto_off_off:
        bset SYS_FLAGS, #5
        ret
svc_auto_off_reset:
        pad 2                  ; timing parity (conformance/7f)
        jmp auto_off_reload
