#!/usr/bin/env bash
# Builds the vk8s host binary (host/vk8s.bend) for macOS and signs it with
# the Hypervisor.framework entitlement (it embeds bend-vmm).
#   scripts/build-mac.sh [out/vk8s]
#   VK8S_LOCAL_VMM=../bend-vmm uses a local checkout for development.
#   Default to the CPU-only host in five serial -Oz compilations.
#   VK8S_SMALL_BUILD=0 uses Bend's single-unit compiler instead.
#   VK8S_KEEP_SYMBOLS=1 retains local symbols for debugging.
# Command Line Tools clang 17 cannot link against the macOS 27 SDK, so when
# the default SDK fails this retries with the newest installed SDK that links.
set -euo pipefail
cd "$(dirname "$0")/.."
compiler=(python3 scripts/pinned-vmm.py host/vk8s.bend)
if [ -n "${VK8S_LOCAL_VMM:-}" ]; then
  compiler=(python3 scripts/local-vmm.py "$VK8S_LOCAL_VMM")
fi
out=${1:-out/vk8s}
mkdir -p "$(dirname "$out")"
# build beside the target, then rename: running vk8s processes (VMMs)
# keep the file they mapped
tmp="$out.new"
if [ "${VK8S_SMALL_BUILD:-1}" = 1 ]; then
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  "${compiler[@]}" -o "$work/host.c" > "$out.log" 2>&1 || { cat "$out.log" >&2; exit 1; }
  build() { python3 scripts/compact-bend.py "$work/host.c" "$tmp" > "$out.log" 2>&1; }
else
  build() { "${compiler[@]}" -o "$tmp" > "$out.log" 2>&1; }
fi
# The SDK that last linked is remembered in out/.sdkroot and tried first,
# so a build compiles once instead of once per installed SDK (each try is
# a full compile: minutes of CPU and its temporary files). SDKROOT from the
# environment wins.
pin=out/.sdkroot
ok=0
if [ -n "${SDKROOT:-}" ]; then
  build && ok=1
elif [ -s "$pin" ] && [ -d "$(cat "$pin")" ]; then
  SDKROOT=$(cat "$pin") build && ok=1
fi
if [ $ok = 0 ] && [ -z "${SDKROOT:-}" ]; then
  if build; then
    ok=1; rm -f "$pin"
  else
    for sdk in $(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX2[0-9].*.sdk /Library/Developer/CommandLineTools/SDKs/MacOSX1[5-9]*.sdk 2>/dev/null | sort -rV); do
      if SDKROOT=$sdk build; then ok=1; echo "$sdk" > "$pin"; break; fi
    done
  fi
fi
if [ $ok = 0 ]; then cat "$out.log" >&2; exit 1; fi
# Strip the new executable before signing it with the VM entitlement.
# Keep external symbols. The compiler may have already signed ad hoc.
if [ "${VK8S_KEEP_SYMBOLS:-0}" != 1 ]; then
  if codesign -d "$tmp" 2>/dev/null; then codesign --remove-signature "$tmp"; fi
  /usr/bin/strip -S -x "$tmp"
fi
codesign -s - --entitlements host/hv.entitlements -f "$tmp" 2>/dev/null
mv -f "$tmp" "$out"
rm -f "$out.log"
echo "$out"
