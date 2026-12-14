import Base
import ../src/guest/local_network.bend as L
import ../src/guest/plan.bend as P
import ../src/guest/netpol.bend as N

def T.check(name: String, ok: Bool) -> IO(Unit):
  IO.print(Bool.pick(String, ok, "PASS ", "FAIL ") ++ name)

def T.has(ss: +List<P.Step>, +needle: String) -> Bool:
  match ss:
    case Nil{}:
      False{}
    case Con{P.Run{_, args}, t}:
      String.contains(String.join(args, " "), needle) || T.has(t, needle)
    case Con{_, t}:
      T.has(t, needle)

def T.direct(ss: +List<P.Step>) -> Bool:
  match ss:
    case Nil{}:
      False{}
    case Con{P.Run{_, ["init", "phase", "addon", "kube-proxy", _, _, _, _]}, _}:
      True{}
    case Con{_, t}:
      T.direct(t)

def T.checks() -> IO(Unit):
  do IO<Unit>:
    +c : P.Cfg = P.Plan.default_cfg("solo", 6443, False{})
    +steps : +List<P.Step> = P.Plan.with_gvisor(False{}, N.Netpol.with_cfg.v2(True{}, c, P.Plan.node(c)))
    +local : +List<P.Step> = L.LocalNet.plan(True{}, steps)
    T.check("bridge replaces the stock apply in the VM boot plan", T.has(local, "05-vk8s.conflist") &&
      Bool.not(T.has(local, "apply -f /etc/vk8s/flannel.yaml")))
    T.check("managed plan installs the shared proxy after choosing the bridge", T.has(local, "VK8S_LOCAL_PROXY=v1"))
    T.check("managed plan does not pull the upstream image first", T.direct(steps) && Bool.not(T.direct(local)))
    T.check("ordinary boot leaves kubeadm alone", Bool.not(T.has(L.LocalNet.plan(False{}, steps), "VK8S_LOCAL_PROXY")))
    T.check("CoreDNS still applied", T.has(local, "apply -f /etc/vk8s/coredns.yaml"))
    T.check("ordinary boot still applies Flannel", T.has(L.LocalNet.plan(False{}, steps), "apply -f /etc/vk8s/flannel.yaml"))
    T.check("non-admin kubeconfig left alone", Bool.not(L.LocalNet.apply(P.Plan.bin() ++ "/kubectl",
      ["--kubeconfig", "another", "apply", "-f", "/etc/vk8s/flannel.yaml"])))
    T.check("expansion waits for Flannel", T.has(L.LocalNet.request(False{}, "local-pods-expand-v1", []), "rollout status"))
    T.check("classic does not expand", List.is_empty(&2, P.Step, L.LocalNet.request(True{}, "local-pods-expand-v1", [])))
    T.check("other requests pass through", T.has(L.LocalNet.request(False{}, "certs-rotate", [P.Plan.bb(["existing"])]), "existing"))

def T.run(args: List<String>) -> IO(Unit):
  match args:
    case [_, "proxy"]:
      IO.print(L.LocalNet.setup_with(True{}))
    case [_, "setup"]:
      IO.print(L.LocalNet.setup())
    case [_, "activate"]:
      IO.print(L.LocalNet.activate())
    case _:
      T.checks()

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    T.run(args)
