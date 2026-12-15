#!/usr/bin/env bash
# Pack the stock arm64 CoreDNS executable layer once, at release time.
# Never extract as the build user. Its file capability must survive on
# hosts where security.capability cannot be set (including macOS).
set -euo pipefail
archive=$1
dest=$2
blob=0f16a80168755f82fa2c2dd16febb5f7df078271c165e8f5ac6d5ce113e97de4
diff=d57ab43be2c98934f2fa548b6be4ea1d06d9b87d6c9c17a0a6550800475aaa6f
# unsquashfs -pf of the ordinary vk8s layer, including the root, mtime,
# mode, ownership, security.capability and the complete executable.
decoded=f46d1e3a1c041c7af4ea4495d3b6f83d5e3562e9cba3c10b03bf73976ceb3bd0
hash() {
  if command -v sha256sum >/dev/null; then sha256sum; else shasum -a 256; fi | awk '{print $1}'
}
verify() {
  if [ "$(hash)" != "$1" ]; then echo "CoreDNS $2 digest mismatch" >&2; exit 1; fi
}
verify_image() {
  "${UNSQUASHFS:-unsquashfs}" -no-progress -processors 1 -pf /dev/stdout "$1" |
    verify "$decoded" filesystem
}
if [ "$archive" = --verify ]; then
  verify_image "$dest"
  exit 0
fi
tmp=$(mktemp -d "$dest.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
# Prefer the local image export. A normal release build need not
# provision a VM or preload the other add-ons to get this one blob.
download() {
  local token
  token=$(curl -fsS --max-time 15 \
    'https://auth.docker.io/token?service=registry.docker.io&scope=repository:coredns/coredns:pull' |
    python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])') || return 1
  curl -fsSL --max-time 90 --proto '=https' -H "Authorization: Bearer $token" \
    "https://registry-1.docker.io/v2/coredns/coredns/blobs/sha256:$blob" -o "$tmp/blob"
}
if [ -f "$archive" ]; then
  tar -xOf "$archive" "blobs/sha256/$blob" > "$tmp/blob"
elif ! download; then
  echo "CoreDNS layer unavailable at build time, keeping ordinary OCI pulls" >&2
  exit 0
fi
verify "$blob" blob < "$tmp/blob"
gzip -dc "$tmp/blob" > "$tmp/layer"
verify "$diff" diffID < "$tmp/layer"
"${SQFSTAR:-sqfstar}" -comp xz -Xbcj arm64 -b 1048576 -no-fragments -processors 1 \
  -mkfs-time 0 -root-time 0 -root-uid 0 -root-gid 0 -root-mode 755 -no-progress \
  "$tmp/dns-layer.img" < "$tmp/layer"
verify_image "$tmp/dns-layer.img"
mv -f "$tmp/dns-layer.img" "$dest"
