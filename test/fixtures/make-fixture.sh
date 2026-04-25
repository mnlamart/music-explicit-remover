#!/usr/bin/env bash
# Build a tiny ~1 second silent FLAC and seed it with arbitrary Vorbis tags.
#
# Usage:
#   make-fixture.sh <output.flac> [TAG=VALUE ...]
#
# Example:
#   make-fixture.sh /tmp/song.flac \
#     "TITLE=Foo [Explicit]" "ARTIST=Bar" "ALBUM=Baz [EXPLICIT]"

set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "usage: $0 <output.flac> [TAG=VALUE ...]" >&2
  exit 2
fi

out=$1
shift

mkdir -p "$(dirname "$out")"

ffmpeg -hide_banner -loglevel error -y \
  -f lavfi -i "anullsrc=channel_layout=mono:sample_rate=8000" \
  -t 0.2 \
  -c:a flac \
  "$out"

metaflac --remove-all-tags "$out"

for tag in "$@"; do
  metaflac --set-tag="$tag" "$out"
done
