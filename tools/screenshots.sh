#!/usr/bin/env bash
# The screenshots in docs/guide.md: each one a scripted run of the open BIOS (no cart) in the
# emulator, its last frame scaled up 3x with square pixels, written to docs/images/NAME.png.
#
#   tools/screenshots.sh [NAME...]     all of them, or the ones named
#
# Needs the built images (obios build; tools/test.sh builds them), the emulator next to this
# repo (as tools/carts.sh) and ffmpeg. Only our own BIOS's screens: no cart is ever loaded.
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
emu="$here/../Game.com Recomp/emulator"
out="docs/images"
tmp="target/scratch/shots-$$"
mkdir -p "$out" "$tmp/roms"
trap 'rm -rf "$here/$tmp"' EXIT
cp out/bios/open-internal.bin out/bios/open-kernel.bin "$tmp/roms/"
want=("$@")

# shot NAME FRAMES [gc-cli run args...]
shot() {
  local name="$1" frames="$2"; shift 2
  if [ ${#want[@]} -gt 0 ]; then
    local w hit=0; for w in "${want[@]}"; do [ "$w" = "$name" ] && hit=1; done
    [ "$hit" = 1 ] || return 0
  fi
  bash "$emu/tools/agent-cli.sh" run --roms "$tmp/roms" --frames "$frames" \
    --screenshot "$tmp/$name.png" "$@" >/dev/null 2>&1
  ffmpeg -loglevel error -y -i "$tmp/$name.png" -vf scale=iw*3:ih*3:flags=neighbor "$out/$name.png"
  echo "$out/$name.png"
}

# Touch a point: tap FRAME X Y
tap() { echo "--tap $1:$2:$3:4"; }

# The name editor's keys (bios/menu.s, nm_keys): S, A, M, then OK.
name_keys="$(tap 700 84 120) $(tap 730 7 104) $(tap 760 192 104)"
name_open="--press 300:c:5 --press 400:down:4:20:8 --press 600:a:5 $name_keys"

shot menu            300
shot saves           400 --press 300:b:5
shot settings        400 --press 300:c:5
shot name-editor     800 $name_open
shot intro           180
shot greeting       1320 $name_open $(tap 800 192 152) --press 900:b:5 --press 1000:power:5 --press 1200:power:5
shot test            400 --press 300:d:5
shot test-battery    500 --press 300:d:5 --press 400:a:5
shot apps            400 --press 300:menu:5
shot high-scores     500 --press 300:menu:5 --press 400:a:5
shot high-mines      600 --press 300:menu:5 --press 400:a:5 --press 500:right:5
shot online-dial     700 --modem --press 300:menu:5 --press 400:a:5 --press 500:a:5
shot online-none    1600 --modem --press 300:menu:5 --press 400:a:5 --press 500:a:5
shot mines           700 --press 300:menu:5 --press 400:down:5 --press 500:a:5 --press 600:a:5
shot terminal        600 --press 300:menu:5 --press 400:down:4:20:2 --press 500:a:5
shot terminal-keys   700 --press 300:menu:5 --press 400:down:4:20:2 --press 500:a:5 --press 600:c:5
shot clock           700 --press 300:menu:5 --press 400:down:4:20:3 --press 500:a:5
shot clock-12        800 --press 300:menu:5 --press 400:down:4:20:3 --press 500:a:5 --press 700:a:5
shot calculator      900 --press 300:menu:5 --press 400:down:4:20:4 --press 500:a:5 \
                         $(tap 600 15 120) $(tap 620 46 120) $(tap 640 46 136) $(tap 660 46 104) \
                         $(tap 680 123 104) $(tap 700 15 104) $(tap 720 176 136) $(tap 780 123 88) \
                         $(tap 800 77 120) $(tap 820 176 136)
shot board-none     1600 --modem --press 300:menu:5 --press 400:down:4:20:5 --press 520:a:5

# The Board's list and its compose screen need our service behind the modem, not the emulator's
# mock one: crates/online plays the run and writes them (target/release/online, cargo build -p online).
if [ ${#want[@]} -eq 0 ] || printf '%s\n' "${want[@]}" | grep -qx 'board-list\|board-post'; then
  mkdir -p "$tmp/board"
  ./target/release/online shots "$tmp/board" >/dev/null
  for name in board-list board-post; do
    ffmpeg -loglevel error -y -i "$tmp/board/$name.png" -vf scale=iw*3:ih*3:flags=neighbor "$out/$name.png"
    echo "$out/$name.png"
  done
fi
