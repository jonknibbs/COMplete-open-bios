#!/usr/bin/env bash
# The overview video, docs/media/overview.mp4: one scripted run of the open BIOS (no cart) in
# the emulator through every screen and app, scaled up 4x with square pixels, with a caption bar
# under the screen naming what it shows, and its sound (the start-up voice, the menu music, the
# key clicks) as the emulator records it.
#
#   tools/video.sh
#
# Needs the built images (obios build; tools/test.sh builds them), the emulator next to this
# repo (as tools/carts.sh) and ffmpeg. Only our own BIOS's screens: no cart is ever loaded.
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
emu="$here/../Game.com Recomp/emulator"
tmp="target/scratch/video-$$"
mkdir -p "$tmp/roms" docs/media
trap 'rm -rf "$here/$tmp"' EXIT
cp out/bios/open-internal.bin out/bios/open-kernel.bin "$tmp/roms/"

FPS=60
O=180                   # the start-up intro: the menu is up by about frame 235
p() { local f="${1%%:*}"; echo "--press $((f + O)):${1#*:}"; }
tap() { echo "--tap $(($1 + O)):$2:$3:4"; }

# The tour, in frames after the intro's first O (60 a second): a press at 300 comes at O + 300.
input=(
  $(p 300:b:5) $(p 480:b:5)                                   # saved games, back
  $(p 540:c:5) $(p 600:down:4:20:4) $(p 740:b:5)              # settings, back
  $(p 800:d:5) $(p 900:a:5) $(p 1000:b:5)                     # test, battery RAM, back
  $(p 1080:menu:5)                                            # apps
  $(p 1140:a:5) $(p 1260:right:5)                             # high scores: carts, Mines
  $(p 1380:a:5) $(p 1560:b:5) $(p 1640:b:5)                   # online: dialling, cancel, back
  $(p 1700:down:5) $(p 1740:a:5) $(p 1800:a:5)                # Mines: the first dig
  $(p 1860:right:4:20:2) $(p 1920:b:5) $(p 1980:menu:5)       # a flag, then back
  $(p 2040:down:4:20:2) $(p 2100:a:5) $(p 2220:c:5) $(p 2340:menu:5)   # Terminal, keyboard
  $(p 2400:down:4:20:3) $(p 2480:a:5) $(p 2640:a:5) $(p 2780:menu:5)   # Clock, 12-hour
  $(p 2840:down:4:20:4) $(p 2940:a:5)                         # Calculator
  $(tap 3020 15 120) $(tap 3040 46 120) $(tap 3060 46 136) $(tap 3080 46 104)
  $(tap 3100 123 104) $(tap 3120 15 104) $(tap 3140 176 136)
  $(tap 3220 123 88) $(tap 3240 77 120) $(tap 3260 176 136)
  $(p 3380:menu:5)                                            # back to the apps
  $(p 3440:down:4:20:5) $(p 3580:a:5) $(p 3820:b:5)           # Board: dialling, hang up
  $(p 4000:b:5)                                               # back to the menu
  $(p 4060:c:5) $(p 4120:down:4:12:8) $(p 4240:a:5)           # settings, your name
  $(tap 4300 84 120) $(tap 4330 7 104) $(tap 4360 192 104) $(tap 4420 192 152)
  $(p 4480:b:5) $(p 4540:power:5) $(p 4720:power:5)           # off, and on: the greeting
)
FRAMES=$((5000 + O))

# Captions: start frame, end frame (counted as the tour's), text.
captions=(
  "-$O|60|Switched on: the start-up intro, with its voice"
  "60|300|The menu, with two cartridge slots, the clock and calm music"
  "300|540|Saved games: the ten records carts keep in battery memory"
  "540|800|Settings: date and time, your name, the intro and the music"
  "800|1080|Test screen: buttons, touch, battery memory, link port"
  "1080|1700|Apps: High scores, with online scores over a modem"
  "1700|2040|Mines: clear the field without hitting a mine"
  "2040|2400|Terminal: a text terminal for a modem on the link port"
  "2400|2840|Clock: big digits, the weekday and date, 24- or 12-hour"
  "2840|3440|Calculator: 12.5 x 4 = 50, then / 3 = 16.66666667"
  "3440|4000|Board: a bulletin board over a modem, read and post"
  "4000|4540|Your name: typed on the touch keyboard"
  "4540|5000|Power off and on: a greeting with your name"
)

bash "$emu/tools/agent-cli.sh" run --roms "$tmp/roms" --frames "$FRAMES" --modem \
  --record "$tmp/frames.rgba" --audio "$tmp/sound.wav" "${input[@]}" >/dev/null 2>&1

font="C\\:/Windows/Fonts/arial.ttf"
# Elsewhere, a system font's file (drawtext needs a path, not a family name). Captions only:
# no font here is ever part of the BIOS.
if [ ! -f "C:/Windows/Fonts/arial.ttf" ]; then
  font="$(fc-match -f '%{file}' 'DejaVu Sans' 2>/dev/null || true)"
  [ -n "$font" ] || { echo "video.sh: no caption font found (fc-match)" >&2; exit 1; }
fi
filters="scale=800:640:flags=neighbor,pad=800:720:0:0:color=0x1d2b1d"
for c in "${captions[@]}"; do
  IFS='|' read -r a b text <<<"$c"
  [ -n "$text" ] || continue
  a=$((a + O)); b=$((b + O))
  ta=$(awk -v f="$a" -v r="$FPS" 'BEGIN { printf "%.3f", f / r }')
  tb=$(awk -v f="$b" -v r="$FPS" 'BEGIN { printf "%.3f", f / r }')
  esc="${text//:/\\:}"
  esc="${esc//\'/}"
  filters="$filters,drawtext=fontfile='$font':text='$esc':fontcolor=0xe8f0c8:fontsize=26:x=(w-text_w)/2:y=665:enable='gte(t,$ta)*lt(t,$tb)'"
done
ffmpeg -loglevel error -y -f rawvideo -pix_fmt rgba -s 200x160 -framerate "$FPS" -i "$tmp/frames.rgba" \
  -i "$tmp/sound.wav" -vf "$filters" -c:v libx264 -pix_fmt yuv420p -crf 20 -preset slow \
  -c:a aac -b:a 96k -shortest -movflags +faststart \
  docs/media/overview.mp4
ls -l docs/media/overview.mp4
