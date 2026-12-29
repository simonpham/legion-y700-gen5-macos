#!/bin/bash
# tools/nm-tag.sh THEIR_TAG PATCH_FOLDER: the Metal driver's build tag, 12 hex digits: theirs and those of our patches that change the shader compiler.
# tools/nm-tag.sh --test: whether a changed compiler patch changes it, and another patch does not.
set -eu
tag() {
  local p files=()
  for p in "$2"/*.patch; do grep -qE '^\+\+\+ b/(cpp/(air-to-nir|compiler-shim)|patches)/' "$p" 2>/dev/null && files+=("$p"); done
  { echo "$1"; [ ${#files[@]} = 0 ] || cat "${files[@]}"; } | shasum -a 256 | cut -c1-12
}
if [ "${1:-}" = --test ]; then
  d=$(mktemp -d "${TMPDIR:-/tmp}/nm-tag.XXXXXX"); trap 'rm -r "$d"' EXIT; bad=0
  is() { if [ "$2" "$3" "$4" ]; then echo "ok   $1"; else echo "BAD  $1"; bad=1; fi; }
  none=$(tag 0123456789ab "$d")
  printf -- '--- a/objc/x.mm\n+++ b/objc/x.mm\n+1\n' > "$d/1.patch"; other=$(tag 0123456789ab "$d")
  printf -- '--- a/cpp/air-to-nir/src/x.cpp\n+++ b/cpp/air-to-nir/src/x.cpp\n+1\n' > "$d/2.patch"; compiler=$(tag 0123456789ab "$d")
  printf -- '--- a/cpp/air-to-nir/src/x.cpp\n+++ b/cpp/air-to-nir/src/x.cpp\n+2\n' > "$d/2.patch"; changed=$(tag 0123456789ab "$d")
  is "12 hex digits" "$(echo "$none" | grep -cE '^[0-9a-f]{12}$')" = 1
  is "a patch beside the compiler changes nothing" "$none" = "$other"
  is "a compiler patch changes it" "$other" != "$compiler"
  is "another content too" "$compiler" != "$changed"
  is "their tag too" "$changed" != "$(tag ba9876543210 "$d")"
  exit $bad
fi
tag "$1" "$2"
