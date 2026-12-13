#!/usr/bin/env bash
# Makes the read-only assets disk: squashfs, by default zstd level 19
# with 256 KiB blocks, from the tree of scripts/guest/disktar.py (BIN_DIR at the root,
# GUEST_TAR under guest/), owners root, times 0, and -reproducible (sqfstar
# writes blocks from several threads; without it two packs differ), so a rebuild from the
# same inputs is the same bytes (the release pins its SHA-256). The guest
# kernel (Alpine's linux-virt 6.18 and our 16 KiB build) has
# CONFIG_SQUASHFS=m with CONFIG_SQUASHFS_ZSTD (docs/ref/footprint-decisions.md A1).
#
# sqfstar otherwise budgets 25% of host RAM for caches, plus a zstd
# workspace per processor. Keep two compression workers by default.
# SQFSTAR_PROCESSORS overrides the worker count.
# usage: mksqfs.sh OUT_IMG BIN_DIR [GUEST_TAR | --entries NAME ...]
# Needs python3 and sqfstar (squashfs-tools 4.6+: brew install squashfs;
# apt-get install squashfs-tools); $SQFSTAR overrides it. Role images
# also need unsquashfs to check their contents before installation.
set -euo pipefail
[ $# = 2 ] || [ $# = 3 ] || [ "${3:-}" = --entries ] || { sed -n 's/^# usage: //p' "$0"; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
img=$1 bin=$2; shift 2
SQFSTAR=${SQFSTAR:-$(command -v sqfstar || echo /opt/homebrew/bin/sqfstar)}
[ -x "$SQFSTAR" ] || { echo "mksqfs.sh: need sqfstar (squashfs-tools 4.6+: brew install squashfs, or apt-get install squashfs-tools)" >&2; exit 1; }
# Only the role sets use --entries. Leave the common boot disk on zstd.
compression=zstd
if [ "${1:-}" = --entries ]; then compression=${VK8S_ROLE_COMPRESSION:-zstd}; fi
case "$compression" in
  zstd) codec=(-comp zstd -Xcompression-level 19 -b 262144) ;;
  xz-64k|xz|xz-1m)
    case ${ARCH:-$(uname -m)} in
      arm64|aarch64) bcj=arm64 ;;
      amd64|x86_64) bcj=x86 ;;
      *) echo "mksqfs.sh: unknown target architecture for XZ" >&2; exit 2 ;;
    esac
    case "$compression" in
      xz-64k) block=65536 ;;
      xz) block=262144 ;;
      xz-1m) block=1048576 ;;
    esac
    codec=(-comp xz -Xbcj "$bcj" -b "$block")
    ;;
  *) echo "mksqfs.sh: VK8S_ROLE_COMPRESSION must be zstd, xz-64k, xz or xz-1m" >&2; exit 2 ;;
esac
# sqfstar 4.7.5 produced unreadable kubectl blocks with fragment packing
# under both codecs. Keep role tails with each file. The base image has
# many small files and retains its original layout and cache budget.
cache=32M
if [ "${1:-}" = --entries ]; then
  codec+=(-no-fragments)
  cache=8M
  # The 1 MiB block mode requires at least 16 MiB in sqfstar.
  if [ "$compression" = xz-1m ]; then cache=16M; fi
fi
rm -f "$img"
python3 "$here/disktar.py" - "$bin" "$@" |
  "$SQFSTAR" -processors "${SQFSTAR_PROCESSORS:-2}" -mem "$cache" -reproducible "${codec[@]}" -mkfs-time 0 -root-time 0 -root-mode 0755 -root-uid 0 -root-gid 0 -all-root -no-xattrs "$img" >/dev/null

# On APFS, sqfstar can leave speculative allocations beyond EOF even
# after close. Cloning releases them on the source inode. Use clonefile
# directly so unsupported volumes never fall back to copying the image.
if [[ $OSTYPE == darwin* ]]; then
  python3 - "$img" <<'PY'
import os
import sys
import tempfile

image = sys.argv[1]
info = os.stat(image)
if info.st_blocks * 512 > info.st_size:
    try:
        import ctypes
        with tempfile.TemporaryDirectory(dir=os.path.dirname(image) or ".") as tmp:
            ctypes.CDLL(None).clonefile(os.fsencode(image), os.fsencode(tmp + "/clone"), 0)
    except (AttributeError, ImportError, OSError):
        pass  # Optional space saving. The completed image is already valid.
PY
fi

# Check the decoded bytes before mksets.sh installs any role.
if [ "${1:-}" = --entries ]; then
  shift
  python3 "$here/verify-role.py" "$img" "$bin" "$@"
fi
