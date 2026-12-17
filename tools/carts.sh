#!/usr/bin/env bash
# Runs the emulator's cart tests under the open BIOS (plan section 4).
#
#   tools/carts.sh smoke [--bless] [gc-cli smoke args...]
#                                                 every cart, under our images, against our
#                                                 baseline tests/smoke-open.tsv (--bless rewrites it)
#   tools/carts.sh check [gc-cli check args...]   the emulator's scenarios, under our images
#   tools/carts.sh scenarios [--bless|--console] [--release] [NAMES...]
#                                                 this repo's scenarios (tests/scenarios); its
#                                                 folders run at once, so --jobs N is per folder.
#                                                 --release adds release/ (the long runs kept for
#                                                 before a release)
#   tools/carts.sh run CART [gc-cli run args...]  one cart (a name fragment), under our images
#
#   INTERNAL_IMAGE=FILE tools/carts.sh ...        the same with FILE as the internal BIOS beside
#                                                 our kernel (docs/hardware-plan.md step 1); not
#                                                 with --bless, which writes our own baselines
#
# Builds the images (not with CARTS_BUILT=1, when the caller just has), then makes out/roms-PID/
# (one per run, so runs can overlap; removed at the end): our two images (or INTERNAL_IMAGE and our
# kernel) and links to the carts in the emulator's ROM folder (never the console's kernel dump).
# gc-cli finds BIOS images by size, so pointing --roms at that folder runs every cart under them.
# Run from anywhere.
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
if [ -n "${INTERNAL_IMAGE:-}" ]; then
  [ -f "$INTERNAL_IMAGE" ] || { echo "carts.sh: INTERNAL_IMAGE: no such file: $INTERNAL_IMAGE" >&2; exit 2; }
  INTERNAL_IMAGE="$(cd "$(dirname "$INTERNAL_IMAGE")" && pwd)/$(basename "$INTERNAL_IMAGE")"
  [ "$(wc -c <"$INTERNAL_IMAGE")" -eq 4096 ] || { echo "carts.sh: INTERNAL_IMAGE is not 4 KiB" >&2; exit 2; }
  for a in "$@"; do
    [ "$a" != "--bless" ] || { echo "carts.sh: --bless with INTERNAL_IMAGE would write our baselines from another internal BIOS" >&2; exit 2; }
  done
fi
emu="$here/../Game.com Recomp/emulator"
roms="${GC_ROM_DIR:-$here/../Game.com Recomp/Roms}"
cd "$here"
# CARTS_BUILT=1: the caller has just built the images (tools/test.sh, which runs two of these
# at once and must not have one rebuild the images while the other copies them).
if [ "${CARTS_BUILT:-0}" != 1 ]; then
  cargo build --release -q -p obios
  ./target/release/obios build >/dev/null
fi
dir="out/roms-$$"
rm -rf "$dir"
mkdir -p "$dir"
trap 'rm -rf "$here/$dir"' EXIT
# INTERNAL_IMAGE=FILE runs our kernel with that internal BIOS instead of ours: the pairing a console
# with only its kernel chip replaced would have (docs/hardware-plan.md, step 1). The file is run as
# a black box and copied only into this run's folder, which is removed at the end.
if [ -n "${INTERNAL_IMAGE:-}" ]; then
  cp "$INTERNAL_IMAGE" "$dir/internal.bin"
  cp out/bios/open-kernel.bin "$dir/"
else
  cp out/bios/open-internal.bin out/bios/open-kernel.bin "$dir/"
fi
for c in "$roms"/*.tgc; do
  ln "$c" "$dir/$(basename "$c")" 2>/dev/null || cp "$c" "$dir/"
done
# Test carts of our own (tests/homebrew/*.s), assembled with the studio's gcs into the same folder
# for the scenarios that name them (`cart = "textwin.tgc"`). Skipped if gcs has not been built,
# and for smoke, which runs the commercial carts only.
gcs="$here/../Game.com development tooling/target/release/gcs"
[ -x "$gcs" ] || gcs="$gcs.exe"
# A score beside them (tests/homebrew/NAME.txt) is compiled first to NAME.bin with obios music, in
# a build folder inside the run's, so the cart can .incbin it.
if [ -x "$gcs" ] && [ "${1:-smoke}" != smoke ]; then
  hb="$dir/homebrew"
  mkdir -p "$hb"
  cp tests/homebrew/* "$hb/"
  for score in "$hb"/*.txt; do
    [ -f "$score" ] && ./target/release/obios music "$score" -o "${score%.txt}.bin" >/dev/null
  done
  for src in "$hb"/*.s; do
    [ -f "$src" ] && "$gcs" asm "$src" -o "$dir/$(basename "$src" .s).tgc" >/dev/null
  done
fi
cli() { bash "$emu/tools/agent-cli.sh" --roms "$here/$dir" "$@"; }
cmd="${1:-smoke}"
shift || true
case "$cmd" in
  smoke)
    # Our own baseline, tests/smoke-open.tsv: gc-cli's --bless would write the emulator repo's
    # baseline (recorded under the console's BIOS), so --bless is handled here and never passed on.
    base="tests/smoke-open.tsv"
    bless=0
    args=()
    for a in "$@"; do
      if [ "$a" = "--bless" ]; then bless=1; else args+=("$a"); fi
    done
    raw="$(cli smoke --all "${args[@]}" 2>&1)" || true
    # gc-cli's rows: status distinct last hash name [ (was ...)]. Keep name, status, distinct and
    # hash, as gc-cli's own baseline does. Rows that do not parse (ERR ...) are kept whole.
    rows="$(printf '%s\n' "$raw" | awk '
      /^status / || /^wrote / || / carts \(/ || /^error:/ || /^baseline was recorded/ { next }
      $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/ && $4 ~ /^[0-9A-F]{8}$/ {
        name = $0; sub(/^ *[^ ]+ +[0-9]+ +[0-9]+ +[0-9A-F]+  /, "", name); sub(/  \(was .*$/, "", name)
        printf "%s\t%s\t%s\t%s\n", name, $1, $2, $4; next }
      NF { print "?\t" $0 }')"
    # The header names the arguments that change results (not --sheet, --cols, --jobs, --all).
    keep=()
    skip=0
    for a in "${args[@]}"; do
      if [ "$skip" = 1 ]; then skip=0; continue; fi
      case "$a" in
        --sheet|--cols|--jobs) skip=1 ;;
        --sheet=*|--cols=*|--jobs=*|--all) ;;
        *) keep+=("$a") ;;
      esac
    done
    head="# frames/press/tap: ${keep[*]:-default}"
    printf '%s\n' "$raw" | grep -E '^wrote ' || true
    if [ "$bless" = 1 ]; then
      mkdir -p tests
      printf '%s\n%s\n' "$head" "$rows" > "$base"
      echo "wrote $base ($(printf '%s\n' "$rows" | grep -c .) carts)"
    elif [ ! -f "$base" ]; then
      printf '%s\n' "$rows"
      echo "no $base yet: run tools/carts.sh smoke --bless" >&2
    elif [ "$(head -1 "$base" | tr -d '\r')" != "$head" ]; then
      printf '%s\n' "$rows"
      echo "baseline was recorded with other arguments ($(head -1 "$base" | tr -d '\r')); not compared" >&2
    else
      changed="$(diff <(tail -n +2 "$base" | tr -d '\r') <(printf '%s\n' "$rows") | grep -E '^[<>]' || true)"
      total="$(printf '%s\n' "$rows" | grep -c .)"
      if [ -z "$changed" ]; then
        echo "$total carts, all as in $base"
      else
        printf '%s\n' "$changed" | sed 's/^</was/; s/^>/now/'
        echo "$total carts; rows above differ from $base" >&2
        exit 1
      fi
    fi ;;
  check)
    # --bless would write checkpoint hashes into the emulator repo's scenarios.
    for a in "$@"; do
      if [ "$a" = "--bless" ]; then
        echo "carts.sh: check --bless would write the emulator repo's scenarios; not run" >&2
        exit 2
      fi
    done
    cli check --out "$here/out/check" "$@" ;;
  scenarios)
    # This repo's scenarios (tests/scenarios): carts/ runs under either BIOS (no hashes), open/
    # is the open BIOS's shell and apps (hashes). --bless writes only open/ (carts/ must keep no
    # hashes). --console runs carts/ under the console's BIOS instead (its own ROM folder).
    # release/ is like carts/ (no hashes) but holds the long runs kept for before a release: it
    # runs only with --release, or when one of its scenarios is named.
    console=0
    release=0
    args=()
    for a in "$@"; do
      case "$a" in
        --console) console=1 ;;
        --release) release=1 ;;
        *) args+=("$a") ;;
      esac
    done
    cargs=()
    for a in "${args[@]}"; do [ "$a" = "--bless" ] || cargs+=("$a"); done
    if [ "$console" = 1 ]; then
      bash "$emu/tools/agent-cli.sh" check --out "$here/out/check" --dir "$here/tests/scenarios/carts" "${cargs[@]}" || exit $?
      if [ "$release" = 1 ]; then
        bash "$emu/tools/agent-cli.sh" check --out "$here/out/check" --dir "$here/tests/scenarios/release" "${cargs[@]}"
      fi
    else
      # Every folder runs even if another fails; the exit status is 1 if any failed. Named
      # scenarios run in the folder that holds them (a folder with none named is skipped).
      rc=0
      val=0
      anynamed=0
      for x in "${args[@]}"; do
        if [ "$val" = 1 ]; then val=0; continue; fi
        case "$x" in
          --jobs|--out|--dir|-j) val=1 ;;
          -*) ;;
          *) anynamed=1
             [ -f "tests/scenarios/carts/$x.toml" ] || [ -f "tests/scenarios/open/$x.toml" ] \
               || [ -f "tests/scenarios/release/$x.toml" ] \
               || { echo "carts.sh: no scenario named $x" >&2; exit 2; } ;;
        esac
      done
      subs=(carts open)
      { [ "$release" = 1 ] || [ "$anynamed" = 1 ]; } && subs+=(release)
      # Ctrl-C stops the folders' runs before the EXIT trap removes the ROM folder.
      trap 'kill $(jobs -p) 2>/dev/null; wait; exit 130' INT TERM
      for sub in "${subs[@]}"; do
        a=()
        named=0
        found=0
        if [ "$sub" = open ]; then src=("${args[@]}"); else src=("${cargs[@]}"); fi
        val=0
        for x in "${src[@]}"; do
          if [ "$val" = 1 ]; then a+=("$x"); val=0; continue; fi
          case "$x" in
            --jobs|--out|--dir|-j) a+=("$x"); val=1 ;;
            -*) a+=("$x") ;;
            *) named=1; [ -f "tests/scenarios/$sub/$x.toml" ] && { a+=("$x"); found=1; } ;;
          esac
        done
        [ "$named" = 1 ] && [ "$found" = 0 ] && continue
        # The folders run at once (each output held back, then printed in folder order), so
        # open/ does not wait for carts/ to finish.
        { st=0; cli check --out "$here/out/check" --dir "$here/tests/scenarios/$sub" "${a[@]}" \
            >"$dir/check-$sub.txt" 2>&1 || st=$?; echo "$st" >"$dir/check-$sub.rc"; } &
      done
      wait
      for sub in "${subs[@]}"; do
        [ -f "$dir/check-$sub.txt" ] || continue
        cat "$dir/check-$sub.txt"
        [ "$(cat "$dir/check-$sub.rc" 2>/dev/null)" = 0 ] || { echo "carts.sh: $sub/ exited $(cat "$dir/check-$sub.rc" 2>/dev/null || echo 'without a status')" >&2; rc=1; }
      done
      exit "$rc"
    fi ;;
  run)
    name="$1"; shift
    cart="$(ls "$dir"/*.tgc | grep -i -- "$name" | head -1)"
    [ -n "$cart" ] || { echo "no cart matches $name" >&2; exit 1; }
    cli run --cart "$cart" "$@" ;;
  *) echo "usage: tools/carts.sh smoke|check|scenarios|run ..." >&2; exit 2 ;;
esac
