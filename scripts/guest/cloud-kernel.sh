#!/usr/bin/env bash
# Build the ARM64 release kernel on Linux. Only the staged files, never
# the signing key or the build tree, go into the transferable artifact.
# Requires make, clang/LLVM (17.0.1+), lld, bc, bison, flex, libelf-dev,
# libssl-dev, openssl, perl, python3, kmod, cpio, xz-utils and curl.
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $(uname -s) == Linux ]] || { echo "build the kernel on Linux or use the kernel-cloud-arm64 CI artifact" >&2; exit 1; }
out=$PWD/out/build/kernel-cloud-arm64
src=$PWD/out/build/kernel-src
mkdir -p "$src"
[[ ! -e "$out" ]] || { echo "move the previous $out before rebuilding" >&2; exit 1; }
work=$(mktemp -d "$PWD/out/build/.cloud.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
fetch() {
  local url=$1 file=$2 sha=$3
  if ! echo "$sha  $src/$file" | sha256sum -c --status 2>/dev/null; then
    curl -fsSL --retry 3 "$url" -o "$work/$file"
    echo "$sha  $work/$file" | sha256sum -c -
    mv "$work/$file" "$src/$file"
  fi
}
fetch https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-7.3.tar.xz linux-7.3.tar.xz \
  87363c24f10e06321eb362765521094e94471f6bff8bce2d6b3e40f39f004953
fetch https://raw.githubusercontent.com/kairos-io/hadron/v0.6.3/files/kernel/cloud-arm64.config cloud-arm64.config \
  68f7bb05781caaa474ffe2b0ca4d95935cfe425f8668e0a8cee0dbf62a19db49

tar -xJf "$src/linux-7.3.tar.xz" -C "$work"
build=$work/build
stage=$work/stage
mkdir -p "$build" "$stage/boot"
export KBUILD_BUILD_TIMESTAMP='Thu Oct 22 12:36:20 UTC 2026'
export KBUILD_BUILD_USER=vk8s KBUILD_BUILD_HOST=arm64 KBUILD_BUILD_VERSION=1
args=(-C "$work/linux-7.3" O="$build" ARCH=arm64 LLVM=1 LOCALVERSION=)
cat "$src/cloud-arm64.config" scripts/guest/hadron-arm64.config >"$build/.config"
make "${args[@]}" olddefconfig
make "${args[@]}" -j"${KERNEL_JOBS:-2}" Image modules
make "${args[@]}" modules_install INSTALL_MOD_STRIP=1 INSTALL_MOD_PATH="$stage"
release=$(cat "$build/include/config/kernel.release")
rm -f "$stage/lib/modules/$release"/{source,build}
depmod -b "$stage" "$release"
cp "$build/arch/arm64/boot/Image" "$stage/Image"
cp "$build/.config" "$stage/boot/config-$release"
python3 scripts/guest/cloud-kernel.py seal "$stage"
mv "$stage" "$out"
