import Base
import ../src/guest/controllers.bend as C
import ../src/guest/supervise.bend as S
import ../src/guest/plan.bend as P

def T.check(name: String, ok: Bool) -> IO(Unit):
  IO.print(Bool.pick(String, ok, "PASS ", "FAIL ") ++ name)

def T.steps(+ma: +List<String>, +sa: +List<String>) -> +List<P.Step>:
  [P.Log{"ready"},
   P.Daemon{"kube-controller-manager", P.Plan.bin() ++ "/kube-controller-manager", ma},
   P.Daemon{"kube-scheduler", P.Plan.bin() ++ "/kube-scheduler", sa},
   P.Log{"next"}]

def T.merged(ss: +List<P.Step>, ma: +List<String>, sa: +List<String>) -> Bool:
  match ss:
    case [P.Log{a}, P.Daemon{n, p, args}, P.Log{b}]:
      String.eq(a, "ready") && String.eq(b, "next") && String.eq(n, "kube-controller-manager")
        && String.eq(p, P.Plan.bin() ++ "/kube-controller-manager")
        && C.Pair.same(args, Con{"--vk8s-paired-v1", List.append(&2, String, ma, Con{"--", sa})})
    case _:
      False{}

def T.separate(ss: +List<P.Step>, ma: +List<String>, sa: +List<String>) -> Bool:
  match ss:
    case [P.Log{a}, P.Daemon{n, p, x}, P.Daemon{m, q, y}, P.Log{b}]:
      String.eq(n, "kube-controller-manager") && String.eq(m, "kube-scheduler")
        && C.Pair.same(x, ma) && C.Pair.same(y, sa)
    case _:
      False{}

def T.due(m: Maybe<&2, S.Svc>, name: String) -> Bool:
  match m:
    case None{}:
      False{}
    case Some{s}:
      String.eq(S.Sup.name(s), name)

def main() -> IO(Unit):
  do IO<Unit>:
    +c : P.Cfg = P.Plan.default_cfg("demo", 6443, False{})
    +ma : +List<String> = P.Plan.controller_manager_args.v2(c)
    +sa : +List<String> = P.Plan.scheduler_args.v2()
    +mc : +List<String> = Con{"--profiling=false", ma}
    +sc : +List<String> = Con{"--v=2", sa}
    T.check("only the exact marker enables pairing", C.Pair.enabled(True{}, "vk8s-paired-v1\n")
      && Bool.not(C.Pair.enabled(True{}, "vk8s-paired-v2\n")))
    T.check("stock flags share a process and keep boundaries", T.merged(C.Pair.plan(True{}, c, T.steps(ma, sa)), ma, sa))
    T.check("older disk keeps both services", T.separate(C.Pair.plan(False{}, c, T.steps(ma, sa)), ma, sa))
    T.check("manager override keeps both services", T.separate(C.Pair.plan(True{}, c, T.steps(mc, sa)), mc, sa))
    T.check("scheduler override keeps both services", T.separate(C.Pair.plan(True{}, c, T.steps(ma, sc)), ma, sc))
    T.check("combined soft limit", C.Pair.same(C.Pair.env("kube-controller-manager", ["--vk8s-paired-v1"]), ["GOGC=50", "GOMEMLIMIT=384MiB"]))
    T.check("standalone environment", C.Pair.same(C.Pair.env("kube-controller-manager", ma), P.Plan.go_env("kube-controller-manager")))
    +manager : S.Svc = S.Svc{"kube-controller-manager", "/p", ["--vk8s-paired-v1"], "", 0, 1, 0n}
    +api : S.Svc = S.Svc{"kube-apiserver", "/api", [], "", 0, 1, 0n}
    +later : +List<S.Svc> = C.Pair.defer([manager, api], 3n)
    T.check("only the shared restart probes the API", C.Pair.probe(manager) && Bool.not(C.Pair.probe(api))
      && Bool.not(C.Pair.probe(S.Sup.svc("kube-controller-manager", "/p", ["--vk8s-paired-v1"], "", 0n))))
    T.check("the API can start while controllers wait", T.due(S.Sup.next_due(later, 3n), "kube-apiserver"))
    T.check("the next tick retries controllers", T.due(S.Sup.next_due(later, 1003n), "kube-controller-manager"))
