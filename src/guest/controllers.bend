import Base
import ./supervise.bend as S
import ./plan.bend as P

# A matching guest disk advertises this private invocation protocol.
# Older disks, workers and classic mode keep their ordinary command lines.
def Pair.enabled(control: Bool, marker: String) -> Bool:
  control && String.eq(marker, "vk8s-paired-v1\n")

def Pair.active(+name: String, args: +List<String>) -> Bool:
  match args:
    case Con{flag, rest}:
      String.eq(name, "kube-controller-manager") && String.eq(flag, "--vk8s-paired-v1")
    case Nil{}:
      False{}

# Keep the sum of the two soft Go memory limits when sharing one heap.
def Pair.env(+name: String, args: +List<String>) -> +List<String>:
  Bool.pick(+List<String>, Pair.active(name, args),
    P.Plan.go_env.words(P.GoEnv{name, "50", "384MiB"}), P.Plan.go_env(name))

# Initial boot already waits for the local API listener. During a
# certificate rotation the old API process can drain for a minute
# after closing it. Recheck only on a due paired restart.
def Pair.probe(s: S.Svc) -> Bool:
  match s:
    case S.Svc{name, p, args, l, pid, r, due}:
      Bool.not(U32.is_zero(r)) && Pair.active(name, args)

# Retain the restart count and defer only this entry until the next
# supervisor tick. Other due services (including the API) must run.
def Pair.later(s: S.Svc, now: Nat) -> S.Svc:
  match s:
    case S.Svc{+name, p, +args, l, pid, r, due}:
      S.Svc{name, p, args, l, pid, r,
        Bool.pick(Nat, Pair.active(name, args), Nat.add(now, 1000n), due)}

def Pair.defer(svcs: +List<S.Svc>, +now: Nat) -> +List<S.Svc>:
  match svcs:
    case Nil{}:
      []
    case Con{s, t}:
      Con{Pair.later(s, now), Pair.defer(t, now)}

def Pair.same(a: +List<String>, b: +List<String>) -> Bool:
  match a b:
    case Nil{} Nil{}:
      True{}
    case Con{x, xs} Con{y, ys}:
      String.eq(x, y) && Pair.same(xs, ys)
    case _ _:
      False{}

# Keep the controller manager name for idle stop/wake and certificate
# rotation. The separator is internal. Neither flag vector is reparsed
# by a shell, and component-specific overrides always run separately.
def Pair.join(ok: Bool, prog: String, manager: +List<String>, scheduler: +List<String>, rest: +List<P.Step>, original: +List<P.Step>) -> +List<P.Step>:
  match ok:
    case False{}:
      original
    case True{}:
      +args : +List<String> = Con{"--vk8s-paired-v1", List.append(&2, String, manager, Con{"--", scheduler})}
      Con{P.Daemon{"kube-controller-manager", prog, args}, rest}

def Pair.try(c: P.Cfg, +first: P.Step, +second: P.Step, +rest: +List<P.Step>) -> +List<P.Step>:
  match first second:
    case P.Daemon{n, +m, +ma} P.Daemon{t, s, +sa}:
      left right = Pair.same(ma, P.Plan.controller_manager_args.v2(c)) Pair.same(sa, P.Plan.scheduler_args.v2())
      +names = String.eq(n, "kube-controller-manager") && String.eq(t, "kube-scheduler")
      +paths = String.eq(m, P.Plan.bin() ++ "/kube-controller-manager") && String.eq(s, P.Plan.bin() ++ "/kube-scheduler")
      Pair.join(left && right && names && paths, m, ma, sa, rest, Con{first, Con{second, rest}})
    case _ _:
      Con{first, Con{second, rest}}

def Pair.next(c: P.Cfg, first: P.Step, +tail: +List<P.Step>) -> +List<P.Step>:
  match tail:
    case Nil{}:
      [first]
    case Con{second, rest}:
      Pair.try(c, first, second, rest)

def Pair.manager(step: P.Step) -> Bool:
  match step:
    case P.Daemon{name, prog, args}:
      String.eq(name, "kube-controller-manager")
    case _:
      False{}

def Pair.pick(hit: Bool, c: P.Cfg, +first: P.Step, tail: +List<P.Step>, more: +List<P.Step>) -> +List<P.Step>:
  match hit:
    case True{}:
      Pair.next(c, first, tail)
    case False{}:
      Con{first, more}

def Pair.plan(+on: Bool, +c: P.Cfg, +steps: +List<P.Step>) -> +List<P.Step>:
  match on steps:
    case True{} Con{+h, +t}:
      Pair.pick(Pair.manager(h), c, h, t, Pair.plan(on, c, t))
    case _ _:
      steps
