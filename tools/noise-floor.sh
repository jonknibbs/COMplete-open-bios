#!/usr/bin/env bash
# Plan phase 5's done-when: is a difference from the console's BIOS more than the console's own
# run-to-run noise?
#
#   tools/noise-floor.sh [--images DIR] [--frames N] [--pace] [--margin PCT] [CART...]
#
# Carts read the Timer1 count into their random numbers, so a few cycles' difference anywhere
# can send a game a different way for good. The console's BIOS does that to itself: tap one
# frame later (the cart still starts on the same frame, as the launch waits for a tick) and its
# runs part too. This script measures that floor and puts ours against it.
#
# Frames (always): per cart, runs of smoke's input (tap the first icon at 1200, A every 300
# frames from 2100) under the console's BIOS as it is and with three small changes a player
# makes all the time (the tap and the A presses a frame later; only the A presses a frame
# later; the tap and the A presses 15 frames later), and under ours. `obios framediff` gives
# each run's first frame that differs from the console's first run (from frame 1530: the start
# screens before it differ by design; a later start is matched by frame shift) and where they
# are fully apart (ours is compared at no shift: both BIOSes start a cart on the same frame,
# and a run that stopped early differs from where it stopped). The floor is the soonest of the
# console's three. A cart is `within` when
# ours first differs no sooner than the floor, `same` when ours never differs, and `OUTSIDE`
# otherwise: look at our run's screens there (never the console's) to see why. Our font
# differs from the console's in the BIOS's text services, so a cart that draws text through
# them can be `OUTSIDE` from its first text screen.
#
# --pace: also `gc-cli profile --all-carts` (vblanks 2400-3600) under the console's BIOS three
# times (as it is, the tap and A presses a frame later, the A presses alone a frame later) and
# under ours, and flags a cart whose flips/s under ours falls outside the console's three runs
# by more than the larger of their own spread and --margin percent of the console's first run
# (default 3), and by more than 0.5 flips/s. A flag only fails the run when our frames are fully
# apart from the console's before frame 3600 (or the frames part was not run for that cart). The summary's routine
# column (kernel routines under the console's BIOS) is cut before anything is kept, as in
# tools/profile.sh.
#
# CART: carts named as smoke names them (the file name up to the first " ("), or a prefix of
# one; default every cart. Exits 1 if any cart is OUTSIDE or flagged.
# --images: a folder holding open-internal.bin and open-kernel.bin (default out/bios; this
# script builds obios but not the images).
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
emu="$here/../Game.com Recomp/emulator"
roms="${GC_ROM_DIR:-$here/../Game.com Recomp/Roms}"
cd "$here"
images="out/bios"
frames=4000
pace=0
margin=3
want=()
while [ $# -gt 0 ]; do
  case "$1" in
    --images) images="$2"; shift 2 ;;
    --frames) frames="$2"; shift 2 ;;
    --pace) pace=1; shift ;;
    --margin) margin="$2"; shift 2 ;;
    -*) echo "usage: tools/noise-floor.sh [--images DIR] [--frames N] [--pace] [--margin PCT] [CART...]" >&2; exit 2 ;;
    *) want+=("$1"); shift ;;
  esac
done
[ -f "$images/open-kernel.bin" ] && [ -f "$images/open-internal.bin" ] || {
  echo "no images in $images (run obios build first)" >&2; exit 2; }
cargo build --release -q -p obios
obios="$here/target/release/obios"
dir="out/noise-$$"
rm -rf "$dir"
mkdir -p "$dir"
trap 'rm -rf "$here/$dir"' EXIT
cp "$images/open-internal.bin" "$images/open-kernel.bin" "$dir/"
for c in "$roms"/*.tgc; do
  ln "$c" "$dir/$(basename "$c")" 2>/dev/null || cp "$c" "$dir/"
done
cli() { bash "$emu/tools/agent-cli.sh" "$@"; }
picked() { # name: 0 if no carts were named or it starts with one of them
  [ ${#want[@]} -eq 0 ] && return 0
  local w; for w in "${want[@]}"; do case "$1" in "$w"*) return 0 ;; esac; done; return 1
}
# Smoke's input with the tap moved $1 frames and the A presses $2 frames.
input() {
  local n=$(( (frames - 2100 + 299) / 300 ))
  echo --tap "$((1200 + $1)):30:40:60" --press "$((2100 + $2)):a:10:300:$n" --frames "$((frames + $2))"
}
field() { sed -n "s/.*$1=\([^ ]*\).*/\1/p"; }
status=0

# The soonest of two frame numbers, `-` meaning never.
soonest() { if [ "$1" = - ]; then echo "$2"; elif [ "$2" = - ] || [ "$1" -le "$2" ]; then echo "$1"; else echo "$2"; fi; }
printf '%-34s %-24s %-12s %s\n' "cart" "console: tap+1 A+1 tap+15" "ours" ""
printf '%-34s %-24s %-12s %s\n' "" "first frame that differs" "first/apart" ""
seen=" "
apart_at=""   # lines "name<TAB>frame where ours is fully apart, or -"
compared=0
for c in "$dir"/*.tgc; do
  name="$(basename "$c" .tgc)"; name="${name%% (*}"; short="$name"
  picked "$name" || continue
  case "$seen" in *"|$name|"*) name="$(basename "$c" .tgc)" ;; esac
  seen="$seen|$name|"
  rm -f "$dir"/*.pens "$dir"/*.log
  # A run that leaves no frames (gc-cli failed, or was busy being rebuilt) is tried once more; if
  # it fails again, its error (or its last line of output) is what the "runs failed" row shows.
  run() { # tap shift, A shift, name[, gc-cli args that go before `run`]
    local t="$1" a="$2" n="$3"; shift 3
    local i; for i in 1 2; do
      cli "$@" run --cart "$c" $(input "$t" "$a") --dump-frames "$dir/$n.pens" --dump-from 1500 >"$dir/$n.log" 2>&1 || true
      [ -s "$dir/$n.pens" ] && return 0
    done
    local why; why="$(grep -i -m1 'error\|fail\|busy\|not found\|cannot' "$dir/$n.log" || true)"
    [ -n "$why" ] || why="$(grep -v '^ *$' "$dir/$n.log" | tail -1)"
    failed="$failed $n: $why;"
  }
  failed=""
  run 0 0 con; run 1 1 t1; run 0 1 a1; run 15 15 t15
  run 0 0 open --roms "$here/$dir"
  compared=$((compared + 1))
  if [ -n "$failed" ]; then
    printf '%-34s runs failed:%s\n' "$name" "$failed"; status=1; continue
  fi
  floor=-; firsts=""; o=""
  for v in t1:1 a1:0 t15:15; do
    if r="$("$obios" framediff "$dir/con.pens" "$dir/${v%%:*}.pens" --from 1500 --shift "${v##*:}" 2>&1)"; then
      f="$(echo "$r" | field first)"; firsts="$firsts $f"; floor="$(soonest "$floor" "$f")"
    else failed="$failed $r"; fi
  done
  if [ -n "$failed" ] || ! o="$("$obios" framediff "$dir/con.pens" "$dir/open.pens" --from 1500 --exact 2>&1)"; then
    printf '%-34s runs failed:%s %s\n' "$name" "$failed" "${o:-}"; status=1; continue
  fi
  of="$(echo "$o" | field first)"; oa="$(echo "$o" | field apart)"
  if [ "$of" = "-" ]; then v=same
  elif [ "$floor" != "-" ] && [ "$of" -ge "$floor" ]; then v=within
  else v=OUTSIDE; status=1; fi
  printf '%-34s %-24s %-12s %s\n' "$name" "${firsts# }" "$of/$oa" "$v"
  apart_at="$apart_at$short"$'\t'"$oa"$'\n'
done
rm -f "$dir"/*.pens "$dir"/*.log
[ "$compared" -gt 0 ] || { echo "no cart matched: ${want[*]}" >&2; exit 2; }

if [ "$pace" = 1 ]; then
  # Rows: name and flips/s (field 4 of the summary; routine column cut first, as profile.sh does).
  rows() {
    awk '/^#/ || /^ *run%/ { next }
      $1 ~ /^[0-9.]+$/ && $7 ~ /^(k|sys[0-9A-Fa-f]+|irq|ram|int|cart[0-9]+):[^ ]*$/ {
        name = $0; sub(/^ *([^ ]+ +){7}/, "", name); printf "%s\t%s\n", name, $4; next }
      $1 ~ /^[0-9.]+$/ { print "noise-floor.sh: a profile row with an unexpected layout was dropped" > "/dev/stderr" }'
  }
  pin() { echo --tap "$((1200 + $1)):30:40:60" --press "$((2100 + $2)):a:10:300:5" --skip "$((2400 + $2))" --frames 1200; }
  cli profile --all-carts $(pin 0 0) 2>&1 | rows > "$dir/p0.tsv"
  cli profile --all-carts $(pin 1 1) 2>&1 | rows > "$dir/p1.tsv"
  cli profile --all-carts $(pin 0 1) 2>&1 | rows > "$dir/p2.tsv"
  cli --roms "$here/$dir" profile --all-carts $(pin 0 0) 2>&1 | rows > "$dir/po.tsv"
  for f in p0 p1 p2 po; do
    [ -s "$dir/$f.tsv" ] || { echo "noise-floor.sh: profile run $f gave no rows" >&2; exit 2; }
  done
  echo
  printf '%-34s %s\n' "cart" "flips/s: console (three runs)  ours"
  while IFS=$'\t' read -r name f0; do
    picked "$name" || continue
    get() { awk -F'\t' -v n="$name" '$1 == n { print $2 }' "$dir/$1"; }
    f1="$(get p1.tsv)"; f2="$(get p2.tsv)"; fo="$(get po.tsv)"
    line="$(awk -v a="$f0" -v b="${f1:-$f0}" -v c="${f2:-$f0}" -v o="${fo:-0}" -v m="$margin" 'BEGIN {
      lo = a; hi = a; if (b < lo) lo = b; if (c < lo) lo = c; if (b > hi) hi = b; if (c > hi) hi = c
      off = (o < lo) ? lo - o : (o > hi) ? o - hi : 0
      pct = (a > 0) ? 100 * off / a : 0
      flag = (pct > m && off > hi - lo && off > 0.5) ? sprintf("  <-- %+.1f%% outside", (o < lo ? -pct : pct)) : ""
      printf "%5.1f %5.1f %5.1f   %5.1f%s", a, b, c, o, flag }')"
    # The profiler counts a flip when the shown page differs from one vblank to the next, so a
    # cart that flips more than once a frame (Batman) gets a count that depends on where its
    # flips land against the vblank, not on its pace. If our frames are not fully apart from the
    # console's by the window's end (3600), the player saw the same things at the same times:
    # the pace matches whatever the count says, and the flag is only a note.
    case "$line" in *"<--"*)
      # Keyed by the short name; gc-cli names two dumps that share one "NAME [CRC]", so the CRC
      # is cut, and the note needs every run under that name to stay together through 3600.
      key="$(printf '%s' "$name" | sed 's/ \[[0-9A-Fa-f]\{8\}\]$//')"
      ok="$(printf '%s' "$apart_at" | awk -F'\t' -v n="$key" -v f="$frames" '
        $1 == n { seen = 1; if (!(($2 == "-" && f >= 3600) || ($2 != "-" && $2 + 0 > 3600))) bad = 1 }
        END { print (seen && !bad) ? "yes" : "no" }')"
      if [ "$ok" = yes ]; then
        line="${line/<-- /(}, but frames match through 3600: flip count only)"
      else status=1; fi ;;
    esac
    printf '%-34s %s\n' "$name" "$line"
  done < "$dir/p0.tsv"
fi
exit "$status"
