#!/usr/bin/env bash
# Test the same adapted routes and storage factory as the ARM64 control plane.
set -euo pipefail
k8s=${1:?usage: tests/storage.sh KUBERNETES_SOURCE.tgz KINE_SOURCE.tgz [go-test-flags]}
kine=${2:?missing Kine source archive}
shift 2
k8s=$(cd "$(dirname "$k8s")" && pwd)/$(basename "$k8s")
kine=$(cd "$(dirname "$kine")" && pwd)/$(basename "$kine")
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bend host/multicall.bend -o "$work/builder"
"$work/builder" storage-source "$k8s" "$work/k8s"
"$work/builder" kine-source "$kine" "$work/kine"
ks=("$work"/k8s/kubernetes-*)
store=("$work"/kine/kine-*)
# Neither the policy test context nor the scheduler test queue should
# initialize a fake client in any of the four control-plane commands.
env -u GOWORK GOOS=linux GOARCH=arm64 CGO_ENABLED=0 GOPROXY=off go -C "${ks[0]}" list \
  -deps -mod=vendor -buildvcs=false -tags=selinux,notest,grpcnotrace \
  ./cmd/{kube-apiserver,kube-controller-manager,kube-scheduler,kubectl} > "$work/control"
grep -Fxq k8s.io/client-go/kubernetes/scheme "$work/control"
if grep -Ex 'k8s.io/client-go/(dynamic|kubernetes)/fake' "$work/control"; then
  echo "unexpected fake client in control plane" >&2
  exit 1
fi
GOWORK=off CGO_ENABLED=1 go -C "${store[0]}" build -p 1 -mod=readonly -buildvcs=false -trimpath -ldflags="-s -w" -o "$work/store" .
cp tests/storage/*_test.go "${ks[0]}/staging/src/k8s.io/apiserver/pkg/storage/storagebackend/factory/"
schema=k8s.io/kube-openapi/pkg/handler3
cp tests/openapi/*_test.go "${ks[0]}/vendor/$schema/"
routes=github.com/emicklei/go-restful/v3
cp tests/routes/*_test.go "${ks[0]}/vendor/$routes/"
env -u GOWORK VK8S_V3="${ks[0]}/api/openapi-spec/v3" VK8S_SWAGGER="${ks[0]}/api/openapi-spec/swagger.json" VK8S_TEST_KINE="$work/store" go -C "${ks[0]}" test -p 1 -mod=vendor -buildvcs=false -trimpath -tags=selinux,notest,grpcnotrace -count=1 "$@" "$routes" "$schema" k8s.io/apiserver/pkg/storage/storagebackend/factory

# Exercise the candidate V2 adapter separately after checking the pinned build.
bend tests/openapi/v2/adapt.bend -o "$work/v2"
"$work/v2" "${ks[0]}"
v2=k8s.io/kube-openapi/pkg/handler
cp tests/openapi/v2/routes/*_test.go "${ks[0]}/staging/src/k8s.io/apiserver/pkg/server/routes/"
cp tests/openapi/v2/*_test.go "${ks[0]}/vendor/$v2/"
env -u GOWORK VK8S_SWAGGER="${ks[0]}/api/openapi-spec/swagger.json" go -C "${ks[0]}" test -p 1 -mod=vendor -buildvcs=false -trimpath -tags=selinux,notest,grpcnotrace -count=1 "$@" "$v2" k8s.io/apiserver/pkg/server/routes
