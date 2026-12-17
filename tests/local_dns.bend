import Base
import ../src/guest/local_dns.bend as D
import ../src/guest/plan.bend as P
import ../src/guest/coredns.bend as C

def T.steps(body: String, kc: String) -> +List<P.Step>:
  [P.Write{"/etc/vk8s/coredns.yaml", body}, P.Run{P.Plan.bin() ++ "/kubectl",
    ["--kubeconfig", kc, "apply", "-f", "/etc/vk8s/coredns.yaml"]}, P.Log{"after"}]

def T.changed(steps: +List<P.Step>) -> Bool:
  match steps:
    case [P.Write{a, _}, P.Write{b, _}, P.Write{c, _}, P.Run{_, _}, P.Log{tail}]:
      String.eq(a, "/etc/vk8s/coredns.yaml") && String.eq(b, "/run/vk8s-stock-deployment.yaml") &&
        String.eq(c, "/run/vk8s-dns.yaml") && String.eq(tail, "after")
    case _:
      False{}

def T.check(name: String, ok: Bool) -> IO(Unit):
  IO.print(Bool.pick(String, ok, "PASS ", "FAIL ") ++ name)

def T.checks() -> IO(Unit):
  do IO<Unit>:
    +m : String = "coredns-1.14.2-arm64-v1\n"
    +body : String = C.Coredns.default_manifest()
    +kc : String = P.Plan.p("super-admin.conf")
    T.check("only managed clusters with a matching marker", D.LocalDns.enabled(True{}, m) &&
      Bool.not(D.LocalDns.enabled(False{}, m)) && Bool.not(D.LocalDns.enabled(True{}, "")) &&
      Bool.not(D.LocalDns.enabled(True{}, m ++ "other")))
    T.check("matched default install", T.changed(D.LocalDns.plan(True{}, T.steps(body, kc))))
    T.check("preserve disabled plan", Bool.not(T.changed(D.LocalDns.plan(False{}, T.steps(body, kc)))))
    T.check("preserve other kubeconfig", Bool.not(T.changed(D.LocalDns.plan(True{}, T.steps(body, "custom")))))
    T.check("preserve custom manifest", Bool.not(T.changed(D.LocalDns.plan(True{}, T.steps(body ++ "# custom", kc)))))

def T.run(args: List<String>) -> IO(Unit):
  match args:
    case [_, "start"]:
      IO.print(D.LocalDns.start())
    case [_, "check"]:
      IO.print(D.LocalDns.check())
    case [_, "expand"]:
      IO.print(D.LocalDns.expand())
    case [_, "stock"]:
      IO.print(C.Coredns.default_manifest())
    case [_, "restore"]:
      IO.print(D.LocalDns.deployment())
    case [_, "local"]:
      IO.print(D.LocalDns.render(C.Coredns.default_manifest()))
    case _:
      T.checks()

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    T.run(args)
