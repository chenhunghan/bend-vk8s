import Base
import ./plan.bend as P

# A managed solo guest can run the exact guest proxy from the kubelet
# executable. Keep the upstream image for other versions and workers.
def LocalProxy.addon() -> String:
  P.Plan.bin() ++ "/kubeadm init phase addon kube-proxy --config " ++ P.Plan.data()
  ++ "/kubeadm.yaml --kubeconfig " ++ P.Plan.p("super-admin.conf")

def LocalProxy.matches(prog: String, args: +List<String>) -> Bool:
  match args:
    case ["init", "phase", "addon", "kube-proxy", "--config", cfg, "--kubeconfig", kc]:
      String.eq(prog, P.Plan.bin() ++ "/kubeadm") && String.eq(cfg, P.Plan.data() ++ "/kubeadm.yaml")
        && String.eq(kc, P.Plan.p("super-admin.conf"))
    case _:
      False{}

def LocalProxy.stock(enabled: Bool) -> String:
  match enabled:
    case False{}:
      ""
    case True{}:
      "unset VK8S_LOCAL_PROXY; " ++ LocalProxy.addon() ++ " || exit 1; "

# Run only after deciding to use the bridge. The version probe uses the
# same basename as the container mount. Older launchers reject that name.
def LocalProxy.start(enabled: Bool) -> String:
  match enabled:
    case False{}:
      ""
    case True{}:
      "stock_proxy() { " ++ LocalProxy.stock(True{}) ++ "exit 0; }\n"
      ++ "for f in /assets/guest/usr/sbin/xtables-nft-multi /assets/guest/usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1; do [ -x \"$f\" ] || stock_proxy; done\n"
      ++ "[ -d /assets/guest/usr/lib/aarch64-linux-gnu/xtables ] || stock_proxy\n"
      ++ "/bin/busybox ln -s " ++ P.Plan.bin() ++ "/kubelet /run/kube-proxy || stock_proxy\n"
      ++ "v=$(/run/kube-proxy --version) || stock_proxy\n"
      ++ "[ \"$v\" = 'Kubernetes v1.36.6' ] || stock_proxy\n"
      ++ "VK8S_LOCAL_PROXY=v1 " ++ LocalProxy.addon() ++ " || stock_proxy\n"
      ++ "k -n kube-system rollout status daemonset/kube-proxy --timeout=45s || stock_proxy\n"
      ++ "echo v1 > /run/vk8s-local-proxy || stock_proxy\n"

# The host waits on the existing local-pods marker. Restore the regular
# DaemonSet before enabling Flannel or admitting a worker with other assets.
def LocalProxy.expand() -> String:
  "if [ -s /run/vk8s-local-proxy ]; then\n  " ++ LocalProxy.stock(True{})
  ++ "k -n kube-system rollout status daemonset/kube-proxy --timeout=$rollout_timeout || exit 1\n"
  ++ "  /bin/busybox rm /run/vk8s-local-proxy || exit 1\nfi\n"
