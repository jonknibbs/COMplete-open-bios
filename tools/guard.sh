#!/usr/bin/env bash
# Fails if the repo tracks a file that could be a console dump or a cart image. CI runs it on
# every push and pull request; run it yourself before committing a binary.
#
#   bash tools/guard.sh
#
# Checks every tracked file (git ls-files), so staged files count once `git add` has run:
#   - no dump or cart extension (.bin .tgc .rom .gcr .img), even when added with `git add -f`;
#   - no binary file outside the allowlist below. Git decides what is binary. The console's
#     internal ROM is only 4 KiB, so size alone would miss it;
#   - an allowed binary may be at most 4 MiB.
# Text files may be any size: the spec and the recorded probes are large text.
#
# To allow a new kind of binary, add a pattern here and say why in the commit. The
# clean-room-auditor still looks at every binary added; this guard only catches mistakes.
set -eu
cd "$(dirname "$0")/.."

allowed=(
  'docs/images/*.png'   # screenshots of our own BIOS, and the social preview
  'docs/media/*.mp4'    # the video tour, recorded from our own BIOS
  'assets/voice.pcm'    # the start-up voice, synthesised for this project (THIRD-PARTY-NOTICES)
)
max=$((4 * 1024 * 1024))

fail=0
while IFS= read -r line; do
  # `git ls-files --eol` prints "i/<index eol> w/<worktree eol> attr/<attrs> <TAB>path";
  # i/-text means git sees the file as binary.
  info="${line%%$'\t'*}"
  path="${line#*$'\t'}"
  case "${path,,}" in   # lower-cased, so .BIN counts too
    *.bin|*.tgc|*.rom|*.gcr|*.img)
      echo "guard: $path: dump or cart image extension" >&2; fail=1; continue ;;
  esac
  case "$info" in
    i/-text*) ;;
    *) continue ;;
  esac
  ok=0
  for pat in "${allowed[@]}"; do
    # shellcheck disable=SC2053  # the pattern is meant to glob
    [[ "$path" == $pat ]] && { ok=1; break; }
  done
  if [ "$ok" = 0 ]; then
    echo "guard: $path: binary file outside the allowlist in tools/guard.sh" >&2; fail=1; continue
  fi
  if [ -f "$path" ] && [ "$(wc -c < "$path")" -gt "$max" ]; then
    echo "guard: $path: allowed binary over 4 MiB" >&2; fail=1
  fi
done < <(git ls-files --eol)

if [ "$fail" = 1 ]; then
  echo "guard: failed. No console dumps or cart images may be committed (CONTRIBUTING.md)." >&2
  exit 1
fi
echo "guard: ok"
