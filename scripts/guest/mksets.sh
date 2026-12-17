#!/usr/bin/env bash
# Makes one read-only disk per role set (docs/ref/footprint-decisions.md
# D1) from ASSETS_BIN as scripts/guest/sets.txt lists the sets:
# OUT_DIR/<set>.img, squashfs (zstd by default) by mksqfs.sh, so a rebuild from the
# same inputs is the same bytes. A set none of whose entries ASSETS_BIN
# holds (images, before scripts/guest/images.sh ran) is skipped, and its
# old image removed. Every entry of ASSETS_BIN must be in exactly one set,
# so a new asset cannot go missing from every VM.
#
# VK8S_ROLE_COMPRESSION=xz-64k, xz or xz-1m uses the target BCJ filter and
# requires matching sqfstar and unsquashfs support.
# usage: mksets.sh ASSETS_BIN OUT_DIR [KUBERNETES_VERSION]
# build.sh supplies the version and ARCH. Without a version, pack the
# provided binaries verbatim (also used for offline packaging checks).
# Versioned builds also need Bend and a host C compiler.
# Needs python3, sqfstar and unsquashfs (squashfs-tools 4.6+).
set -euo pipefail
[ $# = 2 ] || [ $# = 3 ] || { sed -n 's/^# usage: //p' "$0"; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
a=$1 out=$2 version=${3:-}
sets=$here/sets.txt
mkdir -p "$out"
w=$(mktemp -d "$out/.sets.XXXXXXXX")
trap 'rm -rf "$w"' EXIT
for e in $(cd "$a" && ls); do
  n=$(awk -v e="$e" '!/^#/ { for (i = 2; i <= NF; i++) if ($i == e) c++ } END { print c + 0 }' "$sets")
  [ "$n" = 1 ] || { echo "mksets.sh: $a/$e is in $n sets of $sets (want 1)" >&2; exit 1; }
done
awk '!/^#/ && NF' "$sets" > "$w/sets"
if [ -n "$version" ]; then
  # Both roles can share the source archive, compiler and temporary Go cache.
  bend "$here/../../host/multicall.bend" -o "$w/multicall"
  # Resolve the source staging helper from the checkout even when the
  # packer was invoked from another directory with relative paths.
  inputs=$(cd "$a" && pwd)
  dest=$(cd "$out" && pwd)
  build=$(cd "$w" && pwd)
  (cd "$here/../.." && "$build/multicall" guest "$version" "${ARCH:?}" "$inputs" "$dest/.kube-cache" "$build/multi.noindex")
fi
while read -r s files <&3; do
  # Stream the selected files from the original tree directly to sqfstar.
  set --
  for f in $files; do
    if [ -e "$a/$f" ]; then set -- "$@" "$f"; fi
  done
  if [ "$#" = 0 ]; then
    echo "set $s: none of its entries in $a; skipped"
    continue
  fi
  src=$a
  if [ -d "$w/multi.noindex/bin/$s" ]; then
    src=$w/multi.noindex/bin/$s
    # Preserve the command links and stage the rest without modifying
    # the release inputs. Prefer clones on APFS and reflinks on Linux.
    for f in "$@"; do
      [ ! -e "$src/$f" ] && [ ! -L "$src/$f" ] || continue
      if [[ $OSTYPE == darwin* ]]; then
        cp -RPc "$a/$f" "$src/" 2>/dev/null || cp -RP "$a/$f" "$src/"
      else
        cp -RP --reflink=auto "$a/$f" "$src/"
      fi
    done
    if [ "$s" = control-plane ] && [ -f "$src/vk8s-paired-v1" ]; then
      set -- "$@" vk8s-paired-v1
    fi
    if [ "$s" = node ] && [ -f "$src/vk8s-dns-v1" ]; then
      set -- "$@" vk8s-dns-v1
    fi
  fi
  "$here/mksqfs.sh" "$w/$s.img" "$src" --entries "$@"
  kib=$(cd "$src" && du -sk -- "$@" | awk '{sum += $1} END {print sum}')
  echo "set $s: $kib KiB in $(( $(wc -c < "$w/$s.img") / 1024 )) KiB of squashfs"
done 3< "$w/sets"

# Only replace installed images after all sets build and pass their checks.
while read -r s files <&3; do
  if [ -f "$w/$s.img" ]; then
    mv -f "$w/$s.img" "$out/$s.img"
  else
    rm -f "$out/$s.img"
  fi
done 3< "$w/sets"
