#!/usr/bin/env bash
# Run only on a fresh disposable ARM64 VM cluster in an isolated HOME.
# Reboots the VM and replaces its CA. The caller owns cluster cleanup.
# Usage: tests/local_network_restart.sh /path/to/vk8s NAME
set -euo pipefail
vk=${1:?missing vk8s binary}
name=${2:?missing disposable cluster name}
dir=$HOME/.vk8s/clusters/$name
export KUBECONFIG=$dir/kubeconfig.yaml
k() { kubectl --request-timeout=30s "$@"; }
ca() { k config view --raw -o jsonpath='{.clusters[0].cluster.certificate-authority-data}'; }
check() {
  local stage=$1
  kubectl wait node --all --for=condition=Ready --timeout=120s
  kubectl -n kube-system rollout status deploy/coredns --timeout=120s
  kubectl -n kube-system rollout status ds/kube-proxy --timeout=120s
  test -s "$dir/share/local-pods-v1"
  test "$(k -n kube-system get ds kube-proxy -o jsonpath='{.spec.template.spec.containers[0].image}')" = registry.k8s.io/pause:3.10.2
  test -z "$(k -n kube-flannel get pod -o name)"
  test "$(k get configmap retained -o jsonpath='{.metadata.uid}')" = "$uid"
  test "$(k get --raw=/readyz)" = ok
  # The host checked TLS above. Probe DNS and Service routing from a
  # new sandbox without sending credentials or installing a CA bundle.
  k run "dns-$stage" --image=docker.io/library/busybox:1.36 --restart=Never --command -- sh -ec '
    nslookup kubernetes.default.svc.cluster.local
    wget -T 5 -O /dev/null --no-check-certificate https://kubernetes.default.svc.cluster.local/version'
  kubectl wait "pod/dns-$stage" --for=jsonpath='{.status.phase}'=Succeeded --timeout=90s
  echo "PASS $stage retained data, local bridge, shared proxy, DNS and API Service"
}
test -s "$dir/share/local-pods-v1"
test "$(k get node -o name)" = "node/$name"
test "$(k get node "$name" -o jsonpath='{.status.nodeInfo.architecture}')" = arm64
uid=$(k create configmap retained --from-literal=value=yes -o jsonpath='{.metadata.uid}')
test -n "$uid"
original=$(ca)
test -n "$original"
check initial
pid=$(cat "$dir/vmm.pid")
"$vk" create "$name" --upgrade
test "$(cat "$dir/vmm.pid")" != "$pid"
test "$(ca)" = "$original"
check cold
"$vk" certs rotate "$name"
test "$(ca)" = "$original"
check rotate
"$vk" certs rotate-ca "$name"
updated=$(ca)
test -n "$updated"
test "$updated" != "$original"
check ca
