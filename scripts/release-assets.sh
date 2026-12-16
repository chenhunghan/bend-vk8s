#!/usr/bin/env bash
# Packs one arch's guest assets for a GitHub release and pins them in the
# binary (docs/ref/explore-linux-hosts.md D2 a: one manifest per arch, one
# release tag per arch):
#   scripts/release-assets.sh [assets dir] [arch]
# arch is arm64/aarch64 or amd64/x86_64 (default: $ARCH, else uname -m);
# the assets dir defaults to ~/.vk8s/assets/v1.36.6 (arm64) or
# ~/.vk8s/assets/v1.36.6-amd64 (amd64), where scripts/guest/build.sh
# installs them.
# Writes out/release/<arch>/<file>.tgz (sparse-aware tar, so the 16 GiB
# data.img template stays small), out/release/<arch>/SHA256SUMS and
# src/cli/manifest_<arch>.bend: the version, file names and SHA-256 of each
# archive, which vk8s verifies before use on a host of that arch
# (src/cli/manifest.bend, Manifest.for_arch). The other arch's manifest
# stays as it is.
#   <Arch>.files()  the files every VM boots: Image, vk8s.cpio, base.img
#                   (the guest root), data.img
#   <Arch>.sets()   one archive per role set (docs/ref/footprint-
#                   decisions.md D1): node, gvisor, control-plane, etcd,
#                   classic, cache and images (when the dir has it), in
#                   sets.txt's order; a host fetches only the sets its
#                   VMs mount (gvisor only for --gvisor, etcd only for
#                   --backing-store etcd; docs/GOAL.md section 11)
# It also writes out/release/<arch>/VERSION (the version, the release tag).
# and copies LICENSE, NOTICE and THIRD_PARTY_LICENSES.md beside them: every
# release carries them.
#
# Then, from a tree that holds the new manifest_<arch>.bend (the binary
# pins it at build time), add each host binary built for that arch:
#   scripts/release-assets.sh --binary OS FILE [arch]
# OS is darwin or linux (darwin only for arm64). It checks that FILE is an
# executable of that OS and arch (ELF or Mach-O header), that the tree's
# manifest_<arch>.bend names the version in out/release/<arch>/VERSION,
# copies FILE to out/release/<arch>/vk8s-<os>-<arch> and puts its SHA-256
# in SHA256SUMS. arm64: vk8s-darwin-arm64 and vk8s-linux-arm64 share one
# release and its role sets; amd64: vk8s-linux-amd64 on the amd64 release.
# Uploading out/release/<arch>/* to the release named by the version is a
# manual, user-approved step (docs/RELEASE.md); this script publishes
# nothing.
set -euo pipefail
cd "$(dirname "$0")/.."
K8S=v1.36.6
sha256() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$@"; else sha256sum "$@"; fi; }
norm_arch() {
  case $1 in
    arm64|aarch64) echo arm64 ;;
    amd64|x86_64) echo amd64 ;;
    *) echo "release-assets: unknown arch $1 (arm64 or amd64)" >&2; return 2 ;;
  esac
}
# the hex bytes of FILE from offset OFF, N of them
bytes() { od -An -tx1 -j "$2" -N "$3" "$1" | tr -d ' \n'; }

if [ "${1:-}" = --binary ]; then
  [ $# = 3 ] || [ $# = 4 ] || { echo "usage: scripts/release-assets.sh --binary darwin|linux FILE [arch]" >&2; exit 2; }
  os=$2 file=$3
  arch=$(norm_arch "${4:-${ARCH:-$(uname -m)}}")
  out=out/release/$arch
  [ -f "$out/VERSION" ] && [ -f "$out/SHA256SUMS" ] || { echo "release-assets: no $out/VERSION; pack the $arch assets first (scripts/release-assets.sh DIR $arch)" >&2; exit 1; }
  ver=$(cat "$out/VERSION")
  grep -q "^  \"$ver\"\$" "src/cli/manifest_$arch.bend" || { echo "release-assets: src/cli/manifest_$arch.bend does not pin $ver; build the binary from a tree that holds the manifest this script wrote" >&2; exit 1; }
  [ -f "$file" ] && [ -x "$file" ] || { echo "release-assets: $file is not an executable file" >&2; exit 1; }
  magic=$(bytes "$file" 0 4)
  case $os-$arch in
    # ELF, 64-bit little endian; e_machine 183 (AArch64) or 62 (x86-64)
    linux-arm64) want="7f454c46 0201 b700" got="$magic $(bytes "$file" 4 2) $(bytes "$file" 18 2)" ;;
    linux-amd64) want="7f454c46 0201 3e00" got="$magic $(bytes "$file" 4 2) $(bytes "$file" 18 2)" ;;
    # Mach-O 64-bit, CPU_TYPE_ARM64 (0x0100000c)
    darwin-arm64) want="cffaedfe 0c000001" got="$magic $(bytes "$file" 4 4)" ;;
    *) echo "release-assets: no vk8s-$os-$arch release binary (darwin-arm64, linux-arm64, linux-amd64)" >&2; exit 2 ;;
  esac
  [ "$got" = "$want" ] || { echo "release-assets: $file is not a $os-$arch executable (header $got, want $want)" >&2; exit 1; }
  if grep -qx '# Direct XZ kernel' "src/cli/manifest_$arch.bend" &&
     ! LC_ALL=C grep -aq 'lzma_stream_buffer_decode' "$file"; then
    echo "release-assets: rebuild the host with direct XZ kernel support" >&2
    exit 1
  fi
  name=vk8s-$os-$arch
  cp "$file" "$out/$name"
  chmod 755 "$out/$name"
  line=$(cd "$out" && sha256 "$name")
  { grep -v "  $name\$" "$out/SHA256SUMS" || true; echo "$line"; } > "$out/SHA256SUMS.new"
  mv "$out/SHA256SUMS.new" "$out/SHA256SUMS"
  echo "release $ver ($arch): $line"
  exit 0
fi

arch=$(norm_arch "${2:-${ARCH:-$(uname -m)}}")
case $arch in
  arm64) def=ManifestArm64 sfx="" ;;
  amd64) def=ManifestAmd64 sfx=-amd64 ;;
esac
src=${1:-$HOME/.vk8s/assets/$K8S$sfx}
out=out/release/$arch
rm -rf "$out"; mkdir -p "$out"
files="Image vk8s.cpio base.img data.img"
sets=""
for s in $(awk '!/^#/ && NF { print $1 }' scripts/guest/sets.txt); do
  [ -f "$src/$s.img" ] && sets="$sets $s"
done
# The host also accepts this as a verified OCI layer. Recheck even a
# manually assembled assets directory before binding the release pin.
if [ "$arch:$K8S" = arm64:v1.36.6 ] && [ -f "$src/dns-layer.img" ]; then
  scripts/guest/dns-layer.sh --verify "$src/dns-layer.img"
  sets="$sets dns-layer"
fi
# macOS tar adds AppleDouble ._ members and com.apple.provenance xattr
# headers, which vk8s rejects ("unexpected archive members") and GNU tar
# warns about: pack plain members only.
# The archive hashes determine VERSION. A fresh gzip timestamp alone
# would make an unchanged guest look like an upgrade on every repack.
tarx=()
if [ "$(uname -s)" = Darwin ]; then
  tarx=(--no-mac-metadata --no-xattrs --options 'gzip:!timestamp')
fi
# Keep the original kernel in the build tree for older hosts and QEMU.
kernel=$src
direct_xz=0
if [ "$arch" = arm64 ]; then
  python3 scripts/guest/release-kernel.py "$src/Image" "$out/Image"
  if [ -f "$out/Image" ]; then kernel=$out; fi
  # A custom kernel can already be XZ when it enters the packer. Check
  # the bytes going into the archive before removing the temporary Image.
  if [ "$(bytes "$kernel/Image" 0 6)" = fd377a585a00 ]; then direct_xz=1; fi
fi
COPYFILE_DISABLE=1 tar "${tarx[@]}" -C "$kernel" -czSf "$out/Image.tgz" Image
rm -f "$out/Image"
for f in $files; do
  [ "$f" != Image ] || continue
  COPYFILE_DISABLE=1 tar "${tarx[@]}" -C "$src" -czSf "$out/$f.tgz" "$f"
done
for s in $sets; do COPYFILE_DISABLE=1 tar "${tarx[@]}" -C "$src" -czSf "$out/$s.img.tgz" "$s.img"; done
sum=$(cd "$out" && for f in $files; do sha256 "$f.tgz"; done)
setsum=$(cd "$out" && for s in $sets; do sha256 "$s.img.tgz"; done)
ver="$K8S-$(printf '%s\n%s' "$sum" "$setsum" | sha256 | cut -c1-8)"
manifest=$(mktemp "src/cli/.manifest_$arch.XXXXXX")
trap 'rm -f "$manifest"' EXIT
{
  echo "import Base"
  echo "import ./assets.bend as A"
  echo
  echo "# GENERATED by scripts/release-assets.sh: the $arch guest assets this vk8s"
  echo "# build runs, as published on the GitHub release named by the version."
  echo
  if [ "$direct_xz" = 1 ]; then echo "# Direct XZ kernel"; fi
  echo "def $def.version() -> String:"
  echo "  \"$ver\""
  echo
  echo "# (archive name, SHA-256 of the archive)"
  echo "def $def.files() -> List<&2, A.AssetFile>:"
  printf '  ['
  first=1
  while read -r h n; do
    [ $first = 1 ] || printf ',\n   '
    printf 'A.AssetFile{"%s", "%s"}' "$n" "$h"; first=0
  done <<<"$sum"
  echo "]"
  echo
  echo "# (set, archive name, SHA-256 of the archive): the role sets"
  echo "# (docs/ref/footprint-decisions.md D1)."
  echo "def $def.sets() -> List<&2, A.SetFile>:"
  printf '  ['
  first=1
  while read -r h n; do
    [ -n "$n" ] || continue
    [ $first = 1 ] || printf ',\n   '
    printf 'A.SetFile{"%s", A.AssetFile{"%s", "%s"}}' "${n%.img.tgz}" "$n" "$h"; first=0
  done <<<"$setsum"
  echo "]"
  # Hash the actual archive payload, not the current source path.
  # Leave the sparse template and the version-specific boot script alone.
  echo
  echo "# Verified unpacked files eligible for copy-on-write reuse."
  echo "def $def.members() -> List<&2, A.Member>:"
  printf '  ['
  first=1
  while read -r h n; do
    case "$n" in Image.tgz|*.img.tgz) ;; *) continue ;; esac
    [ "$n" != data.img.tgz ] || continue
    size=$(tar -xOzf "$out/$n" "${n%.tgz}" | wc -c | tr -d ' ')
    [ "$size" -lt 4294967296 ] || continue
    raw=$(tar -xOzf "$out/$n" "${n%.tgz}" | sha256 | cut -d' ' -f1)
    [ $first = 1 ] || printf ',\n   '
    printf 'A.Member{"%s", "%s", %s, "%s"}' "$n" "$h" "$size" "$raw"; first=0
  done <<<"$(printf '%s\n%s' "$sum" "$setsum")"
  echo "]"
} > "$manifest"
chmod 644 "$manifest"
mv -f "$manifest" "src/cli/manifest_$arch.bend"
printf '%s\n%s\n' "$sum" "$setsum" | grep . > "$out/SHA256SUMS"
echo "$ver" > "$out/VERSION"
# vk8s's license and notice, and the licenses and sources of the
# third-party programs the assets hold (Apache-2.0 section 4; the GPL's
# pointer to source)
cp LICENSE NOTICE THIRD_PARTY_LICENSES.md "$out/"
echo "release $ver ($arch) in $out:"; ls -lh "$out"
echo "next: commit src/cli/manifest_$arch.bend, build the $arch binaries from that tree, then"
echo "  scripts/release-assets.sh --binary OS FILE $arch   (docs/RELEASE.md)"
