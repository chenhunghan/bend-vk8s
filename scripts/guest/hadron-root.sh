#!/usr/bin/env bash
# Fetch the ARM64 Cloud v0.6.3 layer and supplemental tools. The packer
# verifies the compressed bytes again before reading any archive members.
set -euo pipefail
cd "$(dirname "$0")/../.."
. scripts/guest/pins.sh
dest=${1:?usage: hadron-root.sh OUTPUT_TAR}
cache=out/build/hadron-arm64
mkdir -p "$cache"
work=$(mktemp -d "$cache/.fetch.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
python3 scripts/guest/hadron-userspace.py --pins >"$work/pins"
while read -r name digest repo; do
  file="$cache/$name"
  if [ -f "$file" ] && pin_ok "$digest" "$file"; then continue; fi
  if [ "$repo" = cloud ]; then
    image=kairos-io/hadron-cloud
    token=$(curl -fsSL --retry 3 "https://ghcr.io/token?service=ghcr.io&scope=repository:$image:pull" |
      python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])')
    curl -fsSL --retry 3 -H "Authorization: Bearer $token" \
      "https://ghcr.io/v2/$image/blobs/sha256:$digest" -o "$work/$name"
    pin_ok "$digest" "$work/$name" || { echo "Hadron layer checksum mismatch" >&2; exit 1; }
  else
    pin_get "https://dl-cdn.alpinelinux.org/alpine/$ALPINE_BRANCH/$repo/aarch64/$name" \
      "$work/$name" "$digest" "$INPUTS_MIRROR/aarch64-$name"
  fi
  mv "$work/$name" "$file"
done <"$work/pins"
python3 scripts/guest/hadron-userspace.py "$cache" "$work/root.tar"
mv "$work/root.tar" "$dest"
