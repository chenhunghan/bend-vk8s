#!/usr/bin/env bash
# Builds the vk8s host binary (host/vk8s.bend) for Linux, the recipe of
# docs/ref/explore-linux-hosts.md D1 b: Bend emits C, then zig cc links it
# against glibc 2.34, the floor that Process.run needs
# (posix_spawn_file_actions_addclosefrom_np, host/effs/proc.c). One recipe
# serves CI, the Mac (for a Linux dev VM) and both arches, as
# scripts/guest/build.sh links vk8s-guest.
# When zig is missing or fails (for example without linux/kvm.h for the
# target), and the target is this machine's arch, it falls back to the
# native clang (D1 a); the glibc floor is then the build host's.
# The last line on stderr says which toolchain built the binary.
#   scripts/build-linux.sh [out/vk8s] [aarch64|x86_64]
#   VK8S_LOCAL_VMM=../bend-vmm uses a local checkout for development.
#   VK8S_SMALL_BUILD=0 keeps the single-unit -O2 build.
#   VK8S_KEEP_SYMBOLS=1 retains that build's compiler defaults for debugging.
#   VK8S_CC=zig or VK8S_CC=clang forces one; VK8S_GLIBC sets the floor.
#   No build links libX11: scripts/x11-lazy.sh (from bend-vmm) makes Xlib
#   load at run time, so the binary starts on a headless server.
set -euo pipefail
cd "$(dirname "$0")/.."
compiler=(python3 scripts/pinned-vmm.py host/vk8s.bend)
if [ -n "${VK8S_LOCAL_VMM:-}" ]; then
  compiler=(python3 scripts/local-vmm.py "$VK8S_LOCAL_VMM")
elif [ "${BEFORE_PIN:-}" = 0x7fea7bfac3f0390a60760e0485feacff ] &&
     grep -Fxq "import $BEFORE_PIN/main.bend as V" host/vk8s.bend; then
  # The LAN benchmark deliberately builds the previous VMM on AMD64.
  # Its bzImage boot needs no ARM64 XZ backport from the current pin.
  compiler=(scripts/lib/bend.sh host/vk8s.bend)
fi
out=${1:-out/vk8s}
norm() { case $1 in aarch64|arm64) echo aarch64 ;; x86_64|amd64) echo x86_64 ;; *) echo "$1" ;; esac; }
arch=$(norm "${2:-$(uname -m)}")
here=$(norm "$(uname -m)")
case $arch in aarch64|x86_64) ;; *) echo "build-linux: unknown arch $arch (aarch64 or x86_64)" >&2; exit 2 ;; esac
glibc=${VK8S_GLIBC:-2.34}
want=${VK8S_CC:-}
mkdir -p "$(dirname "$out")"
c="$out.c"
log="$out.log"
# build beside the target, then rename: running vk8s processes (VMMs)
# keep the file they mapped
tmp="$out.new"
"${compiler[@]}" -o "$c" > "$log" 2>&1 || { cat "$log" >&2; exit 1; }
[ -s "$c" ] || { echo "build-linux: bend wrote no C to $c" >&2; cat "$log" >&2; exit 1; }
how=
compact=${VK8S_SMALL_BUILD:-1}
if [ "${VK8S_KEEP_SYMBOLS:-0}" = 1 ]; then compact=0; fi
# Only the single-unit -O2 compile needs about 17 GB.
# GitHub's 16 GB runners end it now and then (exit 137, runs 45750384951
# and 45771388447), so there the build has 8 GB more swap while it runs.
if [ "$compact" != 1 ] && [ "${GITHUB_ACTIONS:-}" = true ] && [ ! -e /vk8s-build.swap ]; then
  sudo sh -c 'fallocate -l 8G /vk8s-build.swap && chmod 600 /vk8s-build.swap && mkswap /vk8s-build.swap >/dev/null && swapon /vk8s-build.swap' \
    || echo "build-linux: no extra swap (the compile may run out of memory)" >&2
  free -m >&2 || true
  trap 'sudo sh -c "swapoff /vk8s-build.swap; rm -f /vk8s-build.swap" 2>/dev/null || true' EXIT
fi
# Every Linux build loads libX11 only at run time (bend-vmm's x11-lazy.sh:
# Xlib calls go through pointers filled by the first XOpenDisplay), so the
# binary starts on a server without libX11. `bend -o` links -lX11, so it is
# not used; zig's glibc target sees only X11's system headers.
CC=${CC:-$(command -v clang || command -v cc)} scripts/x11-lazy.sh "$c"
xinc=
if [ -d /usr/include/X11 ]; then
  xinc=$(dirname "$out")/x11-include
  mkdir -p "$xinc"
  ln -sfn /usr/include/X11 "$xinc/X11"
fi
compile_linux_host() {
  local target=$1
  if [ "$compact" = 1 ]; then
    python3 scripts/compact-bend.py --linux "$c" "$tmp" "$target" "$xinc"
  else
    local cc=(clang) opts=(-O2 -w)
    if [ "$target" != native ]; then cc=(zig cc -target "$target"); fi
    if [ "${VK8S_KEEP_SYMBOLS:-0}" != 1 ]; then opts+=(-g0 -s); fi
    if [ -n "$xinc" ]; then opts+=(-I"$xinc"); fi
    "${cc[@]}" "${opts[@]}" "$c" -lm -ldl -lpthread -o "$tmp"
  fi
}
if [ -z "$how" ] && [ "$want" != clang ]; then
  # zig with a 2.34 floor lacks arc4random_buf (glibc 2.36); use 2.36 unless set
  glibc=${VK8S_GLIBC:-2.36}
  if ! command -v zig >/dev/null 2>&1; then
    echo "build-linux: zig not found" >&2
  elif compile_linux_host "$arch-linux-gnu.$glibc" > "$log" 2>&1; then
    how="zig cc -target $arch-linux-gnu.$glibc"
  else
    echo "build-linux: zig cc -target $arch-linux-gnu.$glibc failed:" >&2
    head -40 "$log" >&2
  fi
fi
if [ -z "$how" ] && [ "$want" != zig ]; then
  if [ "$arch" != "$here" ] || [ "$(uname -s)" != Linux ]; then
    echo "build-linux: no native fallback for $arch on $here" >&2
  elif compile_linux_host native > "$log" 2>&1; then
    how="native clang ($(clang --version | head -1); glibc floor of this host)"
  else
    echo "build-linux: native clang failed:" >&2
    head -40 "$log" >&2
  fi
fi
[ -n "$how" ] || exit 1
if [ "$compact" = 1 ]; then how="$how, compact"; fi
reader=$(command -v readelf || command -v llvm-readelf || true)
if [ -n "$reader" ]; then
  dynamic=$("$reader" -d "$tmp")
  if grep -q 'libX11' <<<"$dynamic"; then
    echo "build-linux: headless build still needs libX11" >&2; exit 1
  fi
fi
how="$how, libX11 loaded at run time"
mv -f "$tmp" "$out"
rm -f "$log"
echo "build-linux: $out ($arch) built with $how" >&2
echo "$out"
