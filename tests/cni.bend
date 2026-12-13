import Base
import ../src/guest/cni.bend as C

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
