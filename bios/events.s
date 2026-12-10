; The event queue (spec 4) and the services that read input.

; ---------------------------------------------------------------- the queue
; Post event r0 with parameter r1. Carry clear: posted; set: the queue was full. Keeps every
; register; safe from handlers (interrupts off while the queue changes).
event_post:
        push PS1
        di
        pushw rr2
        pushw rr4
        pushw rr6
        movw rr2, QUEUE_WRITE
        movw rr4, rr2
        addw rr4, #2
        cmpw rr4, #QUEUE_END
        br nz, .room
        movw rr4, #QUEUE
.room:  movw rr6, QUEUE_READ
        cmpw rr4, rr6
        br z, .full
        mov (rr2)+, r0
        mov (rr2)+, r1
        movw QUEUE_WRITE, rr4
        popw rr6
        popw rr4
        popw rr2
        pop PS1
        clrc
        ret
.full:  popw rr6
        popw rr4
        popw rr2
        pop PS1
        setc
        ret

; Empty the queue.
queue_clear:
        movw rr0, #QUEUE
        movw QUEUE_READ, rr0
        movw QUEUE_WRITE, rr0
        ret

; Remove every queued event with code r0, keeping the others in order. Carry set if one was
; removed. Keeps every register. Interrupts off while it runs.
queue_remove:
        push PS1
        di
        pushw rr2
        pushw rr4
        pushw rr6
        pushw rr8
        clr r9                  ; removed any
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
.chk:   cmp r6, r0
        br nz, .keep
        mov r9, #1
        br .next
.keep:  mov (rr4)+, r6
        mov (rr4)+, r7
        cmpw rr4, #QUEUE_END
        br nz, .next
        movw rr4, #QUEUE
        br .next
.end:   movw QUEUE_WRITE, rr4
        cmp r9, #0
        popw rr8
        popw rr6
        popw rr4
        popw rr2
        br z, .kept
        pop PS1
        setc
        ret
.kept:  pop PS1
        clrc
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
svc_get_event:
        pushw rr2               ; the caller's r2, r3: back when an event is returned
.again: bbc INPUT_FLAGS, #3, .take
        bbs INPUT_FLAGS, #6, .take
        bclr INPUT_FLAGS, #3
        call key_scan
.take:  pushw rr8
        pushw rr10
        push PS1
        di
        movw rr8, QUEUE_READ
        movw rr10, QUEUE_WRITE
        cmpw rr8, rr10
        br z, .empty
        mov r0, (rr8)+
        mov r1, (rr8)+
        cmpw rr8, #QUEUE_END    ; carry comes back set, unless the read pointer wrapped
        br nz, .s
        movw rr8, #QUEUE
        movw QUEUE_READ, rr8
        pop PS1
        popw rr10
        popw rr8
        popw rr2
        cmp r0, r0              ; zero set, carry clear, as the console leaves them on a wrap
        ret
.s:     movw QUEUE_READ, rr8
        pop PS1
        popw rr10
        popw rr8
        popw rr2
        setc
        ret
.empty: pop PS1
        popw rr10
        popw rr8
        bbs INPUT_FLAGS, #2, .none
        bbs SYS_FLAGS, #0, .again       ; a sample plays: no halt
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
        br .again
.none:  popw rr0                ; drop the saved r2, r3: they stay as the scan left them
        clr r0
        clr r1
        cmp r0, #0              ; no event: zero set, carry clear (spec 6, 2F)
        ret

; ---------------------------------------------------------------- the key scan (spec 4.3)
; Find the first pressed position, then post it if it is new (or repeats). r2-r7 as
; scan_matrix leaves them; r0, r1 kept.
key_scan:
        pushw rr0
        call scan_matrix        ; r0 = code, 0 for none
        cmp r0, #0
        br z, .none
        mov r1, LAST_KEY
        cmp r0, r1
        br z, .held
        mov LAST_KEY, r0        ; a new position
        clr r1
        mov REPEAT_COUNT, r1
        bclr INPUT_FLAGS, #7
        call .post
        cmp r0, #EV_UP
        br uge, .done
        mov r1, #16             ; a touch: lock out scans for 16 periods
        mov HOLD_COUNT, r1      ; (the count first: the tick ends the lock-out at 0)
        bset INPUT_FLAGS, #6
        br .done
.held:  bbc INPUT_FLAGS, #4, .done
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
.done:  popw rr0
        ret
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
.buttons:
        bbs INPUT_FLAGS, #1, .nothing
        movw rr0, #$7FFF        ; column 13
        call read3
        call .look
        br c, .found
        inc r4                  ; column 14: Power, D
        movw rr0, #$FFFF
        call read3
        and r2, #3
        clr r3
        call .look
        br c, .found
        inc r4
.nothing:
        mov r3, r4
        popw rr6
        popw rr4
        mov r0, INPUT_FLAGS     ; anything scanned: r4 = r5 = FF
        and r0, #3
        cmp r0, #3
        br z, .kept
        mov r4, #$FF
        mov r5, #$FF
.kept:  pop r2
        clr r0
        br .idle
.found: com r2                  ; the lines as read
        com r3
        mov r6, r2
        mov r7, r3
        popw rr0                ; drop the saved registers
        popw rr0
        pop r0
        mov r0, r4              ; r0 = column, r1 = line
        mov r1, r5
        cmp r1, #8              ; r4, r5: the lines as read, rotated
        br nc, .high
        mov r4, r6
        mov r2, r1
        inc r2
.rot1:  rr r4
        dbnz r2, .rot1
        mov r5, r7
        br .index
.high:  mov r4, #$FF
        mov r5, r7
        mov r2, r1
        sub r2, #7
.rot2:  rr r5
        dbnz r2, .rot2
.index: clr r2                  ; r2:r3 = 10 x column + line
        mov r3, r0
        mult rr2, #10
        add r3, r1
        clr r6
        mov r7, r1
        cmp r0, #13             ; r0 = the event code
        br c, .touch
        br z, .button
        mov r0, #EV_POWER       ; column 14
        cmp r1, #0
        br z, .idle
        mov r0, #$8E
        br .idle
.button:
        mov r0, r1              ; lines 0-4: 83-87
        add r0, #$83
        cmp r1, #5
        br c, .idle
        mov r0, #$8A            ; 5: Pause
        br z, .idle
        mov r0, #$89            ; 6: Sound
        cmp r1, #6
        br z, .idle
        mov r0, r1              ; 7-9: A B C
        add r0, #$84
        br .idle
.touch: inc r0                  ; 1 + column + 13 x line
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
; Carry set if column r4 has a pressed line (r2 lines 0-7, r3 lines 8-9): r5 = the line.
.look:  mov r6, r2
        or r6, r3
        br nz, .some
        clrc                    ; nothing pressed in the column
        ret
.some:  mov r6, r2
        mov r7, r3
        clr r5
.l:     srl r7
        rrc r6
        br c, .hit
        inc r5
        cmp r5, #10
        br nz, .l
.hit:   ret

; Select mux rr0 (P2 = r0, P1 = r1) and read P0 and P1 three times: r2 = P0, r3 = P1 bits
; 0-1, inverted (1 = pressed), each bit by majority of the three reads. Keeps the rest.
read3:  pushw rr0
        pushw rr4
        pushw rr6
        mov r4, #12             ; let the lines settle (and match the console's scan time)
.settle:
        dbnz r4, .settle
        call mux
        call .read
        mov r4, r2
        mov r5, r3
        call .read
        mov r6, r2
        mov r7, r3
        call .read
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
.read:  mov r2, P0
        com r2
        mov r3, P1
        com r3
        ret

; Drive the input mux: P1 = r1, P2 = r0.
mux:    mov P1, r1
        mov P2, r0
        ret


; ---------------------------------------------------------------- 30 input mode
; r0 bit 0 -> 00BD bit 2 (no wait), bit 1 -> bit 0 (no touch), bit 2 -> bit 1 (no buttons),
; bit 3 -> bit 4 (auto-repeat). Other bits unchanged.
svc_input_mode:
        push r1
        push PS1                ; the tick writes 00BD too
        di
        mov r1, INPUT_FLAGS
        and r1, #$E8
        bbc r0, #0, .b1
        bset r1, #2
.b1:    bbc r0, #1, .b2
        bset r1, #0
.b2:    bbc r0, #2, .b3
        bset r1, #1
.b3:    bbc r0, #3, .set
        bset r1, #4
.set:   mov INPUT_FLAGS, r1
        pop PS1
        pop r1
        ret

; ---------------------------------------------------------------- 7B raw port read
svc_raw_ports:
        mov r0, P0
        com r0
        mov r1, P1
        com r1
        ret
