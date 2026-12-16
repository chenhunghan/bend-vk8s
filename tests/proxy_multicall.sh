#!/usr/bin/env bash
# Build the seven-command candidate natively. All kubeadm runs only print
# manifests. No credentials, image pulls or live Kubernetes API are needed.
set -euo pipefail
archive=${1:?usage: tests/proxy_multicall.sh KUBERNETES_SOURCE.tgz}
archive=$(cd "$(dirname "$archive")" && pwd)/$(basename "$archive")
cd "$(dirname "$0")/.."
work=$(mktemp -d)
work=$(cd "$work" && pwd)
trap 'rm -rf "$work"' EXIT
bend host/multicall.bend -o "$work/builder"
"$work/builder" proxy-source "$archive" "$work/src"
roots=("$work"/src/kubernetes-*)
unset GOWORK
export GOPROXY=off
cp tests/workqueue/cost_test.go "${roots[0]}/staging/src/k8s.io/client-go/util/workqueue/vk8s_cost_test.go"
cp tests/workqueue/idle_test.go "${roots[0]}/staging/src/k8s.io/client-go/util/workqueue/vk8s_idle_test.go"
cp tests/workqueue/delay_test.go "${roots[0]}/staging/src/k8s.io/client-go/util/workqueue/vk8s_delay_test.go"
go -C "${roots[0]}" test -p 1 -mod=vendor -buildvcs=false -trimpath k8s.io/client-go/util/workqueue
if [ "$(go env GOOS)" = linux ]; then
  cp tests/cadvisor/counters_linux_test.go "${roots[0]}/vendor/github.com/google/cadvisor/container/common/vk8s_counters_linux_test.go"
  go -C "${roots[0]}" test -p 1 -mod=vendor -buildvcs=false -trimpath \
    -run '^TestVK8SCounter' github.com/google/cadvisor/container/common
  cp tests/kubelet/pod_mounts_linux_test.go "${roots[0]}/pkg/kubelet/cm/vk8s_pod_mounts_linux_test.go"
  go -C "${roots[0]}" test -p 1 -mod=vendor -buildvcs=false -trimpath \
    -run '^Test(VK8SPodMounts|IsCgroupPod)$' ./pkg/kubelet/cm
fi
cp tests/kubelet/lifecycle_test.go "${roots[0]}/pkg/kubelet/pleg/vk8s_lifecycle_test.go"
go -C "${roots[0]}" test -p 1 -mod=vendor -buildvcs=false -trimpath ./pkg/kubelet/pleg
vol=./pkg/kubelet/volumemanager
cp tests/kubelet/snapshots_test.go "${roots[0]}/$vol/cache/vk8s_snapshots_test.go"
go -C "${roots[0]}" test -p 1 -mod=vendor -buildvcs=false -trimpath \
  -run '^TestVK8SVolumeSnapshots' "$vol/cache"
cp tests/informer/listener_test.go "${roots[0]}/staging/src/k8s.io/client-go/tools/cache/vk8s_listener_test.go"
go -C "${roots[0]}" test -p 1 -mod=vendor -buildvcs=false -trimpath \
  -run '^TestVK8SListenerQueue$' k8s.io/client-go/tools/cache
go -C "${roots[0]}" build -p 1 -mod=vendor -buildvcs=false -trimpath \
  -tags=selinux,notest,grpcnotrace -ldflags="$(cat "$work/src/ldflags")" \
  -o "$work/kube-proxy" ./cmd/vk8s-multicall
cd "$work"
unset VK8S_LOCAL_PROXY KUBECONFIG
export HOME=$work
for app in kubeadm kubelet kube-apiserver kube-controller-manager kube-scheduler kubectl; do
  ln -s kube-proxy "$app"
  "./$app" --help > /dev/null
done
test "$(./kube-proxy --version)" = "Kubernetes v1.36.6"
cat >config.yaml <<'YAML'
apiVersion: kubeadm.k8s.io/v1beta4
kind: InitConfiguration
localAPIEndpoint:
  advertiseAddress: 10.0.2.15
nodeRegistration:
  name: solo
  criSocket: unix:///run/containerd/containerd.sock
---
apiVersion: kubeadm.k8s.io/v1beta4
kind: ClusterConfiguration
kubernetesVersion: v1.36.6
controlPlaneEndpoint: 10.0.2.15:6443
networking:
  podSubnet: 10.244.0.0/16
YAML
render_proxy() {
  ./kubeadm init phase addon kube-proxy --config config.yaml --print-manifest
}
render_proxy > stock
VK8S_LOCAL_PROXY=v1 render_proxy > local
VK8S_LOCAL_PROXY=unknown render_proxy > other
cmp stock other
grep -q 'image: registry.k8s.io/kube-proxy:v1.36.6$' stock
grep -q 'image: registry.k8s.io/pause:3.10.2$' local
grep -q 'imagePullPolicy: Never$' local
grep -q 'path: /var/lib/vcluster/bin/kubelet$' local
grep -q 'mountPath: /usr/local/bin/kube-proxy$' local
grep -q 'runAsUser: 0$' local
grep -q 'runAsGroup: 0$' local
sed '/^kind: DaemonSet$/,$d' stock > bootstrap
sed '/^kind: DaemonSet$/,$d' local | cmp bootstrap -
echo 'imageRepository: example.invalid' >>config.yaml
VK8S_LOCAL_PROXY=v1 render_proxy > custom
grep -q 'image: example.invalid/kube-proxy:v1.36.6$' custom
echo 'PASS seven commands, kubeadm bootstrap objects, local proxy and stock fallback'
