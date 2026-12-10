; Battery RAM: the ten save records (spec 1.7, section 6 4C). Kernel bank 7, at MMU2 through
; the `far2` stub svc_record (system.s).

; 4C: find the record for game id rr0, or make one (with r2 at +2), and move it to the front.
; rr0 = FC63 (its data); carry clear = found, set = made now. Records move through the
; scratch area FC20-FC5F. A new record's data is not cleared.
record_far:
        pushw rr2
        pushw rr4
        pushw rr6
        pushw rr8
        movw rr8, rr0           ; the id
        movw rr4, #RECORDS
        clr r3                  ; index
.find:  movw rr6, @rr4
        cmpw rr6, rr8
        br z, .found
        addw rr4, #RECORD_SIZE
        inc r3
        cmp r3, #RECORD_COUNT
        br nz, .find
        movw rr4, #RECORDS      ; not there: the first free record (id 0000), else the last
        clr r3
.free:  movw rr6, @rr4
        cmpw rr6, #0
        br z, .new
        cmp r3, #RECORD_COUNT - 1
        br z, .new
        addw rr4, #RECORD_SIZE
        inc r3
        br .free
.new:   cmp r3, #0
        br z, .stamp
        call shift_down         ; records 0 to r3-1 down one; the scratch becomes the first
        movw rr4, #RECORD_SCRATCH
        movw rr6, #RECORDS
        call copy_record
.stamp: movw rr4, #RECORDS
        movw rr6, rr8
        mov (rr4)+, r6
        mov (rr4)+, r7
        mov (rr4)+, r2
        call hs_stamp
        setc
        br .out
.found: cmp r3, #0
        br z, .first
        movw rr6, #RECORD_SCRATCH       ; the record to the scratch, the others down,
        call copy_record                ; the scratch to the front
        call shift_down
        movw rr4, #RECORD_SCRATCH
        movw rr6, #RECORDS
        call copy_record
.first: call hs_stamp
        clrc
.out:   movw rr0, #RECORDS + 3
        popw rr8
        popw rr6
        popw rr4
        popw rr2
        ret

; The open BIOS's own note of when game rr8 last opened its record (docs/apps.md, Battery RAM):
; today's date on its score-table entry, making the entry if there is none (a free one, else
; one whose game has no record any more). Only once the shell has set the table up. Writes
; only HS_GAMES; carts never use those bytes (spec 1.7). Keeps every register.
hs_stamp:
        pushw rr0
        pushw rr4
        pushw rr6
        push r3
        movw rr0, HS_SIG
        cmpw rr0, #HS_MAGIC
        br nz, .done
        cmpw rr8, #0
        br z, .done
        movw rr4, #HS_GAMES
        mov r3, #HS_GAME_COUNT
.find:  movw rr6, @rr4
        cmpw rr6, rr8
        br z, .date
        addw rr4, #HS_GAME_SIZE
        dbnz r3, .find
        movw rr4, #HS_GAMES
        mov r3, #HS_GAME_COUNT
.free:  movw rr6, @rr4
        cmpw rr6, #0
        br z, .make
        call hs_stale
        br z, .make
        addw rr4, #HS_GAME_SIZE
        dbnz r3, .free
        br .done                ; can't happen: ten records, ten entries
.make:  movw rr6, rr4
        mov r0, r8
        mov (rr6)+, r0
        mov r0, r9
        mov (rr6)+, r0
        mov r3, #HS_GAME_SIZE - 2
        clr r0                  ; no date yet, and no score seen
.clr:   mov (rr6)+, r0
        dbnz r3, .clr
.date:  call hs_date
        mov 2(rr4), r0           ; HS_G_DATE
        mov 3(rr4), r1
.done:  pop r3
        popw rr6
        popw rr4
        popw rr0
        ret

; Z set if no record has game id rr6. Changes r0, r1.
hs_stale:
        pushw rr4
        push r3
        movw rr4, #RECORDS
        mov r3, #RECORD_COUNT
.rec:   movw rr0, @rr4
        cmpw rr0, rr6
        br z, .has
        addw rr4, #RECORD_SIZE
        dbnz r3, .rec
.has:   cmp r3, #0
        pop r3
        popw rr4
        ret

; Copy 64 bytes from rr4 to rr6. Keeps every register.
copy_record:
        pushw rr4
        pushw rr6
        push r0
        push r1
        mov r1, #RECORD_SIZE
.copy:  mov r0, (rr4)+
        mov (rr6)+, r0
        dbnz r1, .copy
        pop r1
        pop r0
        popw rr6
        popw rr4
        ret

; Move records r3-1 down to 0 one place down (record i to i+1). Keeps every register.
shift_down:
        pushw rr4
        pushw rr6
        push r3
        movw rr6, #RECORDS
        clr r4
        mov r5, r3
        mult rr4, #RECORD_SIZE
        addw rr6, rr4           ; record r3
.rec:   movw rr4, rr6
        subw rr4, #RECORD_SIZE
        call copy_record
        movw rr6, rr4
        dbnz r3, .rec
        pop r3
        popw rr6
        popw rr4
        ret
