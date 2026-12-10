#!/usr/bin/env bash
# Runs the emulator's cart tests under the open BIOS (plan section 4).
#
#   tools/carts.sh smoke [gc-cli smoke args...]   every cart, under our images
#   tools/carts.sh check [gc-cli check args...]   the emulator's scenarios, under our images
#   tools/carts.sh run CART [gc-cli run args...]  one cart (a name fragment), under our images
#
# Builds the images, then makes out/roms-PID/ (one per run, so runs can overlap; removed at the
# end): our two images and links to the carts in the emulator's ROM folder (never the
# console's BIOS dumps). gc-cli finds BIOS images by size,
# so pointing --roms at that folder runs every cart under ours. Run from anywhere.
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
emu="$here/../Game.com Recomp/emulator"
roms="${GC_ROM_DIR:-$here/../Game.com Recomp/Roms}"
cd "$here"
cargo build --release -q -p obios
./target/release/obios build >/dev/null
dir="out/roms-$$"
rm -rf "$dir"
mkdir -p "$dir"
trap 'rm -rf "$here/$dir"' EXIT
cp out/bios/open-internal.bin out/bios/open-kernel.bin "$dir/"
for c in "$roms"/*.tgc; do
  ln "$c" "$dir/$(basename "$c")" 2>/dev/null || cp "$c" "$dir/"
done
cli() { bash "$emu/tools/agent-cli.sh" --roms "$here/$dir" "$@"; }
cmd="${1:-smoke}"
shift || true
case "$cmd" in
  smoke) cli smoke --all "$@" ;;
  check) cli check "$@" ;;
  run)
    name="$1"; shift
    cart="$(ls "$dir"/*.tgc | grep -i -- "$name" | head -1)"
    [ -n "$cart" ] || { echo "no cart matches $name" >&2; exit 1; }
    cli run --cart "$cart" "$@" ;;
  *) echo "usage: tools/carts.sh smoke|check|run ..." >&2; exit 2 ;;
esac
