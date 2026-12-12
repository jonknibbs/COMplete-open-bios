; The probe cart: calls one BIOS service at a time for the conformance tool (crates/obios).
;
; On the run message it waits for the host. The host writes the registers to load at ARGS
; (r0-r15), the service number at SVC and any RAM the case needs, then sets CMD to 1. The
; probe loads the registers, calls the service through the gate at 20F1 and stops at `post`,
; where the host reads the registers, flags and memory. Then it waits again.
;
; The host finds `pre` and `post` by symbol, and times the call from one to the other.
; Bank $24-$25 (image bank $12) holds a test pattern for blit probes, made by the tool.

        .title "PROBE"
        .program_id 0
        .chip 256K

CMD = $E000                     ; 1: call the service now
SVC = $E002                     ; the service number
ARGS = $E010                    ; r0-r15 to load before the call

        .bank $20
        .org $4020
entry:  cmp r2, #0
        br z, wait
        ret

wait:   mov r0, CMD
        cmp r0, #1
        br nz, wait
        clr r0
        mov CMD, r0
        movw rr0, ARGS + 8
        movw rr8, rr0
        movw rr0, ARGS + 10
        movw rr10, rr0
        movw rr0, ARGS + 12
        movw rr12, rr0
        movw rr0, ARGS + 14
        movw rr14, rr0
        movw rr6, ARGS + 6
        movw rr4, ARGS + 4
        movw rr2, ARGS + 2
        movw rr0, ARGS + 0
pre:    call gate
post:   nop
        br wait

gate:   pushw rr6
        mov r7, SVC
        jmp $20F1

        .bank $24
        .org $4000
pattern:
        .incbin "pattern.bin"

; Compressed-image test data for 56 (spec 6, Graphics, `56`), at bank $26 = 6000 when bank
; $26 is mapped at MMU3: literals, short and long runs, a run across columns, and a last run
; longer than any image.
        .bank $26
        .org $6000
rle_data:
        .db $1B, $E4, $C5, $55, $00, $12, $C0, $50, $00, $AA, $C3, $F0, $39, $93
        .db $C1, $C0, $C1, $FF, $7E, $C2, $0F, $81, $42, $DB, $66, $C0, $30, $00, $5A
        .db $01, $02, $03, $04, $C8, $CC, $05, $06, $07, $BF, $C0, $00, $00, $27

; A long sample for probes that need one playing (spec "Sample data format"): `33` with
; r1:rr2 = 05:0000 (bank $28). L = 7FF0, so it plays the 7FF0 bytes after the header (banks
; $28-$2B, about 8 s): the image's unused bytes, silence or noise, which no probe listens to.
        .bank $28
        .org $6000
long_sample:
        .db $00, $7F, $F0
