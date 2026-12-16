; The event queue (spec 4) and the services that read input.

; ---------------------------------------------------------------- the queue
; Post event r0 with parameter r1. Carry clear: posted; set: the queue was full. Keeps every
; register; safe from handlers (interrupts off while the queue changes). The entry at the
; write pointer is written either way: a post into a full queue writes code and parameter
; into the unused entry and moves neither pointer (spec 4.1; conformance/2f-wrap, 32-fullq).
; The key scan, timers, A0, A5 and 22FA all post through here.
event_post:
        push PS1
        di
        pushw rr2
        movw rr2, QUEUE_WRITE
        movw @rr2, rr0          ; the event at the write pointer
        cmpw rr2, #QUEUE_END - 2
        br z, .wrap
        addw rr2, #2            ; rr2 = the write pointer after this event
        cmpw rr2, QUEUE_READ
        br z, .full
.done:  movw QUEUE_WRITE, rr2
        popw rr2
        pop PS1
        clrc
        ret
.wrap:  movw rr2, #QUEUE
        cmpw rr2, QUEUE_READ
        br nz, .done
.full:  popw rr2
        pop PS1
        setc
        ret

; Empty the queue.
queue_clear:
        movw rr0, #QUEUE
        movw QUEUE_READ, rr0
        movw QUEUE_WRITE, rr0
        ret

; Remove queued events with code r0, keeping the others in order: every one (queue_remove) or
; only the oldest (queue_remove_one). Carry set if one was removed. Keeps every register.
; Interrupts off while it runs. A queue without one is only read.
queue_remove_one:
        push PS1
        di
        pushw rr2
        pushw rr4
        mov r5, #1              ; r5: 1 only the oldest, 0 every one
        br queue_rm
queue_remove:
        push PS1
        di
        pushw rr2
        pushw rr4
        clr r5
queue_rm:
        movw rr2, QUEUE_READ
.find:  cmpw rr2, QUEUE_WRITE
        br z, .none
        cmp r0, @rr2
        br z, .found
        addw rr2, #2
        cmpw rr2, #QUEUE_END
        br nz, .find
        movw rr2, #QUEUE
        br .find
.none:  popw rr4
        popw rr2
        pop PS1
        clrc
        ret
.found: pad 3                   ; timing parity
        pushw rr6
        push r8
        mov r8, r5
        movw rr4, rr2           ; write back from the removed one's slot
.skip:  addw rr2, #2            ; read on from the next
        cmpw rr2, #QUEUE_END
        br nz, .next
        movw rr2, #QUEUE
.next:  cmpw rr2, QUEUE_WRITE
        br z, .end
        movw rr6, @rr2
        cmp r8, #0
        br nz, .keep
        cmp r6, r0
        br z, .skip
.keep:  movw @rr4, rr6
        addw rr4, #2
        cmpw rr4, #QUEUE_END
        br nz, .skip
        movw rr4, #QUEUE
        br .skip
.end:   movw QUEUE_WRITE, rr4
        pop r8
        popw rr6
        popw rr4
        popw rr2
        pop PS1
        setc
        ret

; Is an event with code r0 queued? Carry set if so. Keeps every register.
queue_has:
        push PS1
        di
        pushw rr2
        pushw rr4
        movw rr2, QUEUE_READ
.next:  movw rr4, QUEUE_WRITE
        cmpw rr2, rr4
        br z, .no
        mov r4, (rr2)+
        incw rr2
        cmpw rr2, #QUEUE_END
        br nz, .chk
        movw rr2, #QUEUE
.chk:   cmp r4, r0
        br nz, .next
        popw rr4
        popw rr2
        pop PS1
        setc
        ret
.no:    popw rr4
        popw rr2
        pop PS1
        clrc
        ret

; ---------------------------------------------------------------- 2F get event
; r0 = event, r1 = parameter, or 0 0 in no-wait mode with nothing queued. r8-r15 kept; r2-r7
; as the spec's 2F table gives them (kept if no scan ran; r2, r3 kept when an event returns).
GET_PRE = 4
GET_PRE_NOPS = 2
GET_WNOPS = 2                   ; the pass after a halt: nearly no pad (below)
svc_get_event:
        pushw rr2               ; the caller's r2, r3: back when an event is returned
        pushw rr8
        mov r0, #GET_PRE        ; (r0 is free until the return) timing parity: the "scan due"
.pre:   dbnz r0, .pre           ;   test starts 143 cycles after the gate's entry (spec 2F,
        nops GET_PRE_NOPS       ;   "a tick between the test and the read")
.again: bbs INPUT_FLAGS, #3, .due       ; interrupts stay as the caller had them from here to the
        movw rr8, QUEUE_READ            ;   halt (spec 2F): a tick between this test and the
        nop                             ;   queue read below posts its event without the scan.
.cmp:   cmpw rr8, QUEUE_WRITE           ;   The test, the read and a nop are 16 cycles: the
        br nz, .got                     ;   console's window (149 and 159, spec 2F)
        bbs INPUT_FLAGS, #2, .nonez
        bbc SYS_FLAGS, #0, .halt        ; no sample: wait for Timer1 or the clock
        cmp r0, r0              ; a wait pass, with a sample playing, is 61 cycles from one test
        cmp r0, r0              ;   to the next, as the console's (spec 2F, wait mode): test 6,
        nop                     ;   read 8, nop 2, compare 9, branch 4, two flag tests 12,
        nop                     ;   jump 6, and these two compares (5 each) and two nops
        jmp .again              ;   (2 each) are the other 24
.lock:  movw rr8, QUEUE_READ    ; the touch lock-out is running: no scan
        br .cmp
.due:   bbs INPUT_FLAGS, #6, .lock
        bclr INPUT_FLAGS, #3
        call key_scan_rr0
        movw rr8, QUEUE_READ
        cmpw rr8, QUEUE_WRITE
        br z, .empty
.got:   mov r0, (rr8)+
        mov r1, (rr8)+
        cmpw rr8, #QUEUE_END    ; carry comes back set, unless the read pointer wrapped
        br nz, .s
        cyc 17
        movw rr8, #QUEUE
        movw QUEUE_READ, rr8
        popw rr8
        popw rr2
        cmp r0, r0              ; zero set, carry clear, as the console leaves them on a wrap
        ret
.s:     movw QUEUE_READ, rr8
        popw rr8
        popw rr2
        setc
        ret
.empty: bbs INPUT_FLAGS, #2, .none
        bbs SYS_FLAGS, #0, .again
.halt:
        push PS1                ; wait for Timer1 or the clock
        push IE0
        push IE1
        push IR0
        push IR1
        mov IE0, #0
        mov IE1, #$50
        ei
        halt
        di
        pop IR1
        pop IR0
        pop IE1
        pop IE0
        pop PS1
        nops GET_WNOPS          ; timing parity: a wake returns an event as the console's does, 4 cycles
                                ;   after the plain path. (Fitted through probes with a count-2 sync:
                                ;   2f-race-wait2, 2f-race-nowait2, 2f-pass2. The 400 this was before came
                                ;   from probes that synced on the console's first tick, which runs
                                ;   about 384 cycles long: docs/plan.md phase 5, probe 2f-wake.)
        jmp .again
.nonez: nop                     ; timing parity (the no-wait return with nothing queued)
        nop
.none:  popw rr8
        popw rr0                ; drop the saved r2, r3: they stay as the scan left them
        clr r0
        clr r1
        cmp r0, #0              ; no event: zero set, carry clear (spec 6, 2F)
        ret

; ---------------------------------------------------------------- the key scan (spec 4.3)
; Find the first pressed position, then post it if it is new (or repeats). r2-r7 as
; scan_matrix leaves them; r0, r1 kept (key_scan) or changed (key_scan_rr0, for 2F).
SCAN_NONE = 6                   ; key scan timing (conformance/2f): both off. Fitted to 2F; it is
                                ;   also the cost of popup_pass's key_scan (sysfar.s) with both off
SCAN_TOUCH_COL = 88             ;   each touch column
SCAN_TOUCH_END = 10             ;   all 13 touch columns read, none pressed
SCAN_BOTH = 8                   ;   both read, nothing pressed: more
SCAN_NOTHING = 27               ;   anything read, nothing pressed
SCAN_COL13 = 89                 ;   column 13 read, nothing pressed in it
SCAN_D = 112                    ;   found in column 14 (Power more)
SCAN_POWER = 0
SCAN_HIGH = 16                  ;   found in lines 8-9
SCAN_COL14 = 151                ;   column 14 read, nothing pressed in it
SCAN_TOUCH_BTN = 161            ;   touch read, then the buttons
SCAN_HELD = 0                    ;   the same position as the last scan
SCAN_NEW = 30                   ;   a new position
key_scan:
        pushw rr0
        call key_scan_rr0
        popw rr0
        ret
key_scan_rr0:
        bbc INPUT_FLAGS, #0, .scan
        bbc INPUT_FLAGS, #1, .scan
        mov r3, #13             ; touch and buttons both off: nothing to read (scan_matrix's
        mov LAST_KEY, #0        ;   results for that, without the calls)
        cyc SCAN_NONE
        mov P1, #$FF
        mov P2, #$FF
        bset P3, #4
        ret
.scan:  call scan_matrix        ; r0 = code, 0 for none
        cmp r0, #0
        br z, .none
        mov r1, LAST_KEY
        cmp r0, r1
        br z, .held
        mov LAST_KEY, r0        ; a new position
        cyc SCAN_NEW
        clr r1
        mov REPEAT_COUNT, r1
        bclr INPUT_FLAGS, #7
        call .post
        cmp r0, #EV_UP - 1      ; a button: zero comes back clear, as on the console (2F
        br ugt, .done           ;   returns the flags the scan left; conformance/2f, Up new)
        mov r1, #16             ; a touch: lock out scans for 16 periods
        mov HOLD_COUNT, r1      ; (the count first: the tick ends the lock-out at 0)
        bset INPUT_FLAGS, #6
        cmp r0, #0              ; zero clear for every touch code (82 left it set above)
        br .done
.held:  cyc SCAN_HELD
        bbc INPUT_FLAGS, #4, .done
        bbs INPUT_FLAGS, #5, .done
        mov r1, REPEAT_COUNT
        inc r1
        cmp r1, #10
        br nz, .count
        bset INPUT_FLAGS, #7
        call .post
        clr r1
.count: mov REPEAT_COUNT, r1
        br .done
.none:  clr r1
        mov LAST_KEY, r1
.done:  ret
.post:  clr r1
        call event_post
        jmp auto_off_reload

; Read the matrix, 15 columns of up to 10 lines in the order of spec 4.3: touch columns 0-12,
; then column 13 (Up Down Left Right Menu Pause Sound A B C), then column 14 (Power, D); stop
; at the first pressed line. r0 = its event code, or 0. Found: r2 = 0, r3 = 10 x column +
; line, r4/r5 = the column's lines as read (pressed = 0), rotated (spec 2F), r6 = 0, r7 =
; line. Nothing: r3 = 0D or 0F (buttons scanned), r4 = r5 = FF if anything was scanned, r2,
; r6, r7 kept. r1 changes.
scan_matrix:
        push r2
        pushw rr4
        pushw rr6
        mov r4, #13             ; r4 = column
        bbs INPUT_FLAGS, #0, .buttons
        clr r4
        movw rr0, #$FFFB        ; P2:P1 with the column's bit clear
.col:   call read3              ; r2 = lines 0-7, r3 = lines 8-9 (pressed = 1)
        call .look
        br c, .found
        rlc r1                  ; the next column: shift the clear bit left
        rlc r0
        bset r1, #0
        inc r4
        cmp r4, #13
        br nz, .col
        cyc SCAN_TOUCH_END      ; timing parity (conformance/2f): the touch columns read
        bbs INPUT_FLAGS, #1, .nothing
        call scan_touch_btn     ; timing parity: touch read, the buttons next
.buttons:
        bbs INPUT_FLAGS, #1, .nothing
        movw rr0, #$7FFF        ; column 13
        call read3_buttons
        call .look
        br c, .found
        cyc SCAN_COL13          ; timing parity: column 13 read, nothing pressed
        inc r4                  ; column 14: Power, D
        movw rr0, #$FFFF
        call read3_buttons
        and r2, #3
        clr r3
        call .look
        br c, .found
        cyc SCAN_COL14          ; timing parity: column 14 read, nothing pressed
        inc r4
.nothing:
        mov r3, r4
        popw rr6
        popw rr4
        mov r0, INPUT_FLAGS     ; anything scanned: r4 = r5 = FF
        and r0, #3
        br nz, .one
        cyc SCAN_BOTH - 4       ; timing parity: both read, nothing pressed
.one:   cmp r0, #3
        br z, .kept
        cyc SCAN_NOTHING
        mov r4, #$FF
        mov r5, #$FF
.kept:  pop r2
        clr r0
        br .idle
.found: com r2                  ; the lines as read
        com r3
        addw SP, #5             ; drop the saved r2, rr4, rr6
        mov r0, r4              ; r0 = column, r1 = line
        mov r1, r5
        cmp r1, #8              ; r4, r5: the lines as read, rotated (.look rotated r7)
        br nc, .high
        mov r4, r7
        mov r5, r3
        br .index
.high:  mov r4, #$FF
        mov r5, r7
        cyc SCAN_HIGH           ; lines 8-9 cost the console as much as their line - 7 in 0-7
.index: clr r2                  ; r2:r3 = 10 x column + line
        clr r6
        mov r7, r1
        cmp r0, #13             ; r0 = the event code
        br c, .touch
        br nz, .col14
        mov r3, #130
        add r3, r1
        mov r0, button_codes(rr6)   ; rr6 = the line
        br .idle
.touch: mov r3, r0
        sll r3
        sll r3
        add r3, r0              ; 5 x column ...
        sll r3                  ; ... x 2
        add r3, r1
        inc r0                  ; 1 + column + 13 x line
        mov r2, r1
        sll r2
        sll r2
        add r0, r2
        sll r2
        add r0, r2
        add r0, r1
        clr r2
.idle:  mov P1, #$FF            ; the mux left at FFFF
        mov P2, #$FF
        bset P3, #4
        ret
.col14: mov r3, #140
        add r3, r1
        mov r0, #EV_POWER       ; column 14
        cyc SCAN_D - 8
        cmp r1, #0
        br z, .pwr
        mov r0, #$8E
        br .idle
.pwr:   cyc SCAN_POWER
        br .idle
; Carry set if column r4 has a pressed line (r2 lines 0-7, r3 lines 8-9): r5 = the line, and
.look:  mov r6, r2
        or r6, r3
        br nz, .some
        clrc                    ; nothing pressed in the column
        ret
; r7 = the byte holding that line, as read (pressed = 0), rotated right line + 1 times (lines
; 8-9: line - 7 times), as 2F returns it: one pass a line, 20 cycles, as the console's scan.
.some:  clr r5
        mov r7, r2
        com r7
        cmp r2, #0
        br nz, .l
        mov r5, #8              ; none of lines 0-7: lines 8-9
        mov r7, r3
        com r7
.l:     rr r7
        br nc, .hit
        inc r5
        br .l
.hit:   setc
        ret

; scan_matrix's event codes for column 13's lines: Up Down Left Right Menu Pause Sound A B C.
button_codes:
        .db $83, $84, $85, $86, $87, $8A, $89, $8B, $8C, $8D

; Timing parity (conformance/2f): with touch on, finding a button costs the console this much
; more than with touch off; out of line, so scan_matrix's branches stay short.
scan_touch_btn:
        cyc SCAN_TOUCH_BTN
        ret

; Select mux rr0 (P2 = r0, P1 = r1) and read P0 and P1 three times: r2 = P0, r3 = P1 bits
; 0-1, inverted (1 = pressed), each bit by majority of the three reads. Keeps the rest.
read3:  pushw rr0
        pushw rr4
        pushw rr6
        mov r4, #12             ; let the lines settle (and match the console's scan time)
        cyc SCAN_TOUCH_COL
        br read3_buttons.settle
read3_buttons:                  ; the button columns: shorter, as the console's are
        pushw rr0
        pushw rr4
        pushw rr6
        mov r4, #4
.settle:
        dbnz r4, .settle
        call mux
        mov r4, P0              ; three reads, inline
        com r4
        mov r5, P1
        com r5
        mov r6, P0
        com r6
        mov r7, P1
        com r7
        mov r2, P0
        com r2
        mov r3, P1
        com r3
        mov r0, r4              ; (a & b) | ((a | b) & c)
        and r0, r6
        mov r1, r4
        or r1, r6
        and r1, r2
        or r0, r1
        mov r2, r0
        mov r0, r5
        and r0, r7
        mov r1, r5
        or r1, r7
        and r1, r3
        or r0, r1
        mov r3, r0
        and r3, #3
        popw rr6
        popw rr4
        popw rr0
        ret

; Drive the input mux: P1 = r1, P2 = r0.
mux:    mov P1, r1
        mov P2, r0
        ret


; ---------------------------------------------------------------- 30 input mode
; r0 bit 0 -> 00BD bit 2 (no wait), bit 1 -> bit 0 (no touch), bit 2 -> bit 1 (no buttons),
; bit 3 -> bit 4 (auto-repeat). Other bits unchanged.
svc_input_mode:                 ; bit by bit: each 00BD write is one instruction, so the
        bmov BF, r0, #0         ; tick's writes to 00BD are never lost (carry kept)
        bmov INPUT_FLAGS, #2, BF
        bmov BF, r0, #1
        bmov INPUT_FLAGS, #0, BF
        bmov BF, r0, #2
        bmov INPUT_FLAGS, #1, BF
        bmov BF, r0, #3
        bmov INPUT_FLAGS, #4, BF
        ret

; ---------------------------------------------------------------- 7B raw port read
svc_raw_ports:
        mov r0, P0
        com r0
        mov r1, P1
        com r1
        ret
