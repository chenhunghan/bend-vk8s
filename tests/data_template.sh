#!/usr/bin/env bash
# Offline ext4 checks on a sparse file. No VM, mounts or root required.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:/opt/homebrew/opt/e2fsprogs/sbin:/usr/sbin"
export LC_ALL=C
build="$PWD/scripts/guest/data-template.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
work=$PWD
disk=data.img
"$build" "$disk"
dumpe2fs -h "$disk" >header 2>/dev/null
field() { awk -F ': *' -v field="$1" '$1 == field { print $2 }' header; }
[ "$(field 'Filesystem volume name')" = vk8s-data ]
[ "$(field 'Block count')" = 4194304 ]
[ "$(field 'Block size')" = 4096 ]
[ "$(field 'Reserved GDT blocks')" -gt 0 ]
[ "$(field 'Reserved GDT blocks')" -le 16 ]
for feature in has_journal extent resize_inode; do
  grep -qw "$feature" <<<"$(field 'Filesystem features')"
done
printf 'vk8s disk fixture\n' >fixture
debugfs -w -R "write fixture /probe" "$disk" 2>debug.log < /dev/null
debugfs -R 'cat /probe' "$disk" 2>>debug.log | cmp fixture -
if "$build" "$disk" 2>/dev/null; then
  echo "FAIL replaced a populated disk"
  exit 1
fi
e2fsck -fn "$disk"
echo "PASS sparse ext4 template with bounded group descriptor reservation"
