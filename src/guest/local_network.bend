import Base
import ./local_proxy.bend as X
import ./local_dns.bend as D
import ./plan.bend as P

# A managed VM with one local kubelet needs no inter-node routes.
# Preserve the stock host-local allocation namespace and the bridge
# for the entire boot, including after the first worker joins.
def LocalNet.conflist() -> String:
  "{\"cniVersion\":\"1.0.0\",\"name\":\"cbr0\",\"plugins\":["
  ++ "{\"type\":\"bridge\",\"bridge\":\"cni0\",\"isGateway\":true,\"isDefaultGateway\":true,\"hairpinMode\":true,"
  ++ "\"ipam\":{\"type\":\"host-local\",\"ranges\":[[{\"subnet\":\"10.244.0.0/24\"}]],"
  ++ "\"routes\":[{\"dst\":\"10.244.0.0/16\"}]}},"
  ++ "{\"type\":\"portmap\",\"capabilities\":{\"portMappings\":true}}]}"

def LocalNet.prefix() -> String:
  "k() { " ++ P.Plan.bin() ++ "/kubectl --kubeconfig " ++ P.Plan.p("super-admin.conf") ++ " \"$@\"; }\n"
  ++ "manifest=/etc/vk8s/flannel.yaml\n"
  ++ "marker=" ++ P.Plan.host_dir() ++ "/local-pods-v1\n"
  ++ "conf=/etc/cni/net.d/05-vk8s.conflist\n"

# The generated selector contradicts the required Linux affinity.
# Keep the DaemonSet object for upgrades and certificate rotation.
# Reapplying the original manifest removes our selector. Never
# suspend a previously active DaemonSet on a subsequent cold boot.
def LocalNet.setup_with(+proxy: Bool) -> String:
  LocalNet.prefix()
  ++ "stock() { " ++ X.LocalProxy.stock(proxy) ++ "k apply -f \"$manifest\"; exit $?; }\n"
  # The kubelet and controller manager register and allocate asynchronously.
  # Wait only for this node, then check the complete topology again.
  ++ "name=$(/bin/busybox hostname) || stock\n"
  ++ "k wait --for=create --for='jsonpath={.spec.podCIDR}' --timeout=30s \"node/$name\" || stock\n"
  ++ "nodes=$(k get nodes -o 'jsonpath={range .items[*]}{.metadata.name}={.spec.podCIDR};{end}') || stock\n"
  ++ "[ \"$nodes\" = \"$name=10.244.0.0/24;\" ] || stock\n"
  ++ "ds=$(k -n kube-flannel get daemonset kube-flannel-ds --ignore-not-found -o 'jsonpath={.metadata.name}={.spec.template.spec.nodeSelector.kubernetes\\.io/os}') || stock\n"
  ++ "case \"$ds\" in ''|kube-flannel-ds=vk8s-deferred) ;; *) stock ;; esac\n"
  ++ "for plugin in bridge host-local portmap; do [ -x /opt/cni/bin/$plugin ] || stock; done\n"
  ++ "for f in /etc/cni/net.d/*.conf /etc/cni/net.d/*.conflist /etc/cni/net.d/*.json; do [ ! -e \"$f\" ] || stock; done\n"
  ++ "tmp=/run/vk8s-deferred.yaml\n"
  ++ "/bin/busybox sed 's/^      affinity:$/      nodeSelector: {kubernetes.io\\/os: vk8s-deferred}\\n      affinity:/' \"$manifest\" > \"$tmp\" || stock\n"
  ++ "/bin/busybox grep -q 'nodeSelector: .*vk8s-deferred' \"$tmp\" || stock\n"
  ++ "printf '%s\\n' " ++ P.Plan.sh_quote(LocalNet.conflist()) ++ " > \"$conf.tmp\" || stock\n"
  ++ "k apply -f \"$tmp\" || stock\n"
  ++ "/usr/sbin/iptables -w -t nat -A POSTROUTING -s 10.244.0.0/24 ! -d 10.244.0.0/16 -o eth0 -j MASQUERADE || stock\n"
  ++ "echo local-pods-v1 > \"$marker\" || stock\n"
  ++ "/bin/busybox mv \"$conf.tmp\" \"$conf\" || exit 1\n"
  ++ X.LocalProxy.start(proxy)

def LocalNet.setup() -> String:
  LocalNet.setup_with(False{})

# PID 1 handles this through the same serialized request path as
# certificate rotation. The marker remains on failure for safe retries.
def LocalNet.activate() -> String:
  LocalNet.prefix()
  ++ "[ -s \"$conf\" ] || exit 1\n"
  # Both PID 1 and the host allow 600s. Leave at least 120s for API
  # calls after the sequential rollouts and 30s subnet wait.
  ++ "rollout_timeout=210s\nif [ -s /run/vk8s-local-dns ]; then rollout_timeout=150s; fi\n"
  ++ D.LocalDns.expand()
  ++ X.LocalProxy.expand()
  ++ "k apply -f \"$manifest\" && "
  ++ "k -n kube-flannel rollout status daemonset/kube-flannel-ds --timeout=$rollout_timeout || exit 1\n"
  ++ "for i in $(/bin/busybox seq 1 30); do if [ -s /run/flannel/subnet.env ]; then /bin/busybox rm \"$marker\"; exit $?; fi; /bin/busybox sleep 1; done\nexit 1\n"

def LocalNet.apply(prog: String, args: +List<String>) -> Bool:
  match args:
    case ["--kubeconfig", kc, "apply", "-f", "/etc/vk8s/flannel.yaml"]:
      String.eq(prog, P.Plan.bin() ++ "/kubectl") && String.eq(kc, P.Plan.p("super-admin.conf"))
    case _:
      False{}

def LocalNet.pick(hit: Bool, s: P.Step) -> P.Step:
  match hit:
    case True{}:
      P.Plan.bb(["sh", "-c", LocalNet.setup()])
    case False{}:
      s

def LocalNet.step(s: P.Step) -> P.Step:
  match s:
    case P.Run{+prog, +args}:
      LocalNet.pick(LocalNet.apply(prog, args), P.Run{prog, args})
    case other:
      other

# Defer only a matching kubeadm invocation with a later Flannel apply.
# A custom plan missing either half keeps its original addon step.
def LocalNet.has_apply(steps: +List<P.Step>) -> Bool:
  match steps:
    case Nil{}:
      False{}
    case Con{P.Run{prog, args}, t}:
      LocalNet.apply(prog, args) || LocalNet.has_apply(t)
    case Con{_, t}:
      LocalNet.has_apply(t)

def LocalNet.defer(s: P.Step, rest: +List<P.Step>) -> Bool:
  match s:
    case P.Run{prog, args}:
      X.LocalProxy.matches(prog, args) && LocalNet.has_apply(rest)
    case _:
      False{}

def LocalNet.bridge(s: P.Step) -> Bool:
  match s:
    case P.Run{prog, args}:
      LocalNet.apply(prog, args)
    case _:
      False{}

def LocalNet.emit(skip: Bool, install: Bool, s: P.Step, rest: +List<P.Step>) -> +List<P.Step>:
  match skip install:
    case True{} _:
      rest
    case False{} True{}:
      Con{P.Plan.bb(["sh", "-c", LocalNet.setup_with(True{})]), rest}
    case False{} False{}:
      Con{LocalNet.step(s), rest}

def LocalNet.pending(steps: +List<P.Step>, +proxy: Bool) -> +List<P.Step>:
  match steps:
    case Nil{}:
      []
    case Con{+h, +t}:
      +skip = Bool.not(proxy) && LocalNet.defer(h, t)
      +install = proxy && LocalNet.bridge(h)
      LocalNet.emit(skip, install, h, LocalNet.pending(t, skip || (proxy && Bool.not(install))))

def LocalNet.plan(enabled: Bool, steps: +List<P.Step>) -> +List<P.Step>:
  match enabled:
    case True{}:
      LocalNet.pending(steps, False{})
    case False{}:
      steps

def LocalNet.request(classic: Bool, action: String, normal: +List<P.Step>) -> +List<P.Step>:
  match classic action:
    case False{} "local-pods-expand-v1":
      [P.Plan.bb(["sh", "-c", LocalNet.activate()])]
    case _ _:
      normal
