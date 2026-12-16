; Clock: an app of the open BIOS (docs/apps.md). The time in large seven-segment digits, the
; weekday and the date; A switches between 24-hour and 12-hour time, which is kept in battery
; RAM. The time and date are set in Settings. Our own design. Kernel bank CLOCK_BANK at MMU3
; (6000-7FFF), with the shell's bank 3 at MMU4 (menu.s helpers).

CK = $0310                      ; state, after the shell's SH bytes
CK_DIG = CK + 0                 ; the four big digits as drawn (0-9, 10 blank; FF: draw again)
CK_SEC = CK + 4                 ; the seconds as drawn
CK_DAY = CK + 5                 ; the day of the month as drawn
CK_PM = CK + 6                  ; 0 AM, 1 PM, 2 neither (24-hour) as drawn
CK_STATE_SIZE = 7

CK_Y = 28                       ; the big digits' top row
CK_W = 26                       ; a big digit's size
CK_H = 50
CK_SMALL_X = 162                ; AM/PM and the seconds, right of the minutes

clock:  call stop_refresh
        movw rr12, #str_ck_title
        call screen
        movw rr12, #str_ck_help
        call help
        mov r8, #85             ; the colon
        mov r9, #CK_Y + 16
        mov r10, #6
        mov r11, #6
        mov r12, #INK
        call box
        mov r9, #CK_Y + 34
        call box
        call ck_force
        call ck_update
.go:    movw rr0, #5            ; look at the clock four times a second
        call refresh
.loop:  clr r0                  ; no auto-repeat: a held A acts once
        call next_event_with
        call is_refresh
        br nz, .key
        call ck_update
        br .go
.key:   cmp r0, #$8C            ; B: back to the apps
        br z, .quit
        cmp r0, #$87            ; Menu: the same
        br z, .quit
        cmp r0, #EV_POWER
        br z, .power
        cmp r0, #$8B            ; A: 24-hour or 12-hour
        br nz, .loop
        mov r0, SET_HOURS12
        cmp r0, #1
        br z, .to24
        mov r0, #1
        br .mode
.to24:  clr r0
.mode:  mov SET_HOURS12, r0
        call ck_force
        call ck_update
        br .loop
.quit:  call stop_refresh
        jmp apps_back
.power: jmp sh_power

; Everything is drawn again at the next update.
ck_force:
        movw rr2, #CK
        mov r1, #CK_STATE_SIZE
        mov r0, #$FF
.f:     mov (rr2)+, r0
        dbnz r1, .f
        ret

; Draw whatever has changed since the last update.
ck_update:
        mov r0, CLOCK + 3       ; the hour
        clr r7                  ; r7: 2 (24-hour), else 0 AM, 1 PM
        mov r1, SET_HOURS12
        cmp r1, #1
        br z, .h12
        mov r7, #2
        br .h
.h12:   cmp r0, #12
        br c, .am
        sub r0, #12
        mov r7, #1
.am:    cmp r0, #0
        br nz, .h
        mov r0, #12             ; 0 and 12 are both 12
.h:     call ck_split
        cmp r7, #2
        br z, .lead
        cmp r0, #0              ; 12-hour: no leading zero
        br nz, .lead
        mov r0, #10
.lead:  mov r6, #0
        call ck_put
        mov r0, r1
        mov r6, #1
        call ck_put
        mov r0, CLOCK + 4       ; the minutes
        call ck_split
        mov r6, #2
        call ck_put
        mov r0, r1
        mov r6, #3
        call ck_put
        mov r0, CK_PM           ; AM, PM or neither
        cmp r0, r7
        br z, .secs
        mov r0, r7
        mov CK_PM, r0
        clr r2
        mov r3, r7
        sll r3
        addw rr2, #ck_ampm
        movw rr12, @rr2
        mov r4, #CK_SMALL_X
        mov r5, #CK_Y
        call ck_pens
        call draw_string
.secs:  mov r0, CLOCK + 5
        mov r1, CK_SEC
        cmp r0, r1
        br z, .date
        mov CK_SEC, r0
        mov r4, #CK_SMALL_X
        mov r5, #CK_Y + 44
        call ck_pens
        call draw_dec2
.date:  mov r0, CLOCK + 2
        mov r1, CK_DAY
        cmp r0, r1
        br z, .done
        mov CK_DAY, r0
        call ck_date
.done:  ret

; Text in ink on paper (the big digits use r6 and r7).
ck_pens:
        mov r6, #INK
        mov r7, #PAPER
        ret

; r0 (0-99) as r0 tens, r1 ones.
ck_split:
        mov r1, r0
        clr r0
.t:     cmp r1, #10
        br c, .x
        sub r1, #10
        inc r0
        br .t
.x:     ret

; Big digit r6 (0-3, left to right) shows r0 (0-9, 10 blank): drawn only if it changed.
; Keeps rr0 and r7.
ck_put:
        pushw rr0
        clr r2
        mov r3, r6
        addw rr2, #CK_DIG
        mov r1, @rr2
        cmp r0, r1
        br z, .same
        mov @rr2, r0
        clr r2
        mov r3, r6
        addw rr2, #ck_x
        mov r5, @rr2
        call ck_digit
.same:  popw rr0
        ret

; Draw big digit r0 (0-9, 10 blank) at column r5. Keeps r7.
ck_digit:
        clr r2
        mov r3, r0
        addw rr2, #ck_segs
        mov r6, @rr2            ; its segments, a bit each
        mov r8, r5
        mov r9, #CK_Y
        mov r10, #CK_W
        mov r11, #CK_H
        mov r12, #PAPER
        call box
        mov r12, #INK
        movw rr2, #ck_rects
        mov r4, #7
.seg:   srl r6
        br nc, .next
        mov r0, @rr2
        add r0, r5
        mov r8, r0
        mov r0, 1(rr2)
        add r0, #CK_Y
        mov r9, r0
        mov r0, 2(rr2)
        mov r10, r0
        mov r0, 3(rr2)
        mov r11, r0
        call box
.next:  addw rr2, #4
        dbnz r4, .seg
        ret

; The weekday and the date, centred under the time.
ck_date:
        mov r8, #0
        mov r9, #96
        mov r10, #200
        mov r11, #32
        mov r12, #PAPER
        call box
        call ck_pens
        call ck_weekday
        clr r2
        mov r3, r0
        sll r3
        addw rr2, #ck_days
        movw rr12, @rr2
        mov r5, #100
        call draw_centred
        call ck_month           ; rr12: the month's name, r1 its length
        add r1, #7              ; a day digit, two spaces and the year's four digits
        mov r0, CLOCK + 2
        cmp r0, #10
        br c, .one
        inc r1
.one:   call centre_x
        mov r5, #116
        cmp r0, #10
        br c, .d1
        call draw_dec2
        br .sp
.d1:    add r0, #'0'
        call draw_char
        add r4, #6
.sp:    add r4, #6
        call ck_month
        call draw_string
        add r4, #6
        mov r0, CLOCK
        jmp draw_year

; rr12 = the clock's month's name, r1 = its length.
ck_month:
        call ck_mindex
        clr r2
        mov r3, r0
        sll r3
        addw rr2, #ck_months
        movw rr12, @rr2
        movw rr2, rr12
        clr r1
.n:     mov r0, (rr2)+
        cmp r0, #0
        br z, .x
        inc r1
        br .n
.x:     ret

; r0 = the clock's month, 0 January to 11 December; a month out of 1-12 counts as January.
ck_mindex:
        mov r0, CLOCK + 1
        cmp r0, #13
        br c, .m
        mov r0, #1
.m:     cmp r0, #0
        br nz, .ok
        inc r0
.ok:    dec r0
        ret

; r0 = the clock's weekday, 0 Sunday to 6 Saturday. The clock's years run from 1980 (a leap
; year, and a Tuesday on 1 January) to 2079, and 365 is 1 more than a multiple of 7, so the day
; of the week moves on by one for each year and one more for each leap year before it.
ck_weekday:
        mov r1, CLOCK           ; years since 1980
        mov r0, r1
        add r0, #3
        srl r0
        srl r0                  ; leap years before this one
        add r0, r1
        add r0, #2              ; 1 January 1980
        mov r1, r0
        call ck_mindex
        mov r3, r0
        mov r0, r1
        clr r2
        addw rr2, #ck_mdays
        mov r4, @rr2
        add r0, r4
        cmp r3, #2              ; past February in a leap year
        br c, .day
        mov r4, CLOCK
        and r4, #3
        br nz, .day
        inc r0
.day:   mov r4, CLOCK + 2
        add r0, r4
        dec r0
.mod:   cmp r0, #7
        br c, .x
        sub r0, #7
        br .mod
.x:     ret

; Each big digit's column.
ck_x:   .db 20, 52, 98, 130

; Seven segments for 0-9 and blank: bit 0 the top, then clockwise (1 upper right, 2 lower
; right, 3 bottom, 4 lower left, 5 upper left), bit 6 the middle.
ck_segs:
        .db $3F, $06, $5B, $4F, $66, $6D, $7D, $07, $7F, $6F, $00

; Each segment's rectangle in the digit, in bit order: column, row, width, height.
ck_rects:
        .db 0, 0, CK_W, 6
        .db CK_W - 6, 0, 6, CK_H / 2
        .db CK_W - 6, CK_H / 2, 6, CK_H / 2
        .db 0, CK_H - 6, CK_W, 6
        .db 0, CK_H / 2, 6, CK_H / 2
        .db 0, 0, 6, CK_H / 2
        .db 0, (CK_H - 6) / 2, CK_W, 6

; The days before each month in a common year, modulo 7.
ck_mdays:
        .db 0, 3, 3, 6, 1, 4, 6, 2, 5, 0, 3, 5

ck_ampm:
        .dw str_ck_am, str_ck_pm, str_ck_24
ck_days:
        .dw str_ck_sun, str_ck_mon, str_ck_tue, str_ck_wed, str_ck_thu, str_ck_fri, str_ck_sat
ck_months:
        .dw str_ck_jan, str_ck_feb, str_ck_mar, str_ck_apr, str_ck_may, str_ck_jun
        .dw str_ck_jul, str_ck_aug, str_ck_sep, str_ck_oct, str_ck_nov, str_ck_dec

str_ck_title:   .db "CLOCK", 0
str_ck_help:    .db "A 12/24 HOURS  B BACK", 0
str_ck_am:      .db "AM", 0
str_ck_pm:      .db "PM", 0
str_ck_24:      .db "  ", 0
str_ck_sun:     .db "Sunday", 0
str_ck_mon:     .db "Monday", 0
str_ck_tue:     .db "Tuesday", 0
str_ck_wed:     .db "Wednesday", 0
str_ck_thu:     .db "Thursday", 0
str_ck_fri:     .db "Friday", 0
str_ck_sat:     .db "Saturday", 0
str_ck_jan:     .db "January", 0
str_ck_feb:     .db "February", 0
str_ck_mar:     .db "March", 0
str_ck_apr:     .db "April", 0
str_ck_may:     .db "May", 0
str_ck_jun:     .db "June", 0
str_ck_jul:     .db "July", 0
str_ck_aug:     .db "August", 0
str_ck_sep:     .db "September", 0
str_ck_oct:     .db "October", 0
str_ck_nov:     .db "November", 0
str_ck_dec:     .db "December", 0
