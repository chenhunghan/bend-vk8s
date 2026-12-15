#!/usr/bin/env bash
# Darwin ARM64 with APFS. Only the newly formatted scratch image is writable.
set -euo pipefail
[ "$#" = 2 ] || { echo "usage: $0 VK8S UNPACKED_ASSETS" >&2; exit 2; }
bin=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
assets=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."
export PATH="$PATH:/opt/homebrew/opt/e2fsprogs/sbin"
work=$(mktemp -d)
pid=
cleanup() {
  if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true; fi
  rm -rf "$work"
}
trap cleanup EXIT
scripts/guest/data-template.sh "$work/data.img"
bend tests/journal_trim.bend -o "$work/trim.c"
zig cc -target aarch64-linux-musl -Oz -w -s -static -o "$work/trim" "$work/trim.c" -lm
cp tests/journal/check "$work/"
(
  cd "$work"
  chmod +x check
  cat "$assets/vk8s.cpio" >mini.cpio
  printf 'check\ntrim\n' | cpio -o -H newc >>mini.cpio
)
before= after=
for boot in 1 2; do
  log=$work/$boot.log
  "$bin" vmm --kernel "$assets/Image" --initrd "$work/mini.cpio" \
    --disk "$assets/base.img:ro:nocache,$work/data.img" --mem 256 --cpus 1 \
    --cmdline 'console=ttyAMA0 rdinit=/check quiet panic=1' \
    --console-log "$log,max=1M" </dev/null &
  pid=$!
  for i in {1..300}; do
    kill -0 "$pid" 2>/dev/null || break
    if [ "$boot" = 1 ] && [ -f "$log" ]; then
      case $(tail -1 "$log") in
        FILLED*) before=$(du -k "$work/data.img" | cut -f1) ;;
        CHECKPOINTED*) after=$(du -k "$work/data.img" | cut -f1) ;;
      esac
    fi
    sleep .1
  done
  if kill -0 "$pid" 2>/dev/null; then echo "boot timed out" >&2; exit 1; fi
  wait "$pid"
  pid=
  cat "$log"
  grep -q '^PASS' "$log"
  e2fsck -fn "$work/data.img"
done
grep -q '^RESTARTED' "$work/2.log"
test "$before" -gt "$after"
echo "PASS allocated KiB fell from $before to $after and all writes survived restart"
