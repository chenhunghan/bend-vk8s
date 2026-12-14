import Base
import ../src/guest/cni.bend as C
import ../src/guest/firewall.bend as F

def verify(name: String, ok: Bool) -> IO(Unit):
  IO.print(Bool.pick(String, ok, "PASS ", "FAIL ") ++ name)

def main() -> IO(Unit):
  do IO<Unit>:
    +launcher : String = C.Cni.launcher()
    verify("bridge dispatch", String.contains(launcher, "case \"bridge\": entry0.Main()"))
    verify("host-local dispatch", String.contains(launcher, "case \"host-local\": entry1.Main()"))
    verify("loopback dispatch", String.contains(launcher, "case \"loopback\": entry2.Main()"))
    verify("portmap dispatch", String.contains(launcher, "case \"portmap\": entry3.Main()"))
    verify("exact bundle", C.Cni.exact("bin\n", "bridge\nhost-local\nloopback\nportmap\n"))
    verify("custom directory", Bool.not(C.Cni.exact("bin\nextra\n", "bridge\nhost-local\nloopback\nportmap\n")))
    verify("helper package", String.eq(C.Cni.adapt("package main\nfunc dns() {}\n", 1, False{}), "package entry1\nfunc dns() {}\n"))
    verify("missing main", String.is_empty(C.Cni.adapt("package main\n", 2, True{})))
    verify("unexpected main", String.is_empty(C.Cni.adapt("package main\nfunc main() {\n}\n", 2, False{})))
    # The unstripped members of the pinned ARM64 v1.36.6 and v2.12.0 archives.
    +bridge : String = "35132ed8c8487372ae808e47cf751978879882834c6d5875a1a6c626a0bc05ba"
    verify("original bridge", C.Cni.known("bridge", bridge ++ "  bridge"))
    verify("wrong plugin name", Bool.not(C.Cni.known("portmap", bridge ++ "  portmap")))
    verify("reject extra digest digit", Bool.not(C.Cni.known("bridge", bridge ++ "0  bridge")))
    verify("original host-local", C.Cni.known("host-local", "b1d68ea8f0bbd89bf66d1ae413f20fcf78e954a85397d1638d1ee864807cf405  host-local"))
    verify("original loopback", C.Cni.known("loopback", "4234e86e220b3e011796e167f049827ddcbd882e21e1cd88b25521d1753b9f64  loopback"))
    verify("original portmap", C.Cni.known("portmap", "9d41b9e34eed0dbe0e99763c4b56297430c3c61127120d645b61ddc49dee64ca  portmap"))
    +router : String = "17a19f5f3cb3ab840918cd9365e2bd8675eb20833e5a48a3d531317478abc324"
    verify("original router", F.Firewall.known(router ++ "  kube-router"))
    verify("stripped router", F.Firewall.known("819392fc4ad4574ce7239a57756a97473df282f78562f2615f19b2a1ef0a7b41  kube-router"))
    verify("reject wrong router digest", Bool.not(F.Firewall.known(router ++ "0  kube-router")))
