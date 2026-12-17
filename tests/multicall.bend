import Base
import ../src/guest/firewall.bend as F
import ../src/guest/multicall.bend as M

def verify(name: String, ok: Bool) -> IO(Unit):
  IO.print(Bool.pick(String, ok, "PASS ", "FAIL ") ++ name)

def main() -> IO(Unit):
  do IO<Unit>:
    +control : String = M.Multi.launcher(False{})
    +worker : String = M.Multi.launcher(True{})
    verify("upstream entry retains comments and body", String.eq(
      M.Multi.adapt("// main\npackage main\n\nfunc main() {\n  run()\n}\n", 2),
      "// main\npackage entry2\n\nfunc Main() {\n  run()\n}\n"))
    verify("reject duplicate package", String.is_empty(M.Multi.adapt("package main\npackage main\nfunc main() {\n}\n", 0)))
    verify("control command order", String.contains(control, "case \"kubectl\": entry3.Main()"))
    verify("node command order", String.contains(worker, "case \"kubeadm\": entry1.Main()"))
    verify("role separation", Bool.not(String.contains(control, "kubelet") || String.contains(worker, "kubectl")))
    verify("unknown invocation exits 64", String.contains(worker, "default: os.Exit(64)"))
    verify("shared controller protocol only on the control plane",
      String.contains(control, "--vk8s-paired-v1") && Bool.not(String.contains(worker, "--vk8s-paired-v1")))
    verify("one signal handler for the shared process", U32.is_eq(
      M.Multi.count(String.lines(control), "\tctx := server.SetupSignalContext()"), 1))
    verify("upstream metadata", String.contains(M.Multi.ldflags(False{}), "k8s.io/client-go/pkg/version.gitMinor=36"))
    verify("worker uses internal linker", String.contains(M.Multi.ldflags(True{}), "-linkmode=internal"))
    +both : String = M.Multi.launcher_for(True{}, True{})
    verify("combined kubelet and kubeadm dispatch", String.contains(both, "case \"kubelet\": entry4.Main()") && String.contains(both, "case \"kubeadm\": entry5.Main()"))
    verify("combined controller protocol and kubectl", String.contains(both, "--vk8s-paired-v1") && String.contains(both, "case \"kubectl\": entry3.Main()"))
    +router : String = M.Multi.router_launcher()
    verify("combined network policy dispatch and proxy", String.contains(router, "case \"kube-router\": entry7.Main()")
      && String.contains(router, "case \"kube-proxy\": entry6.Main()"))
    +dns : String = M.Multi.dns_launcher()
    verify("shared DNS registers all plugins and dispatches once",
      String.contains(dns, "_ \"github.com/coredns/coredns/core/plugin\"") &&
      U32.is_eq(M.Multi.count(String.lines(dns), "case \"coredns\": coremain.Run()"), 1))
    verify("DNS preserves the shared command indices and controller protocol",
      String.contains(dns, "case \"kube-proxy\": entry6.Main()") && String.contains(dns, "case \"kube-router\": entry7.Main()") &&
      String.contains(dns, "--vk8s-paired-v1") && String.contains(dns, "default: os.Exit(64)"))
    verify("existing launchers keep their original imports",
      Bool.not(String.contains(router, "coredns") || String.contains(worker, "coredns") || String.contains(control, "coredns")))
    verify("independent commands do not embed the router",
      Bool.not(String.contains(control, "kube-router") || String.contains(worker, "kube-router")))
    verify("network policy command propagates errors", String.eq(
      F.Firewall.entry("func Main() error {\n\tif err := Main(); err != nil {\n"),
      "func run() error {\n\tpflag.CommandLine = pflag.NewFlagSet(os.Args[0], pflag.ExitOnError)\n\tif err := run(); err != nil {\n"))
    +build : String = String.join(M.Multi.build([], ".", "combined", True{}, True{}), " ")
    verify("combined build keeps kubectl and node linker", String.contains(build, "-linkmode=internal") && Bool.not(String.contains(build, "node.json")))
    verify("combined build includes the pinned DNS overlay",
      String.contains(build, "-overlay=../dns/overlay.json") && String.contains(build, ",datadog.no_waf"))
    verify("combined build keeps standard library inlining",
      String.contains(build, " -gcflags=all=-l -gcflags=std= -o combined "))
    +worker_build : String = String.join(M.Multi.build([], ".", "worker", True{}, False{}), " ")
    verify("independent worker keeps its CLI overlay and compiler defaults",
      String.contains(worker_build, "-overlay=") && Bool.not(String.contains(worker_build, "-gcflags")))
    verify("independent control plane keeps compiler defaults",
      Bool.not(String.contains(String.join(M.Multi.build([], ".", "control", False{}, False{}), " "), "-gcflags")))
