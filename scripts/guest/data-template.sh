#!/usr/bin/env bash
# Create a blank data disk. Refuse to overwrite any existing disk.
set -euo pipefail
out=${1:?usage: data-template.sh NEW_IMAGE}
mkfs=$(command -v mkfs.ext4 || echo /opt/homebrew/opt/e2fsprogs/sbin/mkfs.ext4)
work=$(mktemp -d "$(dirname "$out")/.data.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
# resize is a block count. Reserve group descriptors for growth to
# 64 GiB (4x the initial disk) instead of the full ext4 default.
"$mkfs" -q -F -b 4096 -L vk8s-data \
  -E lazy_itable_init=1,lazy_journal_init=1,resize=16777216 "$work/data.img" 16G
ln "$work/data.img" "$out"
