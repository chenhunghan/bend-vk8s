#!/usr/bin/env bash
# Run a host-native multicall API server against a throwaway Kine database.
# The built-in schema cache has already been released when /readyz succeeds.
set -euo pipefail
[ "$#" = 2 ] || { echo "usage: $0 MULTICALL_BINARY KINE" >&2; exit 2; }
binary=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
kine=$(cd "$(dirname "$2")" && pwd -P)/$(basename "$2")
test -x "$binary" && test -x "$kine" || exit 1
umask 077
work=$(mktemp -d /tmp/vk8s-schema.XXXXXXXX)
api= store=
cleanup() {
  for pid in $api $store; do kill "$pid" 2>/dev/null || true; done
  wait || true
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' TERM INT
cd "$work"
export HOME=$work NO_PROXY=127.0.0.1 no_proxy=127.0.0.1
ln -s "$binary" kube-apiserver
ln -s "$binary" kubectl
openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.crt -days 1 -subj /CN=testca 2>/dev/null
openssl req -new -newkey rsa:2048 -nodes -keyout key -out req -subj /CN=profile/O=system:masters 2>/dev/null
echo 'subjectAltName=IP:127.0.0.1' >ext
openssl x509 -req -in req -CA ca.crt -CAkey ca.key -CAcreateserial -out cert -days 1 -extfile ext
openssl rsa -in key -pubout -out pub
port=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
"$kine" --listen-address="unix://$work/kine.sock" --metrics-bind-address=0 \
  --endpoint="sqlite://$work/state.db?_journal=WAL&cache=shared&_busy_timeout=30000&_txlock=immediate" >store.log 2>&1 &
store=$!
for i in {1..50}; do [ -S kine.sock ] && break; sleep .2; done
[ -S kine.sock ] || { tail store.log >&2; exit 1; }
./kube-apiserver --bind-address=127.0.0.1 --advertise-address=127.0.0.1 --secure-port="$port" \
  --service-cluster-ip-range=10.96.0.0/12 --etcd-servers="unix://$work/kine.sock" \
  --service-account-issuer=https://kubernetes.default.svc.cluster.local \
  --service-account-signing-key-file=key --service-account-key-file=pub --client-ca-file=ca.crt \
  --tls-cert-file=cert --tls-private-key-file=key --authorization-mode=Node,RBAC \
  --anonymous-auth=false --watch-cache=false --endpoint-reconciler-type=none \
  --feature-gates=UnknownVersionInteroperabilityProxy=false,APIServerIdentity=false >api.log 2>&1 &
api=$!
kc() {
  ./kubectl --kubeconfig=/dev/null --server="https://127.0.0.1:$port" --certificate-authority=ca.crt \
    --client-certificate=cert --client-key=key --request-timeout=10s "$@"
}
query() { kc get --raw="/$1"; }
for i in {1..60}; do
  kill -0 "$api" || break
  query readyz >/dev/null 2>&1 && break
  sleep .4
done
query readyz >/dev/null || { tail api.log >&2; exit 1; }
kc create --validate=false -f - <<'YAML'
apiVersion: apiextensions.k8s.io/v1
kind: CustomResourceDefinition
metadata:
  name: samples.fixture.example
spec:
  group: fixture.example
  names: {kind: Sample, plural: samples}
  scope: Namespaced
  versions:
  - name: v1
    served: true
    storage: true
    schema:
      openAPIV3Schema:
        type: object
        properties:
          spec:
            type: object
            properties:
              widget: {type: string, description: vk8sFirst}
YAML
kc wait --for=condition=Established crd/samples.fixture.example --timeout=12s
observed() {
  for i in {1..25}; do
    if query openapi/v2 >v2 && grep -q "$1" v2 &&
       query openapi/v3/apis/fixture.example/v1 >v3 && grep -q "$1" v3; then
      echo "PASS $1 in v2 and v3"
      return
    fi
    sleep .5
  done
  return 1
}
observed vk8sFirst

applycm() {
  kc apply --server-side --field-manager="$1" -f - <<YAML
apiVersion: v1
kind: ConfigMap
metadata:
  name: test-fields
  namespace: default
data:
  value: "$2"
YAML
}
applycm check1 initial
if applycm check2 overwrite >conflict 2>&1; then exit 1; fi
grep -i 'conflict.*check1' conflict
applycm check1 updated
test "$(kc get configmap test-fields -o 'jsonpath={.data.value}')" = updated
echo 'PASS server-side apply and field ownership'
kc patch crd samples.fixture.example --type=json -p='[{"op":"replace","path":"/spec/versions/0/schema/openAPIV3Schema/properties/spec/properties/widget/description","value":"vk8sSecond"}]'
observed vk8sSecond
kc explain sample.spec.widget --api-version=fixture.example/v1 |grep vk8sSecond
kc explain pod.spec >pod-spec
grep -E '^[[:space:]]+containers[[:space:]]' pod-spec
kc delete crd samples.fixture.example --timeout=12s
for i in {1..25}; do
  if query openapi/v2 >v2 && ! grep -q vk8sSecond v2 &&
     query openapi/v3 >index && ! grep -q 'fixture.example' index; then
    echo 'PASS CRD removed from v2 and v3'
    exit 0
  fi
  sleep .5
done
exit 1
