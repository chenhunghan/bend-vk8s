#!/usr/bin/env bash
# Run only against a fresh disposable default VM cluster. Adds a worker
# and leaves it for tests/netpol_e2e.sh. The caller owns cluster cleanup.
# Usage: tests/local_network_e2e.sh /path/to/vk8s NAME
set -euo pipefail
vk=${1:?missing vk8s binary}
name=${2:?missing disposable cluster name}
dir=$HOME/.vk8s/clusters/$name
export KUBECONFIG=$dir/kubeconfig.yaml
marker=$dir/share/local-pods-v1
test -s "$marker" || { echo "expected a local bridge on $name" >&2; exit 1; }
k() { kubectl --request-timeout=30s "$@"; }
proxy_image() { k -n kube-system get daemonset kube-proxy -o jsonpath='{.spec.template.spec.containers[0].image}'; }
dns_field() { k -n kube-system get deployment coredns -o "jsonpath={.spec.template.spec.containers[0].$1}"; }
ns=vk8s-bridge-$$
kubectl wait --for=condition=Ready node --all --timeout=240s
cp=$(k get node -o jsonpath='{.items[0].metadata.name}')
test "$(k get node -o name)" = "node/$cp"
test -z "$(k -n kube-flannel get pod -o name)"
arch=$(k get node "$cp" -o jsonpath='{.status.nodeInfo.architecture}')
if [[ $arch == arm64 ]]; then
  test "$(proxy_image)" = registry.k8s.io/pause:3.10.2
  test "$(k -n kube-system get daemonset kube-proxy -o jsonpath='{.spec.template.spec.containers[0].imagePullPolicy}')" = Never
fi
dns_image=$(dns_field image)
if [[ $dns_image == registry.k8s.io/pause:3.10.2 ]]; then
  test "$arch" = arm64
  test "$(dns_field 'command[0]')" = /coredns
  test "$(dns_field imagePullPolicy)" = Never
fi
k create namespace "$ns"
trap 'k delete namespace "$ns" --wait=false >/dev/null' EXIT
pod() {
  local overrides
  overrides=$(printf '{"spec":{"nodeName":"%s","terminationGracePeriodSeconds":1}}' "$2")
  k -n "$ns" run "$1" --restart=Never --image=docker.io/library/busybox:1.36 \
    --overrides="$overrides" --command -- sh -c 'hostname > /tmp/index.html && exec httpd -f -p 8080 -h /tmp'
  kubectl -n "$ns" wait --for=condition=Ready "pod/$1" --timeout=240s
}
field() { k -n "$ns" get "pod/$1" -o "jsonpath={$2}"; }
reach() {
  local i
  for ((i=0;i<30;i++)); do
    if k -n "$ns" exec "$1" -- wget -q -T 3 -O - "http://$2:8080/" | grep -Fxq "$3"; then return 0; fi
    sleep 1
  done
  echo "unreachable from $1 at $2" >&2
  return 1
}
pod before "$cp"
pod client "$cp"
k -n "$ns" expose pod before --port=8080
ip=$(field before .status.podIP)
uid=$(field before .metadata.uid)
reach client before before
reach client "$ip" before
echo "PASS local pod IP, Service and DNS without a Flannel pod"
"$vk" node add "$name"
test ! -e "$marker"
if [[ $dns_image == registry.k8s.io/pause:3.10.2 ]]; then
  kubectl -n kube-system rollout status deployment/coredns --timeout=240s
  test "$(dns_field image)" = coredns/coredns:1.14.2
  test "$(dns_field imagePullPolicy)" = IfNotPresent
  test -z "$(dns_field command)"
  test -z "$(k -n kube-system get deployment coredns -o jsonpath='{.spec.template.spec.volumes[*].hostPath.path}')"
fi
kubectl -n kube-system rollout status daemonset/kube-proxy --timeout=240s
test "$(proxy_image)" = registry.k8s.io/kube-proxy:v1.36.6
test "$(k -n kube-system get daemonset kube-proxy -o jsonpath='{.status.numberReady}')" = 2
worker=$(k get nodes -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' | grep -Fxv "$cp")
kubectl -n kube-flannel rollout status daemonset/kube-flannel-ds --timeout=240s
test "$(k -n kube-flannel get daemonset kube-flannel-ds -o jsonpath='{.status.numberReady}')" = 2
test "$(field before .metadata.uid)" = "$uid"
test "$(field before .status.podIP)" = "$ip"
pod remote "$worker"
reach remote "$ip" before
reach remote before before
reach before "$(field remote .status.podIP)" remote
k -n "$ns" delete pod before --wait=true --timeout=25s
pod after "$cp"
reach remote "$(field after .status.podIP)" after
echo "PASS live expansion retained the pod and IP, bidirectional routing and replacement sandbox"
