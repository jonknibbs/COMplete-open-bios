#!/usr/bin/env bash
# Compares every cart's pacing under the console's BIOS and under ours (plan phase 5: "profiles
# match within a stated margin"), using gc-cli's `profile --all-carts` summary rows.
#
#   tools/profile.sh [--images DIR] [--margin PCT] [--offset N] [--frames N]
#
# --images: a folder holding our open-internal.bin and open-kernel.bin (default out/bios; this
# script does not build, so a builder's rebuild cannot change the images mid-run).
# --offset N: for a BIOS that starts a cart sooner than the console's after the same tap, our run
# keeps smoke's tap at 1200 but moves its A presses (every 300 frames from 2100) and the window
# (vblanks 2400 on) N frames earlier, so both see the same scenes. Default 0: ours now launches
# on the console's schedule (spec 2.5).
# Carts whose flip rate swings with small CPU-speed changes or random content (Batman,
# Jeopardy!, Mortal Kombat Trilogy, Williams Arcade Classics) can still be flagged; compare
# them on per-service probe cycles instead.
# Prints, per cart: irq%, never-halted frames, flips/s, pace and late flips under each BIOS, and
# flags carts whose flips/s differ by more than --margin percent (default 10) and by more than
# 0.5 flips/s (below that a few flips swing the percentage).
#
# Clean room: the summary's "top routine" column names kernel routines under the console's BIOS,
# so it is cut from both runs before anything is printed or saved. Only aggregates are kept.
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
emu="$here/../Game.com Recomp/emulator"
roms="${GC_ROM_DIR:-$here/../Game.com Recomp/Roms}"
cd "$here"
images="out/bios"
margin=10
offset=0
frames=1200
args=()
while [ $# -gt 0 ]; do
  case "$1" in
    --images) images="$2"; shift 2 ;;
    --margin) margin="$2"; shift 2 ;;
    --offset) offset="$2"; shift 2 ;;
    --frames) frames="$2"; shift 2 ;;
    *) args+=("$1"); shift ;;
  esac
done
[ -f "$images/open-kernel.bin" ] && [ -f "$images/open-internal.bin" ] || {
  echo "no images in $images (run obios build first)" >&2; exit 2; }
dir="out/roms-$$"
rm -rf "$dir"
mkdir -p "$dir"
trap 'rm -rf "$here/$dir"' EXIT
cp "$images/open-internal.bin" "$images/open-kernel.bin" "$dir/"
for c in "$roms"/*.tgc; do
  ln "$c" "$dir/$(basename "$c")" 2>/dev/null || cp "$c" "$dir/"
done
# Rows: run% irq% full flip/s pace late <top routine> cart. Keep the first six and the name.
cut_rows() {
  # Field 7 must be one routine token (k:, sysNN:, irq:, ram:, int:, cartN:); a row laid out
  # any other way is dropped, so a layout change can never push routine text into the name.
  awk '/^#/ || /^ *run%/ { next }
    $1 ~ /^[0-9.]+$/ && $7 ~ /^(k|sys[0-9A-Fa-f]+|irq|ram|int|cart[0-9]+):[^ ]*$/ {
      name = $0; sub(/^ *([^ ]+ +){7}/, "", name)
      printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n", name, $1, $2, $3, $4, $5, $6; next }
    $1 ~ /^[0-9.]+$/ { print "profile.sh: a row with an unexpected layout was dropped" > "/dev/stderr" }'
}
cli() { bash "$emu/tools/agent-cli.sh" "$@"; }
# Smoke's default input, written out so it can be moved: tap the first icon at 1200, then A
# every 300 frames from 2100 to the end of the window (2400 + frames).
input() {
  local o="$1" n=$(( (2400 + frames - 2100) / 300 + 1 ))
  echo --tap "1200:30:40:60" --press "$((2100 - o)):a:10:300:$n" --skip "$((2400 - o))" --frames "$frames"
}
con="$(cli profile --all-carts $(input 0) "${args[@]}" 2>&1 | cut_rows)"
open="$(cli --roms "$here/$dir" profile --all-carts $(input "$offset") "${args[@]}" 2>&1 | cut_rows)"
printf '%s\n' "$con" > "$dir/con.tsv"
printf '%s\n' "$open" > "$dir/open.tsv"
awk -F'\t' -v m="$margin" '
  NR == FNR { c[$1] = $0; next }
  !($1 in c) { printf "%-34s missing under the console\n", $1; bad++; next }
  { split(c[$1], k, "\t")
    d = (k[5] + 0 == 0) ? (($5 + 0 == 0) ? 0 : 100) : 100 * ($5 - k[5]) / k[5]
    a = $5 - k[5]; if (a < 0) a = -a
    flag = ((d > m || d < -m) && a > 0.5) ? "  <-- " sprintf("%+.0f%%", d) : ""
    if (flag != "") bad++
    printf "%-34s irq %5s/%5s  full %4s/%4s  flip/s %5s/%5s  pace %2s/%2s  late %3s/%3s%s\n",
      $1, k[3], $3, k[4], $4, k[5], $5, k[6], $6, k[7], $7, flag }
  END { printf "\nconsole/ours; %d cart(s) outside %s%% on flips/s\n", bad, m; exit bad > 0 }
' "$dir/con.tsv" "$dir/open.tsv"
