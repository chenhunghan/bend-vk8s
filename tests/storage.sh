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
"$work/builder" kine-ctl-source "$kine" "$work/kine"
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
GOWORK=off CGO_ENABLED=1 CGO_CFLAGS="$(cat "$work/kine/cflags")" go -C "${store[0]}" build -p 1 -mod=readonly -buildvcs=false -trimpath -ldflags="-s -w" -o "$work/store" .
cp tests/openapi/params/*_test.go "${ks[0]}/staging/src/k8s.io/apiserver/pkg/endpoints/"
cp tests/storage/*_test.go "${ks[0]}/staging/src/k8s.io/apiserver/pkg/storage/storagebackend/factory/"
fake=k8s.io/client-go/kubernetes/fake
cp tests/fakeclient/*_test.go "${ks[0]}/staging/src/$fake/"
i18n=k8s.io/kubectl/pkg/util/i18n
cp tests/i18n/*_test.go "${ks[0]}/staging/src/$i18n/"
schema=k8s.io/kube-openapi/pkg/handler3
builder=k8s.io/kube-openapi/pkg/builder
cp tests/openapi/builder/*_test.go "${ks[0]}/vendor/$builder/"
cp tests/openapi/*_test.go "${ks[0]}/vendor/$schema/"
cp tests/printers/*_test.go "${ks[0]}/pkg/printers/internalversion/"
mux=k8s.io/apiserver/pkg/server/mux
cp tests/mux/*_test.go "${ks[0]}/staging/src/$mux/"
routes=github.com/emicklei/go-restful/v3
cp tests/routes/*_test.go "${ks[0]}/vendor/$routes/"
v2=k8s.io/kube-openapi/pkg/handler
cp tests/openapi/v2/routes/*_test.go "${ks[0]}/staging/src/k8s.io/apiserver/pkg/server/routes/"
cp tests/openapi/v2/*_test.go "${ks[0]}/vendor/$v2/"
env -u GOWORK VK8S_V3="${ks[0]}/api/openapi-spec/v3" VK8S_SWAGGER="${ks[0]}/api/openapi-spec/swagger.json" \
  VK8S_TEST_KINE="$work/store" go -C "${ks[0]}" test -p 1 -mod=vendor -buildvcs=false -trimpath \
  -tags=selinux,notest,grpcnotrace -count=1 "$@" "$routes" "$mux" "$schema" "$builder" "$v2" "$i18n" "$fake" \
  k8s.io/apiserver/pkg/endpoints ./pkg/printers ./pkg/printers/internalversion k8s.io/apiserver/pkg/server/routes k8s.io/apiserver/pkg/storage/storagebackend/factory
