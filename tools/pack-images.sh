#!/bin/bash
# tools/pack-images.sh IMAGE...   IMAGE.zst instead of IMAGE: only one whose bytes are those of SHA256SUMS before and after unpacking
cd "$(dirname "$0")/../images" || exit 1
list() {  # the sums say what lies there; PACKED-CONTENT what is inside, for slot-a.sh
  grep "  $1\$" SHA256SUMS >> PACKED-CONTENT && grep -v "  $1\$" SHA256SUMS > SHA256SUMS.new && shasum -a 256 "$1.zst" >> SHA256SUMS.new && mv SHA256SUMS.new SHA256SUMS
}
for f in "$@"; do
  want=$(awk -v n="$f" '$2==n{print $1}' SHA256SUMS | tail -1)
  [ -n "$want" ] || { echo "$f: not in SHA256SUMS, left alone"; continue; }
  [ "$(shasum -a 256 "$f" | cut -c1-64)" = "$want" ] || { echo "$f: OTHER CONTENT, left alone"; continue; }
  zstd -T4 -9 -q -k "$f" -o "$f.zst" && [ "$(zstd -q -dc "$f.zst" | shasum -a 256 | cut -c1-64)" = "$want" ] && touch -r "$f" "$f.zst" && list "$f" && rm "$f" && echo "$f packed" || { rm -f "$f.zst"; echo "$f: left alone"; }
done
