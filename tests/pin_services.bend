import Base
import ../src/cli/cli.bend as C
import ../src/guest/plan.bend as P

# VM placement is opt-in. The container runtime passes its affinity to
# workload processes, so keep it and the snapshotter unrestricted.
def T.check(name: String, ok: Bool) -> IO(Unit):
  IO.print(Bool.pick(String, ok, "PASS ", "FAIL ") ++ name)

def T.flags(setting: String, flags: +List<String>, expected: String) -> Bool:
  String.eq(String.join(C.Cli.pin_flags(setting, flags), "|"), expected)

def main() -> IO(Unit):
  do IO<Unit>:
    +boot : +List<String> = ["--cpus", "2", "--cmdline", "quiet"]
    T.check("default", T.flags("", boot, "--cpus|2|--cmdline|quiet"))
    T.check("explicit", T.flags("1", boot, "--cpus|2|--cmdline|quiet VK8S_PIN_SERVICES=1"))
    T.check("ignore other values", T.flags("1 x=y", boot, "--cpus|2|--cmdline|quiet"))
    T.check("preserve override", T.flags("1", ["--cmdline", "VK8S_PIN_SERVICES=0 quiet"], "--cmdline|VK8S_PIN_SERVICES=0 quiet"))
    T.check("restore", T.flags("1", ["--restore", "snap"], "--restore|snap"))
    T.check("no default pin", Bool.not(P.Plan.pin_service("", "kine")))
    T.check("disabled", Bool.not(P.Plan.pin_service("0", "kubelet")))
    T.check("API", P.Plan.pin_service("1", "kube-apiserver"))
    T.check("controller", P.Plan.pin_service("1", "kube-controller-manager"))
    T.check("scheduler", P.Plan.pin_service("1", "kube-scheduler"))
    T.check("kubelet", P.Plan.pin_service("1", "kubelet"))
    T.check("kine", P.Plan.pin_service("1", "kine"))
    T.check("etcd", Bool.not(P.Plan.pin_service("1", "etcd")))
    T.check("runtime", Bool.not(P.Plan.pin_service("1", "containerd")))
    T.check("snapshotter", Bool.not(P.Plan.pin_service("1", P.Plan.snapshotter_name())))
