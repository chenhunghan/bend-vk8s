#!/usr/bin/env bash
# Check the pinned worker source without booting a node or contacting an API.
set -euo pipefail
archive=${1:?usage: tests/node_multicall.sh KUBERNETES_SOURCE.tgz}
archive=$(cd "$(dirname "$archive")" && pwd)/$(basename "$archive")
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bend host/multicall.bend -o "$work/builder"
"$work/builder" node-source "$archive" "$work/src"
roots=("$work"/src/kubernetes-*)
root=${roots[0]}
unset GOWORK
export GOPROXY=off
options=(-mod=vendor -buildvcs=false -tags=selinux,notest,grpcnotrace)
overlay=-overlay=cmd/vk8s-multicall/node.json
GOOS=linux GOARCH=arm64 CGO_ENABLED=1 go -C "$root" list -deps "${options[@]}" "$overlay" ./cmd/vk8s-multicall > "$work/node"
for pkg in k8s.io/kubernetes/cmd/kubelet/app k8s.io/kubernetes/cmd/kubeadm/app k8s.io/cli-runtime/pkg/printers; do
  grep -Fxq "$pkg" "$work/node"
done
if grep -E '^(sigs.k8s.io/kustomize/|k8s.io/cli-runtime/pkg/resource$)' "$work/node"; then
  echo "unexpected resource builder in worker" >&2
  exit 1
fi
# A control-plane build in the same source tree still needs Kustomize.
go -C "$root" list -deps "${options[@]}" ./cmd/kubectl > "$work/kubectl"
grep -q '^sigs\.k8s\.io/kustomize/' "$work/kubectl"
# Upstream cmd/kubeadm/app/cmd/config_test.go exercises text, JSON,
# YAML, Go templates and JSONPath on the output path the node retains.
go -C "$root" test -p 1 -trimpath "${options[@]}" "$overlay" -count=1 \
  -v -run '^TestConfigImagesListOutput$' ./cmd/kubeadm/app/cmd | tee "$work/output"
grep -q '^--- PASS: TestConfigImagesListOutput ' "$work/output"
