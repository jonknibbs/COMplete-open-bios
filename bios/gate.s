; The three fixed entry points carts jump to (20F1, 2142, 22FA) and the service dispatch.
;
; A cart calls service N with `call stub`, where the stub is `pushw rr6 / mov r7, #N /
; jmp 20F1`. The gate pops the cart's rr6 again before the service runs, so a service starts
; with every register as the cart had it and returns with `ret` straight to the cart
; (spec 1.1). The word at 012A is the gate's scratch. A service whose code is outside kernel
; bank 2 is reached through a `far2` stub in bank 2, which maps its bank at MMU2 for the call.

        .org $20F1
; The dispatch runs in place, up to 2142 (no jump to it): its cost is part of every service's,
; so it is kept short (docs/plan.md phase 5, timing).
gate:   cmp r7, #SERVICE_COUNT
        br uge, .none
        clr r6
        addw rr6, rr6
        movw rr6, svc_table(rr6)
        movw GATE_SCRATCH, rr6
        popw rr6
        jmp @GATE_SCRATCH
.none:  popw rr6                ; numbers past the table do nothing
        ret

        .org $2142
; The end of the Timer1 handler (spec 1.2).
irq_tail:
        mov MMU2, r14
        mov PS0, SAVED_PS0
        iret

        .org $22FA
; Post the event r0 with parameter r1 (spec 1.3).
post_event:
        jmp event_post

; Services not written yet do nothing: registers as they were.
svc_none:
        ret

; Far services. Code that reads cart pointers or runs at interrupt time stays in bank 2
; (2000-3FFF). Other service code lives in kernel banks 5-8, assembled at 4000-5FFF and run at
; MMU2 through a `far2` stub in bank 2. While it runs, 4000-5FFF is BIOS code, so it must not
; read cart pointers there; it suits services that map their own source at MMU3/MMU4 (56).
; Interrupts are safe: their stubs map MMU2 from the bank bytes and put it back.
; Kernel bank 3 (8000-9FFF at MMU4) holds only the BIOS's own screens, run with no cart
; running: an interrupt remaps only MMU2, so a cart's tick hook or handler at 8000-9FFF would
; run BIOS code while bank 3 is mapped there.
; A stub that runs `target`, in another kernel bank, at MMU2 (4000-5FFF), and puts MMU2 back.
        .macro far2 target
        push MMU2
        mov MMU2, #bank(\target)
        call \target
        pop MMU2
        ret
        .endm
; The same for a target reached only this way, which ends with `jmp far2_ret` in place of `ret`
; (cheaper by a call and a return: docs/plan.md phase 5, timing).
        .macro far2j target
        push MMU2
        mov MMU2, #bank(\target)
        jmp \target
        .endm
far2_ret:
        pop MMU2
        ret
