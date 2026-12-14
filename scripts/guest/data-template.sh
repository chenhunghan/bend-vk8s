#!/usr/bin/env bash
# Create a blank data disk. Refuse to overwrite any existing disk.
set -euo pipefail
out=${1:?usage: data-template.sh NEW_IMAGE}
mkfs=$(command -v mkfs.ext4 || echo /opt/homebrew/opt/e2fsprogs/sbin/mkfs.ext4)
work=$(mktemp -d "$(dirname "$out")/.data.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
# Only a newly created sparse file is known to read as zero everywhere.
# Mark its inode tables initialized so each VM needn't zero them again.
# Probe in dry-run mode because older e2fsprogs lacks this option.
init=lazy_itable_init=1,lazy_journal_init=1
: > "$work/probe"
if "$mkfs" -n -q -F -b 4096 -E assume_storage_prezeroed=1 "$work/probe" 16G >/dev/null 2>&1; then
  init=assume_storage_prezeroed=1
fi
# resize is a block count. Reserve group descriptors for growth to
# 64 GiB (4x the initial disk) instead of the full ext4 default.
# The circular journal can occupy its full size on the host over time.
"$mkfs" -q -F -b 4096 -L vk8s-data -J size=32 \
  -E "$init,resize=16777216" "$work/data.img" 16G
ln "$work/data.img" "$out"
