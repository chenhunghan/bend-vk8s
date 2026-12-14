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
debugfs -R 'stat <8>' "$disk" 2>debug.log | grep -E 'Size: +33554432$'
# The unused tail of each initialized inode table must read as zero.
: > probe
if mkfs.ext4 -n -q -F -b 4096 -E assume_storage_prezeroed=1 probe 16G >/dev/null 2>&1; then
  dumpe2fs "$disk" >groups 2>/dev/null
  python3 - "$disk" "$(field 'Inodes per group')" "$(field 'Inode size')" "$(field 'Inode count')" <<'PY'
import re
import sys
from pathlib import Path

groups = re.split(r"^Group \d+: ", Path("groups").read_text(), flags=re.M)[1:]
per_group, size, count = map(int, sys.argv[2:])
assert len(groups) * per_group == count > 0
with open(sys.argv[1], "rb") as image:
    for i, group in enumerate(groups):
        assert "ITABLE_ZEROED" in group.splitlines()[0], i
        start = int(re.search(r"Inode table at (\d+)", group)[1]) * 4096
        unused = int(re.search(r"(\d+) unused inodes", group)[1])
        assert 0 < unused <= per_group
        image.seek(start + (per_group - unused) * size)
        assert image.read(unused * size) == bytes(unused * size), i
PY
fi
# Simulate a formatter without the prezeroed option. Still create and
# check a real filesystem using the installed formatter.
REAL_MKFS=$(command -v mkfs.ext4)
export REAL_MKFS
mkdir legacy
cat > legacy/mkfs.ext4 <<'SH'
#!/usr/bin/env bash
case "$*" in
  *assume_storage_prezeroed*) exit 1 ;;
  *lazy_itable_init=1,lazy_journal_init=1*) exec "$REAL_MKFS" "$@" ;;
  *) exit 2 ;;
esac
SH
chmod +x legacy/mkfs.ext4
PATH="$work/legacy:$PATH" "$build" legacy.img
e2fsck -fn legacy.img
printf 'vk8s disk fixture\n' >fixture
debugfs -w -R "write fixture /probe" "$disk" 2>debug.log < /dev/null
debugfs -R 'cat /probe' "$disk" 2>>debug.log | cmp fixture -
if "$build" "$disk" 2>/dev/null; then
  echo "FAIL replaced a populated disk"
  exit 1
fi
e2fsck -fn "$disk"
echo "PASS sparse ext4 template with bounded group descriptor reservation"
