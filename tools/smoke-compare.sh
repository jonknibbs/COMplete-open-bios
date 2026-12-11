#!/usr/bin/env bash
# Plan phase 5's done-when: `smoke` with our images against `smoke` with the console's BIOS,
# cart by cart, on the final frame's hash.
#
#   tools/smoke-compare.sh [--images DIR] [--offset N] [--frames N] [--sheet FILE]
#
# The console's BIOS runs smoke's default input (tap the first icon at 1200, A every 300 frames
# from 2100, 4000 frames). Our BIOS now starts a cart on the same frame after the same tap, so
# both runs use the same input; --offset N moves our A presses and end N frames earlier, for a
# BIOS whose launch is shorter (default 0). --sheet writes a contact sheet
# of our run only (never of the console's: its screens are not looked at here). The pixel
# percentage is a parity measure only: never tune our font or art to make it smaller.
# Prints each cart as `same` or `differs`, with both hashes, and exits 1 if any differ.
# --images: a folder holding open-internal.bin and open-kernel.bin (default out/bios; this
# script does not build).
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
emu="$here/../Game.com Recomp/emulator"
roms="${GC_ROM_DIR:-$here/../Game.com Recomp/Roms}"
cd "$here"
images="out/bios"
offset=0
frames=4000
sheet=()
while [ $# -gt 0 ]; do
  case "$1" in
    --images) images="$2"; shift 2 ;;
    --offset) offset="$2"; shift 2 ;;
    --frames) frames="$2"; shift 2 ;;
    --sheet) sheet=(--sheet "$2"); shift 2 ;;
    *) echo "usage: tools/smoke-compare.sh [--images DIR] [--offset N] [--frames N] [--sheet FILE]" >&2; exit 2 ;;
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
cli() { bash "$emu/tools/agent-cli.sh" "$@"; }
# Smoke's default input written out, moved by $1 frames: tap at 1200, A every 300 from 2100.
input() {
  local o="$1" n=$(( (frames - 2100 + 299) / 300 ))
  echo --tap "1200:30:40:60" --press "$((2100 - o)):a:10:300:$n" --frames "$((frames - o))"
}
# Rows: status distinct last hash name. Keep name and hash.
rows() {
  awk '$2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/ && $4 ~ /^[0-9A-F]{8}$/ {
    name = $0; sub(/^ *[^ ]+ +[0-9]+ +[0-9]+ +[0-9A-F]+  /, "", name); sub(/  \(was .*$/, "", name)
    printf "%s\t%s\n", name, $4 }'
}
cli smoke --all $(input 0) 2>&1 | rows > "$dir/con.tsv"
cli --roms "$here/$dir" smoke --all $(input "$offset") "${sheet[@]}" 2>&1 | rows > "$dir/open.tsv"
# For a cart whose final frame differs: how many of its 32,000 pixels differ (the final frame's
# raw pens from `run --dump-frames`, compared byte by byte). Carts that draw text through the
# BIOS's text services differ by a few percent at most (our font); a different scene differs by
# much more.
pixels() {
  local cart="$1" o="$2" roms="$3"
  local f="$dir/pens-con.bin"
  [ -z "$roms" ] || f="$dir/pens-open.bin"
  cli ${roms:+--roms "$roms"} run --cart "$cart" $(input "$o") --dump-frames "$f" --dump-from "$((frames - o - 1))" >/dev/null 2>&1
  [ -s "$f" ] || { echo "?"; return; }
}
status=0
same=0
n=0
while IFS=$'\t' read -r name hash; do
  n=$((n + 1))
  want="$(awk -F'\t' -v n="$name" '$1 == n { print $2 }' "$dir/con.tsv")"
  if [ -z "$want" ]; then
    printf '%-36s missing under the console\n' "$name"; status=1; continue
  fi
  if [ "$want" = "$hash" ]; then
    printf '%-36s same     %s\n' "$name" "$hash"; same=$((same + 1)); continue
  fi
  status=1
  # Smoke names a cart by its file name up to the first " (".
  cart="$(ls "$dir"/*.tgc | while read -r c; do
    b="$(basename "$c")"; [ "${b%% (*}" = "$name" ] && { echo "$c"; break; }; done)"
  pct="?"
  if [ -n "$cart" ]; then
    rm -f "$dir"/pens-*.bin
    pixels "$cart" 0 ""
    pixels "$cart" "$offset" "$here/$dir"
    if [ -s "$dir/pens-con.bin" ] && [ -s "$dir/pens-open.bin" ]; then
      d="$(cmp -l "$dir/pens-con.bin" "$dir/pens-open.bin" 2>/dev/null | wc -l)"
      pct="$(awk -v d="$d" 'BEGIN { printf "%.1f%%", 100 * d / 32000 }')"
    fi
  fi
  printf '%-36s differs  %s / %s  %6s of the screen\n' "$name" "$want" "$hash" "$pct"
done < "$dir/open.tsv"
printf '\n%d carts: %d the same, %d differ (console / ours)\n' "$n" "$same" "$((n - same))"
exit "$status"
