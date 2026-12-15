#!/usr/bin/env bash
# Test a packaging change at the same Kubernetes version on one VM.
# Pass a previous host build and an unpacked release directory containing
# its successor. The old build uses the public release, the successor uses
# the staged archives with the same checks as a download.
set -euo pipefail
[ "$#" = 2 ] || { echo "usage: $0 PREVIOUS_BINARY RELEASE_DIR" >&2; exit 2; }
old=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
release=$(cd "$2" && pwd -P)
case $(uname -s)-$(uname -m) in
  Darwin-arm64) host=darwin-arm64 ;;
  Linux-aarch64) host=linux-arm64 ;;
  Linux-x86_64) host=linux-amd64 ;;
  *) echo "unsupported host" >&2; exit 2 ;;
esac
new=$release/vk8s-$host
[ -x "$old" ] && [ -x "$new" ] || { echo "missing host binary" >&2; exit 1; }
version=$(cat "$release/VERSION")
[[ $version =~ ^v[0-9]+\.[0-9]+\.[0-9]+-[a-f0-9]{8}$ ]] || exit 1
cd "$(dirname "$0")/.."
unset VK8S_ASSETS VK8S_ASSETS_URL
work=$(mktemp -d /tmp/vk8s-upgrade.XXXXXXXX)
work=$(cd "$work" && pwd -P)
echo "Testing in $work"
home=$work/home
cluster=$home/.vk8s/clusters/one
ln -s "$release" "$work/$version"
mirror=$(python3 -c 'from pathlib import Path; import sys; print(Path(sys.argv[1]).resolve().as_uri())' "$work")
bin=$old
v() { VK8S_BIN="$bin" scripts/isolated.sh --home "$home" "$bin" "$@"; }
k() { kubectl --kubeconfig "$cluster/kubeconfig.yaml" --request-timeout=125s "$@"; }
cleanup() {
  if v delete one && v cache stop; then
    rm -rf "$work"
  else
    echo "cleanup incomplete, isolated home at $home" >&2
    exit 1
  fi
}
trap cleanup EXIT
ready() {
  for _ in {1..60}; do
    if k get nodes -o name --request-timeout=5s | grep -q '^node/'; then break; fi
    sleep 2
  done
  k wait node --all --for=condition=Ready --timeout=120s
  k -n kube-system rollout status deploy/coredns --timeout=120s
  k get --raw=/readyz
  echo
  [ "$(k get --raw=/version | python3 -c 'import json,sys; print(json.load(sys.stdin)["gitVersion"])')" = "${version%-*}" ]
}
assets() { sed -n 's/^ASSETS=//p' "$cluster/cluster.env"; }
state() { k get configmap upgrade-check -o 'jsonpath={.metadata.uid}/{.data.value}'; }

# A new cluster.env and the same Kubernetes version do not establish
# which release the live VM booted. Check each attached role disk too.
previous_pid=
check_boot() {
  local expected=$1 pid args disk
  pid=$(cat "$cluster/vmm.pid")
  [[ $pid =~ ^[1-9][0-9]*$ && $pid != "$previous_pid" ]] || {
    echo "expected a new VM for ${expected##*/}" >&2
    return 1
  }
  args=$(ps -ww -p "$pid" -o command=)
  for disk in base.img node.img control-plane.img; do
    [[ $args == *"$expected/$disk:ro"* ]] || {
      echo "VM $pid did not attach $expected/$disk read-only" >&2
      return 1
    }
  done
  previous_pid=$pid
}

v create one
ready
original=$(assets)
[ -n "$original" ] && [ "$original" != "$home/.vk8s/assets/$version" ] || exit 1
check_boot "$original"
k create configmap upgrade-check --from-literal=value=original
uid=$(k get configmap upgrade-check -o 'jsonpath={.metadata.uid}')
[ -n "$uid" ]

bin=$new
export VK8S_ASSETS_URL=$mirror
v create one --upgrade
ready
[ "$(assets)" = "$home/.vk8s/assets/$version" ]
check_boot "$home/.vk8s/assets/$version"
[ "$(state)" = "$uid/original" ]
k patch configmap upgrade-check --type=merge -p '{"data":{"value":"updated"}}'
echo "PASS $version read the previous store and accepted a write"

bin=$old
unset VK8S_ASSETS_URL
v create one --upgrade
ready
[ "$(assets)" = "$original" ]
check_boot "$original"
[ "$(state)" = "$uid/updated" ]
k delete configmap upgrade-check
echo "PASS ${original##*/} read the updated store and accepted a delete"
