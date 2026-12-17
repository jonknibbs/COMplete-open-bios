#!/usr/bin/env bash
# Builds a release of the open BIOS: the two images, their checksums, the licence (MIT asks
# that its notice go with every copy) and THIRD-PARTY-NOTICES (CMU's notices for the start-up
# voice, which its licences ask to go with it), in out/release/.
#
#   tools/release.sh TAG             build and check only (TAG like v1.0.0)
#   tools/release.sh TAG --publish   then tag HEAD as TAG, push the tag and publish a GitHub
#                                    release with the files and docs/release-notes.md (needs gh,
#                                    signed in; HEAD must be on origin/main)
#
# Checks first: a clean working tree (no untracked files in the source either), the images'
# sizes, and that a second build gives the same bytes (the release is reproducible from the
# tagged source). Run the release test round (tools/test.sh --release) before publishing; this script
# does not run it.
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"

tag="${1:-}"
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: tools/release.sh vX.Y.Z [--publish]" >&2; exit 2; }
publish=0
[ "${2:-}" = "--publish" ] && publish=1

if [ -n "$(git status --porcelain --untracked-files=no)" ] ||
   [ -n "$(git status --porcelain -- bios assets crates Cargo.toml Cargo.lock)" ]; then
  echo "the working tree has changes or untracked source files: commit them first" >&2
  exit 1
fi

if [ "$publish" = 1 ]; then
  command -v gh >/dev/null || { echo "gh is not installed" >&2; exit 1; }
  gh auth status >/dev/null 2>&1 || { echo "gh is not signed in (gh auth login)" >&2; exit 1; }
  if git rev-parse -q --verify "refs/tags/$tag" >/dev/null || [ -n "$(git ls-remote --tags origin "$tag")" ]; then
    echo "tag $tag already exists" >&2
    exit 1
  fi
  git fetch -q origin main
  git merge-base --is-ancestor HEAD origin/main || { echo "HEAD is not on origin/main: push it first" >&2; exit 1; }
fi

build() { cargo run --release --locked -q -p obios -- build >/dev/null; }
build
out="out/release"
rm -rf "$out"
mkdir -p "$out"
cp out/bios/open-internal.bin out/bios/open-kernel.bin LICENSE THIRD-PARTY-NOTICES "$out/"

size() { wc -c < "$1" | tr -d ' '; }
[ "$(size "$out/open-internal.bin")" = 4096 ] || { echo "open-internal.bin is not 4 KiB" >&2; exit 1; }
[ "$(size "$out/open-kernel.bin")" = 262144 ] || { echo "open-kernel.bin is not 256 KiB" >&2; exit 1; }

build
for f in open-internal.bin open-kernel.bin; do
  cmp -s "out/bios/$f" "$out/$f" || { echo "$f differs between two builds" >&2; exit 1; }
done

if command -v sha256sum >/dev/null; then sha=(sha256sum); else sha=(shasum -a 256); fi
(cd "$out" && "${sha[@]}" open-internal.bin open-kernel.bin > SHA256SUMS)
commit="$(git rev-parse --short HEAD)"
echo "release $tag from $commit, in $out:"
cat "$out/SHA256SUMS"

[ "$publish" = 1 ] || exit 0

git tag -a "$tag" -m "COMplete open BIOS $tag"
git push origin "$tag"
gh release create "$tag" "$out/open-internal.bin" "$out/open-kernel.bin" "$out/SHA256SUMS" "$out/LICENSE" \
  "$out/THIRD-PARTY-NOTICES" \
  --title "COMplete open BIOS $tag" --notes-file docs/release-notes.md
