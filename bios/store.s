; The store check at a cold start (spec 1.7, "The store check at a cold start"), in kernel bank 3
; with power.s. Called by `start` before the carts' power-on init; the late part after it.
;
; The store is the console's own format (the signature AA AA AA AA at F3FC-F3FF and a chain of
; F0 / length entries from E000) on purpose, an explicit exception to CLAUDE.md's rule on byte
; strings, approved by the user on 2026-12-16: records survive moving a console between the
; console's BIOS and this one. No cart reads these bytes (spec 1.7).

STORE = $E000                   ; the chain starts here
STORE_SIG = $F3FC               ; four bytes AA; the chain must end before them
STORE_ENTRY = $F0
STORE_END = $FF
STORE_MARK = $AA
LATE_END = $FEE2                ; the late clear: FC60 up to here (FEE0-FEE1 included)

; The sequence: blank or damaged RAM is reformatted silently; a valid store asks keep or clear
; (the prompt), and B clears the same way. 00BC bit 0 says "reformatted" (set), as the spec's
; 2.3 gives it. Out: 00BC bit 0 set when the store was reformatted, clear when kept.
store_check:
        movw rr2, #STORE_SIG
        mov r1, #4
.sig:   mov r4, (rr2)+
        cmp r4, #STORE_MARK
        br nz, .bad
        dbnz r1, .sig
        movw rr2, #STORE
.walk:  mov r4, @rr2
        cmp r4, #STORE_END      ; the end of the chain: formatted
        br z, .good
        cmp r4, #STORE_ENTRY
        br nz, .bad
        mov r5, 1(rr2)          ; the entry's length n (rr4 = 00 n): it takes n + 3 bytes
        clr r4
        addw rr2, rr4
        addw rr2, #3
        cmpw rr2, #STORE_SIG    ; a chain running into the signature or past it: unformatted
        br c, .walk             ;   (the console does not check this; spec 1.7)
.bad:   call store_reformat
        call store_stall
        bset SYS_FLAGS2, #0
        ret
.good:  call store_prompt
        cmp r0, #1
        br nz, .kept
        call store_reformat
        bset SYS_FLAGS2, #0
.kept:  ret

; The reformat's early part (spec 1.7 table): E000-F3FF as an empty store, and our own score
; table FEE2-FFE5 (FEE2-FEE7 is the console's Calendar page, which it also resets here), so
; the shell sets the table up again. Our name and settings (FFE6-FFFF) are kept. The cart's
; records and the Solitaire score are cleared after its init (store_late).
store_reformat:
        movw rr2, #STORE
        movw rr4, #STORE_SIG
        call fill0
        mov r0, #STORE_ENTRY    ; one empty entry, then the end: F0 00 00 FF
        mov $E000, r0
        mov r0, #STORE_END
        mov $E003, r0
        mov r0, #STORE_MARK
        mov $F3FC, r0
        mov $F3FD, r0
        mov $F3FE, r0
        mov $F3FF, r0
        movw rr2, #HS
        movw rr4, #HS_END
        ; (falls through)
        .if (((STORE_SIG - STORE) & 1) + ((HS_END - HS) & 1) + ((LATE_END - RECORDS) & 1)) != 0
        .error "fill0 clears two bytes a pass: every range must be even"
        .endif
; Zero the bytes from rr2 up to rr4 (not including it), two at a time (an even count).
fill0:  clr r0
.l:     mov (rr2)+, r0
        mov (rr2)+, r0
        cmpw rr2, rr4
        br nz, .l
        ret

; The reformat takes the console about 154,000 cycles (spec 1.7), so its power-on init comes
; about 183,500 cycles after reset (spec 2.3). Ours runs shorter (about 146,000 cycles to the init); the rest is waited out.
; The internal ROM enters the kernel 484 cycles after reset (internal.s, as the console's does), which
; this counts in: it was 37,600 when ours entered at 52.
STORE_WAIT = 37168
store_stall:
        stall STORE_WAIT
        ret

; After the carts' power-on init, if the store was reformatted: the records FC60-FEDF, every
; byte, and the Solitaire best score FEE0-FEE1 (spec 1.7).
store_late:
        movw rr2, #RECORDS
        movw rr4, #LATE_END
        jmp fill0

; The keep-or-clear prompt: the tick on, interrupts on, our own screen; A keeps, B clears, every
; other key, Power, Menu, Pause and touches are ignored, with no time limit. Then the machine
; is as the cart's power-on init finds it after a prompt (spec 2.3): interrupts off, the tick
; and the LCD on, the queue empty. Out: r0 = 1 for B (clear), 0 for A (keep).
store_prompt:
        mov TM1D, #$18
        mov TM1C, #$81
        mov IE0, #0
        mov IE1, #$50
        ei
        movw rr12, #str_store_title
        call screen
        movw rr12, #str_store_1
        mov r5, #36
        call .line
        movw rr12, #str_store_2
        mov r5, #48
        call .line
        movw rr12, #str_store_a
        mov r5, #76
        call .line
        movw rr12, #str_store_b
        mov r5, #92
        call .line
        movw rr12, #str_store_help
        call help
        mov r0, #$FF            ; a key held from power-on does not count: wait for a scan that
        mov LAST_KEY, r0        ;   finds nothing pressed (it sets LAST_KEY to 00; a held key
.free:  mov r0, #4              ;   leaves its code there), taking and dropping events
        mov INPUT_FLAGS, r0
        call svc_get_event
        mov r0, LAST_KEY
        cmp r0, #0
        br nz, .free
        call queue_clear
.wait:  clr r0                  ; waits for an event, no auto-repeat
        mov INPUT_FLAGS, r0
        call svc_get_event
        cmp r0, #$8B
        br z, .out
        cmp r0, #$8C
        br nz, .wait
.out:   di
        push r0
        mov IE0, #0
        call queue_clear
        clr r0
        mov INPUT_FLAGS, r0
        call auto_off_reload
        pop r0
        sub r0, #$8B            ; 0 for A, 1 for B
        ret
.line:  mov r4, #8
        jmp draw_string

str_store_title: .db "SAVED DATA", 0
str_store_1:    .db "Saved data was found in the", 0
str_store_2:    .db "battery memory.", 0
str_store_a:    .db "A    Keep it", 0
str_store_b:    .db "B    Clear it all", 0
str_store_help: .db "A KEEP  B CLEAR", 0
