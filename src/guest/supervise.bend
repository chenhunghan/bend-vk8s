import Base

# The supervisor's decisions, pure. vk8s is PID 1 and keeps the cluster's
# daemons running as vcluster standalone's systemd unit does for vcluster
# (Restart=always, RestartSec=5s): a daemon that exits is started again
# 5 s later. Exits of processes it did not start (orphans reparented to
# PID 1, such as containerd shims) change nothing.

type Svc is Data:
  # pid 0: not running; due: when to start it (ms, the IO clock)
  Svc{name: String, prog: String, args: +List<String>, log: String, pid: U32, restarts: U32, due: Nat}

def Sup.restart_ms() -> Nat:
  5000n

# A new daemon, to be started now.
def Sup.svc(+name: String, +prog: String, args: +List<String>, +log: String, +now: Nat) -> Svc:
  Svc{name, prog, args, log, 0, 0, now}

def Sup.exited.match(hit: Bool, +n: String, +prog: String, args: +List<String>, +log: String, +p: U32, +r: U32,
  +due: Nat, +now: Nat) -> Svc:
  match hit:
    case True{}:
      Svc{n, prog, args, log, 0, (r + 1 : U32), Nat.add(now, Sup.restart_ms())}
    case False{}:
      Svc{n, prog, args, log, p, r, due}

def Sup.exited.one(s: Svc, +pid: U32, +now: Nat) -> Svc:
  match s:
    case Svc{+n, +prog, +args, +log, +p, +r, +due}:
      Sup.exited.match(Bool.and(U32.is_eq(p, pid), Bool.not(U32.is_eq(p, 0))), n, prog, args, log, p, r, due, now)

# Handle the exit of process `pid` at time `now`.
def Sup.exited(svcs: +List<Svc>, +pid: U32, +now: Nat) -> +List<Svc>:
  match svcs:
    case Nil{}:
      Nil{}
    case Con{s, rest}:
      Con{Sup.exited.one(s, pid, now), Sup.exited(rest, pid, now)}

# Is this daemon to be started at `now`?
def Sup.is_due(s: Svc, +now: Nat) -> Bool:
  match s:
    case Svc{+n, +prog, +args, +log, +p, +r, +due}:
      Bool.and(U32.is_eq(p, 0), Nat.is_le(due, now))

def Sup.next_due.pick(due: Bool, +s: Svc, later: Maybe<&2, Svc>) -> Maybe<&2, Svc>:
  match due:
    case True{}:
      Some{s}
    case False{}:
      later

# The first daemon due at `now`, if any (its name).
def Sup.next_due(svcs: +List<Svc>, +now: Nat) -> Maybe<&2, Svc>:
  match svcs:
    case Nil{}:
      None{}
    case Con{+s, rest}:
      Sup.next_due.pick(Sup.is_due(s, now), s, Sup.next_due(rest, now))

def Sup.started.match(hit: Bool, +n: String, +prog: String, args: +List<String>, +log: String, +p: U32, +r: U32,
  +due: Nat, +pid: U32) -> Svc:
  match hit:
    case True{}:
      Svc{n, prog, args, log, pid, r, due}
    case False{}:
      Svc{n, prog, args, log, p, r, due}

def Sup.started.one(s: Svc, +name: String, +pid: U32) -> Svc:
  match s:
    case Svc{+n, +prog, +args, +log, +p, +r, +due}:
      Sup.started.match(String.eq(n, name), n, prog, args, log, p, r, due, pid)

# Record that daemon `name` now runs as `pid`.
def Sup.started(svcs: +List<Svc>, +name: String, +pid: U32) -> +List<Svc>:
  match svcs:
    case Nil{}:
      Nil{}
    case Con{s, rest}:
      Con{Sup.started.one(s, name, pid), Sup.started(rest, name, pid)}

def Sup.failed.match(hit: Bool, +n: String, +prog: String, args: +List<String>, +log: String, +p: U32, +r: U32,
  +due: Nat, +now: Nat) -> Svc:
  match hit:
    case True{}:
      Svc{n, prog, args, log, 0, (r + 1 : U32), Nat.add(now, Sup.restart_ms())}
    case False{}:
      Svc{n, prog, args, log, p, r, due}

def Sup.failed.one(s: Svc, +name: String, +now: Nat) -> Svc:
  match s:
    case Svc{+n, +prog, +args, +log, +p, +r, +due}:
      Sup.failed.match(String.eq(n, name), n, prog, args, log, p, r, due, now)

# A failed start counts as an exit: try again after the restart delay.
def Sup.failed(svcs: +List<Svc>, +name: String, +now: Nat) -> +List<Svc>:
  match svcs:
    case Nil{}:
      Nil{}
    case Con{s, rest}:
      Con{Sup.failed.one(s, name, now), Sup.failed(rest, name, now)}

def Sup.name(s: Svc) -> String:
  match s:
    case Svc{n, prog, args, log, p, r, due}:
      n

def Sup.pid(s: Svc) -> U32:
  match s:
    case Svc{n, prog, args, log, p, r, due}:
      p

def Sup.keep.if(stopped: Bool, +p: U32) -> List<&2, U32>:
  match stopped:
    case True{}:
      Nil{}
    case False{}:
      [p]

# The pid of a daemon if it runs.
def Sup.keep(s: Svc) -> List<&2, U32>:
  match s:
    case Svc{n, prog, args, log, +p, r, due}:
      Sup.keep.if(U32.is_eq(p, 0), p)

# Shutdown (the guest's power button): the pids to stop, last started
# first, so the kubelet stops before the API server and the API server
# before its store (the reverse of the boot plan's order).
def Sup.stop_order(svcs: +List<Svc>) -> List<&2, U32>:
  match svcs:
    case Nil{}:
      Nil{}
    case Con{s, rest}:
      List.append(&2, U32, Sup.stop_order(rest), Sup.keep(s))

# Grace before the remaining processes are killed (systemd's default
# TimeoutStopSec is 90 s; vk8s waits less, as the VM powers off after).
def Sup.stop_grace_ms() -> Nat:
  20000n

def Sup.alive.one(s: Svc, +pid: U32) -> Bool:
  match s:
    case Svc{n, prog, args, log, p, r, due}:
      U32.is_eq(p, pid)

# Is process `pid` (not 0) one of the running daemons?
def Sup.alive(svcs: +List<Svc>, +pid: U32) -> Bool:
  match svcs:
    case Nil{}:
      False{}
    case Con{s, rest}:
      Bool.or(Sup.alive.one(s, pid), Sup.alive(rest, pid))

# Each daemon gets this long to exit before the next one is told to stop.
def Sup.stop_each_ms() -> Nat:
  10000n

def Sup.named.keep(hit: Bool, +p: U32) -> List<&2, U32>:
  match hit:
    case True{}:
      [p]
    case False{}:
      Nil{}

def Sup.member(xs: +List<String>, +x: String) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case Con{y, t}:
      Bool.or(String.eq(y, x), Sup.member(t, x))

def Sup.named.one(s: Svc, +names: +List<String>) -> List<&2, U32>:
  match s:
    case Svc{+n, prog, args, log, +p, r, due}:
      Sup.named.keep(Bool.and(Sup.member(names, n), Bool.not(U32.is_eq(p, 0))), p)

# The pids of the running daemons with these names (a Stop step).
def Sup.pids_named(svcs: +List<Svc>, +names: +List<String>) -> List<&2, U32>:
  match svcs:
    case Nil{}:
      Nil{}
    case Con{s, rest}:
      List.append(&2, U32, Sup.named.one(s, names), Sup.pids_named(rest, names))

def Sup.without.one(hit: Bool, +s: Svc, rest: +List<Svc>) -> +List<Svc>:
  match hit:
    case True{}:
      rest
    case False{}:
      Con{s, rest}

# The daemons without the ones of this name (a daemon a live change
# stopped for good: no restart is due for it).
def Sup.without(svcs: +List<Svc>, +name: String) -> +List<Svc>:
  match svcs:
    case Nil{}:
      Nil{}
    case Con{+s, t}:
      Sup.without.one(String.eq(Sup.name(s), name), s, Sup.without(t, name))

def Sup.args.one(s: Svc) -> +List<String>:
  match s:
    case Svc{n, prog, args, log, p, r, due}:
      args

def Sup.args_of.pick(hit: Bool, +s: Svc, more: +List<String>) -> +List<String>:
  match hit:
    case True{}:
      Sup.args.one(s)
    case False{}:
      more

# The arguments of the first daemon of this name ([] when none).
def Sup.args_of(svcs: +List<Svc>, +name: String) -> +List<String>:
  match svcs:
    case Nil{}:
      Nil{}
    case Con{+s, t}:
      Sup.args_of.pick(String.eq(Sup.name(s), name), s, Sup.args_of(t, name))

# SquashFS fills whole blocks on a code fault. Once startup settles,
# release unused pages of the running services' read-only executables.
# A single pass avoids evicting code repeatedly during normal operation.
def Sup.asset_due(machine: Bool, tick: U32) -> Bool:
  machine && U32.is_eq(tick, 120)

def Sup.asset.keep(active: Bool, +prog: String, rest: +List<String>) -> +List<String>:
  match active:
    case True{}:
      Con{prog, rest}
    case False{}:
      rest

def Sup.asset.one(s: Svc, +dir: String, rest: +List<String>) -> +List<String>:
  match s:
    case Svc{n, +prog, args, log, +pid, r, due}:
      Sup.asset.keep(Bool.not(U32.is_zero(pid)) && String.starts_with(prog, dir ++ "/") && Bool.not(String.contains(prog, "/../")), prog, rest)

def Sup.assets(svcs: +List<Svc>, +dir: String) -> +List<String>:
  match svcs:
    case Nil{}:
      Nil{}
    case Con{s, t}:
      Sup.asset.one(s, dir, Sup.assets(t, dir))

# containerd launches these itself. runc exits after sandbox creation,
# while the shims keep their mapped pages. Hint once with the daemons.
def Sup.assets.with_runtime(active: Bool, paths: +List<String>, +dir: String) -> +List<String>:
  match active:
    case False{}:
      paths
    case True{}:
      +runtime +shim = String.append(dir, "/runc") String.append(dir, "/containerd-shim-runc-v2")
      Con{runtime, Con{shim, paths}}

def Sup.assets.runtime(+paths: +List<String>, +dir: String) -> +List<String>:
  Sup.assets.with_runtime(Sup.member(paths, dir ++ "/containerd"), paths, dir)

# A classic control plane runs kube-apiserver through the multicall
# link without starting kubelet. The hint deliberately never follows
# symlinks, so include the backing executable once by its own name.
def Sup.assets.control(active: Bool, +paths: +List<String>, +dir: String) -> +List<String>:
  match active:
    case False{}:
      paths
    case True{}:
      +file = dir ++ "/kubelet"
      Con{dir ++ "/kubectl", Sup.asset.keep(Bool.not(Sup.member(paths, file)), file, paths)}

# Startup leaves a second copy of the CNI binaries in the read-only
# source cache. Leave the live copies under /opt/cni/bin alone.
def Sup.assets.node(active: Bool, +paths: +List<String>, +dir: String) -> +List<String>:
  match active:
    case False{}:
      paths
    case True{}:
      +cni = dir ++ "/cni/bin/"
      +bridge +local = String.append(cni, "bridge") String.append(cni, "host-local")
      +loop +port = String.append(cni, "loopback") String.append(cni, "portmap")
      List.append(&2, String, [dir ++ "/ctr", dir ++ "/pause-image.tar", bridge, local, loop, port], paths)

def Sup.assets.boot(+paths: +List<String>, +dir: String) -> +List<String>:
  +node +control = Sup.member(paths, dir ++ "/containerd") Sup.member(paths, dir ++ "/kube-apiserver")
  more = Sup.assets.control(control, Sup.assets.with_runtime(node, paths, dir), dir)
  Sup.asset.keep(Bool.or(node, control), dir ++ "/kubeadm", Sup.assets.node(node, more, dir))
