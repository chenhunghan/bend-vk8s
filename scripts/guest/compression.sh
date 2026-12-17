# Sourced by build.sh after selecting the kernel. A standalone mksets.sh
# invocation has no kernel information and keeps its portable default.
guest_can_use_xz() {
  local kernel=$1 writer config decoder filter
  case "$ARCH" in
    arm64) decoder=ARM64; filter=arm64 ;;
    amd64) decoder=X86; filter=x86 ;;
    *) return 1 ;;
  esac
  set -- "$kernel"/lib/modules/*
  [ "$#" = 1 ] && [ -d "$1" ] || return 1
  config="$kernel/boot/config-${1##*/}"
  [ -f "$config" ] &&
    grep -qx 'CONFIG_SQUASHFS_XZ=y' "$config" &&
    grep -qx 'CONFIG_XZ_DEC=y' "$config" &&
    grep -qx "CONFIG_XZ_DEC_${decoder}=y" "$config" || return 1
  # Older squashfs-tools can write XZ but lack the target branch filter.
  # mksqfs.sh also verifies the actual images with unsquashfs before use.
  writer=${SQFSTAR:-$(command -v sqfstar || echo /opt/homebrew/bin/sqfstar)}
  "$writer" -help-comp xz 2>&1 | grep -w "$filter" >/dev/null
}

guest_compression_defaults() {
  local base=zstd role=zstd
  if guest_can_use_xz "$1"; then
    base=xz
    if [ "$ARCH" = arm64 ]; then base=xz-1m; fi
    role=xz-1m
  fi
  export VK8S_BASE_COMPRESSION=${VK8S_BASE_COMPRESSION:-$base}
  export VK8S_ROLE_COMPRESSION=${VK8S_ROLE_COMPRESSION:-$role}
}
