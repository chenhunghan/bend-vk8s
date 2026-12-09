#!/usr/bin/env bash
# Runs a command as a separate vk8s instance, beside an installed vk8s
# that keeps running (docs/ref/isolated-instances.md, "The harness").
#   scripts/isolated.sh [--home DIR] CMD...
#   scripts/isolated.sh scripts/regression.sh
#   scripts/isolated.sh tests/isolation.sh
# CMD runs with
#   HOME=DIR (default $HOME/vk8s-rc, a durable directory, not /tmp),
#   KUBECONFIG=DIR/.kube/config,
#   VK8S_CACHE_PORT=32100, VK8S_LAYERS_PORT=32110, VK8S_NODEHOST_PORT=32200
#     (values already set in the environment are kept),
#   VK8S_BIN and VK8S set to the candidate (default out/vk8s),
#   VK8S_ISOLATED_FROM set to the real home, which CMD only reads.
# Before CMD it writes DIR/.vk8s/reserved-ports from the PORT= lines of
# the real home's .vk8s/clusters/*/cluster.env (read only), so the
# candidate never hands out an API port the installed vk8s uses.
# It refuses to run when DIR is the real home, when a port is its default
# (15001, 32000, 16400), or when VK8S_BIN is the installed vk8s
# (`command -v vk8s`). It never sends anything to the real home.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd -P)
die() { echo "isolated: $*" >&2; exit 2; }
# resolve PATH: the absolute path with every symlink followed
resolve() {
  if command -v realpath >/dev/null 2>&1; then realpath "$1" 2>/dev/null && return; fi
  local d b; d=$(dirname "$1"); b=$(basename "$1")
  (cd "$d" 2>/dev/null && printf '%s/%s\n' "$(pwd -P)" "$b")
}

real=${HOME:?HOME is not set}
dir=$real/vk8s-rc
if [ "${1:-}" = --home ]; then
  [ $# -ge 2 ] || die "--home needs a directory"
  dir=$2; shift 2
fi
[ $# -ge 1 ] || die "usage: scripts/isolated.sh [--home DIR] CMD..."

real_p=$(cd "$real" && pwd -P) || die "cannot resolve the real home $real"
mkdir -p "$dir" || die "cannot create $dir"
dir_p=$(cd "$dir" && pwd -P) || die "cannot resolve $dir"
[ "$dir_p" != "$real_p" ] || die "$dir is the real home ($real_p); give another --home"
[ "$dir_p/.vk8s" != "$real_p/.vk8s" ] || die "$dir shares the real home's .vk8s"

cache=${VK8S_CACHE_PORT:-32100}
layers=${VK8S_LAYERS_PORT:-32110}
nodehost=${VK8S_NODEHOST_PORT:-32200}
[ "$cache" != 15001 ] || die "VK8S_CACHE_PORT=15001 is the default; an isolated instance needs its own ports"
[ "$layers" != 32000 ] || die "VK8S_LAYERS_PORT=32000 is the default; an isolated instance needs its own ports"
[ "$nodehost" != 16400 ] || die "VK8S_NODEHOST_PORT=16400 is the default; an isolated instance needs its own ports"

bin=${VK8S_BIN:-$repo/out/vk8s}
case $bin in /*) ;; *) bin=$PWD/$bin ;; esac
[ -x "$bin" ] || die "no candidate binary at $bin (scripts/build-mac.sh or scripts/build-linux.sh, or set VK8S_BIN)"
bin_p=$(resolve "$bin") || die "cannot resolve $bin"
if installed=$(command -v vk8s 2>/dev/null) && [ -n "$installed" ]; then
  inst_p=$(resolve "$installed") || inst_p=$installed
  [ "$bin_p" != "$inst_p" ] || die "VK8S_BIN $bin is the installed vk8s ($inst_p); give the candidate (out/vk8s)"
fi

# the real home's API ports, read only
mkdir -p "$dir_p/.vk8s"
tmp=$dir_p/.vk8s/reserved-ports.tmp
: > "$tmp"
for f in "$real_p"/.vk8s/clusters/*/cluster.env; do
  [ -f "$f" ] || continue
  sed -n 's/^PORT=\([0-9][0-9]*\)[[:space:]]*$/\1/p' "$f" >> "$tmp"
done
sort -nu "$tmp" -o "$tmp"
mv -f "$tmp" "$dir_p/.vk8s/reserved-ports"
mkdir -p "$dir_p/.kube"

echo "isolated: HOME=$dir_p ports $cache/$layers/$nodehost, vk8s $bin_p, $(wc -l < "$dir_p/.vk8s/reserved-ports" | tr -d ' ') reserved API ports" >&2
export VK8S_ISOLATED_FROM=$real_p
export HOME=$dir_p KUBECONFIG=$dir_p/.kube/config
export VK8S_CACHE_PORT=$cache VK8S_LAYERS_PORT=$layers VK8S_NODEHOST_PORT=$nodehost
export VK8S_BIN=$bin_p VK8S=$bin_p
exec "$@"
