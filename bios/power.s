; Power-on and warm start (kernel bank 3, at MMU4 while the BIOS runs) (spec 2.3, 6E): set the machine and the kernel RAM up, send the
; power-on init to each cart present, start the tick, and go to the shell.

boot:   di
        mov SYS, #$46           ; 16-bit stack
        mov SPH, #$03
        mov SPL, #$FF
        mov PS0, #0
        mov CKC, #$A3
        mov P0C, #$00           ; the ports as at a cart's init
        mov P1C, #$FC
        mov P2C, #$FF
        mov P3C, #$A2
        mov P0, #$FF
        mov P1, #$FF
        mov P2, #$FF
        mov P3, #$33            ; DTR, RTS, bit 4 and 5 high, no slot; the only whole write (spec,
                                ;   the link lines: later writes change only their own bits)
        mov SGC, #0
        mov TM1C, #0
        mov MMU4, #3
        movw rr0, #$0080        ; clear the BIOS's RAM (the stack too: nothing is on it)
        clr r2
.clr:   mov (rr0)+, r2
        cmpw rr0, #$0400
        br nz, .clr
        movw rr0, #CLOCK        ; the clock at power-on: 1 January 2026, 00:00:00 (year 2E). The
        mov r2, #$01            ;   console's is 10 October 1996 (spec 3.3); ours differs on
        mov r3, #$2E            ;   purpose, the user's choice (plan section 6)
        mov (rr0)+, r3
        mov (rr0)+, r2
        mov (rr0)+, r2
        movw rr0, #$FFF0
        movw POWER_ON_0110, rr0
        call set_vectors
        jmp start

; 6E after the cart's message 2 (system.s): the off state, the wait for Power, and the wake
; (spec 6, 6E; 2.5). Interrupts stay off until the wake.
power_off:
        mov r0, ACTIVE_APP      ; the shell (0) or an app (1): the music may be playing. Anything
        cmp r0, #2              ;   else (a cart's 4, or what a cart wrote to 0168): the music was
        br nc, .nomus           ;   stopped before it started, and MUS is the cart's RAM
        call mus_stop           ; the shell's music (menu.s): the hook and the sound hardware as they were
.nomus:
        clr r0
        mov SEQ_FLAGS, r0
        mov SGC, #0
        di
        mov SYS_FLAGS2, r0
        and P3, #$2F            ; no slot selected, P3 bit 4 clear
        mov P1, #$FF
        mov P2, #$FF
        mov P0C, #$55
        mov P1C, #$55
        mov P2C, #$55
        movw rr0, #36000        ; about 8 frames (about 20.5 cycles a pass)
.w8:    nop
        nop
        decw rr0
        br nz, .w8
.held:  bbc P0, #0, .held       ; until Power is released
        mov LCDC, #0
        mov IE0, #0
        mov IR0, #0
        mov IE1, #$04           ; only the PIO interrupt (the Power key) wakes the console
        mov IR1, #0
.off:   bbs P0, #0, .off        ; Power is polled: the emulator never raises PIO

; The wake: as power-on, but the vectors, 0110-012F (tick count, clock, auto-off), 0198-03FF
; (the tick hook too) and battery RAM are kept; the bank bytes stay 00. Then the menu.
wake:   mov SPH, #$03
        mov SPL, #$FF
        mov PS0, #0
        mov IE0, #0
        mov IR0, #0
        mov IE1, #0
        mov IR1, #0
        mov P0C, #$00
        mov P1C, #$FC
        mov P2C, #$FF
        movw rr0, #$0080
        clr r2
.c1:    mov (rr0)+, r2
        cmpw rr0, #$0100
        br nz, .c1
        movw rr0, #$0130
.c2:    mov (rr0)+, r2
        cmpw rr0, #$0198
        br nz, .c2
        call queue_clear
        call sound_init         ; the default link rings
        movw rr0, VEC_TIMER1    ; off before the power-on count ended: its handler is in bank 5,
        cmpw rr0, #boot_irq     ;   whose bank byte was just cleared; the system tick instead
        br nz, .vec
        movw rr0, #systick
        movw VEC_TIMER1, rr0
.vec:   mov TM1D, #$18          ; the system tick, dividers reloaded
        mov TM1C, #$81
        mov r0, #4
        mov SCAN_DIV, r0
        mov r0, #10
        mov TIMER_DIV, r0
        mov IE1, #$50
        mov IR1, #$50           ; a tick and a clock second are taken at once
        ei
        call svc_gfx_init
        call detect_carts
        mov r2, #MSG_INIT
        call init_carts
        mov MMU4, #3
        movw rr0, #$FFFF        ; the menu starts once Power is let go (it would repeat)
        call mux
.rel:   bbc P0, #0, .rel
        mov r0, AUTO_OFF        ; the menu's settings, but the countdown is kept
        push r0
        call apply_settings
        pop r0
        mov AUTO_OFF, r0
        call mus_reset          ; the music's RAM (cart RAM) holds what a cart turned off left
        call welcome            ;   there, and the greeting's key wait reads it; then the greeting,
        jmp menu                ;   if a name is set (menu.s)

; The menu after a cart's exit: the music's RAM is in cart RAM, which the cart kept, and holds
; anything.
menu_in:
        call mus_reset
        jmp menu

start:  call queue_clear
        mov r0, #4
        mov SCAN_DIV, r0
        mov r0, #10
        mov TIMER_DIV, r0
        movw rr0, #tone_hook
        movw TICK_HOOK, rr0
        call auto_off_reload
        call sound_init         ; link rings, waveform (sound.s)
        mov CLKT, #$80          ; the clock: once a second (enabled with the tick, later)
        call detect_carts
        call store_check        ; the cold-start store check (store.s; spec 1.7): reformats, or
                                ;   asks keep or clear. 00BC bit 0 = reformatted (01 at the init, 2.3)
        mov r2, #MSG_INIT       ; power-on init, slot 1 first, interrupts off (the prompt, if it ran,
        call init_carts         ;   leaves the tick on: spec 2.3)
        bbc SYS_FLAGS2, #0, .kept
        call store_late         ; reformatted: the records and the Solitaire score, after the init
.kept:
        movw rr0, #$0000        ; 01B8-01BF after the carts' power-on init (spec 1.6): 00 00
        movw $01B8, rr0         ;   00 00, 01 01 01, 00; their launch init and start see them
        movw $01BA, rr0
        movw rr0, #$0101
        movw $01BC, rr0
        movw rr0, #$0100
        movw $01BE, rr0
        mov TM1D, #$18          ; the system tick, about 203 Hz
        mov TM1C, #$81
        mov IE0, #0
        mov IE1, #$50           ; Timer1 and the clock timer
        ei
        jmp shell

