import Base
import ../src/guest/controllers.bend as PC
import ../src/guest/local_network.bend as LN
import ../src/guest/local_dns.bend as LD
import bend-kube-runtime@0.12.0.0/src/json.bend as J
import ../src/guest/plan.bend as P
import ../src/guest/container_host.bend as CH
import ../src/guest/supervise.bend as S
import ./syncer.bend as Sy
import ./kubelet_proxy.bend as KP
import ./join_server.bend as JS
import ../src/guest/values.bend as VL
import ../src/config/vcluster.bend as CF
import ../src/standalone/native.bend as N
import ../src/cli/cli.bend as CLI
import ../src/standalone/native_host.bend as NH
import ../src/cli/nodehost.bend as HN
import ../src/cli/ctr.bend as RC
import ../src/cli/ports.bend as PT
import ./snapshotter.bend as SD
import ../src/layers/pack.bend as PK
import ../src/guest/netpol.bend as NP
import ./gsys.bend as GS
import ../src/guest/sysop.bend as SO
import ../src/guest/extras.bend as GX
import ./host_socket.bend as HS

# vk8s as PID 1 in the cluster VM. It runs the boot plan of
# src/guest/plan.bend, then supervises the daemons it started (restart
# 5 s after an exit, src/guest/supervise.bend) and reaps every orphan.
# Every program starts through the Proc effects: Base's Process.run waits
# on its own child, which this reaper would take from it.

def Proc.start(prog: String, args: List<String>, log: String) -> IO(Result<&1, &1, U32 & String, U32>):
  import "./effs/proc.c"
  import "./effs/proc.js"

# Proc.start with the words NAME=VALUE of env in the child's environment
# (each in place of an inherited variable of that name): a daemon's Go
# settings (P.Plan.go_env) without `busybox env` in between.
def Proc.start_env(prog: String, args: List<String>, env: List<String>, log: String, pin: U32) -> IO(Result<&1, &1, U32 & String, U32>):
  import "./effs/proc.c"
  import "./effs/proc.js"

def Proc.reap() -> IO(List<(U32 & U32)>):
  import "./effs/proc.c"
  import "./effs/proc.js"

# kill(2); pid 4294967295 is -1. Returns 0 or the errno.
def Proc.signal(pid: U32, sig: U32) -> IO(U32):
  import "./effs/sys.c"
  import "./effs/sys.js"

# KEY_POWER presses since the last call (bend-vmm's `powerdown`).
def Sys.power() -> IO(U32):
  import "./effs/power.c"
  import "./effs/power.js"

# sync(2), then power the VM off.
def Sys.poweroff() -> IO(U32):
  import "./effs/power.c"
  import "./effs/power.js"

# SIGTERM and SIGINT received since the last call; the first call installs
# the handler. Native mode only: PID 1 in the VM never calls it.
def Sys.term() -> IO(U32):
  import "./effs/sys.c"
  import "./effs/sys.js"

# SIGTERM and SIGINT received since the last Sys.term, left pending (the
# native boot reads it in its steps and waits; Sys.term still takes them).
def Sys.pending() -> IO(U32):
  import "./effs/sys.c"
  import "./effs/sys.js"

# setenv(3) for this process and the children it starts after. Native
# mode, and PID 1 on the shared layer store (Init.layers_env). Returns 0
# or the errno.
def Sys.setenv(name: String, value: String) -> IO(U32):
  import "./effs/sys.c"
  import "./effs/sys.js"

# The state threaded through the boot: whether every step so far
# succeeded, and the daemons.
type St is Data:
  St{ok: Bool, svcs: +List<S.Svc>}

# (pid, (start, now)): this process's pid and the boot clock when it
# started and now, in tenths of a second (CLOCK_BOOTTIME).
def Sys.clock() -> IO(U32 & (U32 & U32)):
  import "./effs/sys.c"
  import "./effs/sys.js"

def Init.stamp(c: U32 & (U32 & U32)) -> String:
  match c:
    case (pid, (start, now)):
      SO.Sysop.stamp(SO.Sysop.since(pid, start, now))

# A line of PID 1's own, after the seconds since boot (SO.Sysop.stamp):
# "[   12.3] vk8s-init: ...". The text after the prefix is unchanged.
def Init.say(+s: String) -> IO(Unit):
  do IO<Unit>:
    c : U32 & (U32 & U32) <- Sys.clock()
    IO.print(Init.stamp(c) ++ "vk8s-init: " ++ s)

# An environment variable's value, or "" when it is unset.
def Init.env_str(r: Result<&1, &1, U32 & String, String>) -> String:
  match r:
    case Fail{e}:
      ""
    case Done{v}:
      v

def Init.lin(xs: +List<String>) -> List<String>:
  match xs:
    case Nil{}:
      Nil{}
    case Con{x, t}:
      Con{x, Init.lin(t)}

# Reaped exits folded into the daemons, and the awaited pid's status if seen.
type Fed is Data:
  Fed{status: Maybe<&2, U32>, svcs: +List<S.Svc>}

def Init.feed.hit(hit: Bool, st: Maybe<&2, U32>, svcs: +List<S.Svc>, +pid: U32, +code: U32, +now: Nat) -> Fed:
  match hit:
    case True{}:
      Fed{Some{code}, svcs}
    case False{}:
      Fed{st, S.Sup.exited(svcs, pid, now)}

def Init.feed.one(+target: U32, +pid: U32, +code: U32, +now: Nat, f: Fed) -> Fed:
  match f:
    case Fed{st, svcs}:
      Init.feed.hit(U32.is_eq(pid, target), st, svcs, pid, code, now)

def Init.feed(exits: List<(U32 & U32)>, +target: U32, +now: Nat, f: Fed) -> Fed:
  match exits:
    case Nil{}:
      f
    case Con{(pid, code), rest}:
      Init.feed(rest, target, now, Init.feed.one(target, pid, code, now, f))

def Init.exits_noted(exits: List<(U32 & U32)>, +now: Nat, svcs: +List<S.Svc>) -> +List<S.Svc>:
  match exits:
    case Nil{}:
      svcs
    case Con{(pid, code), rest}:
      Init.exits_noted(rest, now, S.Sup.exited(svcs, pid, now))

def Init.sleep_then(next: IO(Fed)) -> IO(Fed):
  do IO<Fed>:
    IO.sleep(20)
    next

def Init.wait.go(st: Maybe<&2, U32>, svcs: +List<S.Svc>, again: IO(Fed)) -> IO(Fed):
  match st:
    case Some{c}:
      IO.pure(Fed, Fed{Some{c}, svcs})
    case None{}:
      again

def Fed.status(f: Fed) -> Maybe<&2, U32>:
  match f:
    case Fed{st, svcs}:
      st

def Fed.svcs(f: Fed) -> +List<S.Svc>:
  match f:
    case Fed{st, svcs}:
      svcs

# Wait for `pid` to exit (n polls, 20 ms apart), noting other exits.
def Init.wait(n: Nat, +pid: U32, svcs: +List<S.Svc>) -> IO(Fed):
  match n:
    case 0n:
      IO.pure(Fed, Fed{None{}, svcs})
    case 1n+p:
      do IO<Fed>:
        exits : List<(U32 & U32)> <- Proc.reap()
        +now : Nat <- IO.now()
        +f : Fed = Init.feed(exits, pid, now, Fed{None{}, svcs})
        Init.wait.go(Fed.status(f), Fed.svcs(f), Init.sleep_then(Init.wait(p, pid, Fed.svcs(f))))

def Init.start_pid(r: Result<&1, &1, U32 & String, U32>) -> IO(U32):
  match r:
    case Fail{(code, msg)}:
      do IO<U32>:
        Init.say("cannot start: " ++ msg ++ " (errno " ++ U32.show(code) ++ ")")
        return 0
    case Done{pid}:
      IO.pure(U32, pid)

def Init.wait_fuel(none: Bool) -> Nat:
  match none:
    case True{}:
      0n
    case False{}:
      30000n

def Init.started(r: Result<&1, &1, U32 & String, U32>) -> U32:
  match r:
    case Fail{e}:
      0
    case Done{pid}:
      pid

def Init.status_ok(st: Maybe<&2, U32>) -> Bool:
  match st:
    case Some{c}:
      U32.is_eq(c, 0)
    case None{}:
      False{}

def Init.fed_st(ok: Bool, f: Fed) -> St:
  match f:
    case Fed{st, svcs}:
      St{Bool.and(ok, Init.status_ok(st)), svcs}

def St.ok(s: St) -> Bool:
  match s:
    case St{ok, svcs}:
      ok

def St.svcs(s: St) -> +List<S.Svc>:
  match s:
    case St{ok, svcs}:
      svcs

def St.with_ok(s: St, ok: Bool) -> St:
  match s:
    case St{o, svcs}:
      St{Bool.and(o, ok), svcs}

def Init.report(ok: Bool, +what: String) -> IO(Unit):
  match ok:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      Init.say("FAILED: " ++ what)

def Init.read.close(p: File & Result<&1, &1, U32 & String, String>) -> IO(String):
  match p:
    case (f, Done{s}):
      do IO<String>:
        File.close(f)
        return s
    case (f, Fail{e}):
      do IO<String>:
        File.close(f)
        return ""

def Init.read.go(r: Result<&1, &1, U32 & String, File>, max: U32) -> IO(String):
  match r:
    case Fail{e}:
      IO.pure(String, "")
    case Done{f}:
      do IO<String>:
        p : File & Result<&1, &1, U32 & String, String> <- File.read(f, max)
        Init.read.close(p)

def Init.read.limit(+path: String, max: U32) -> IO(String):
  do IO<String>:
    r : Result<&1, &1, U32 & String, File> <- File.open(path, "r")
    Init.read.go(r, max)

def Init.read(+path: String) -> IO(String):
  Init.read.limit(path, 1048576)

# A program whose output PID 1 captures (SO.Sysop.captured: kubeadm,
# which prints its bootstrap token) writes it to the file out, which PID
# 1 passes on to its own output once the program has exited, with every
# token's secret redacted (SO.Sysop.redact), then removes. Any other
# program writes to the console itself ("").
def Init.out.log(cap: Bool, +out: String) -> String:
  match cap:
    case True{}:
      out
    case False{}:
      ""

# A capture file left by an earlier run goes first (the log is opened
# for appending).
def Init.out.clear(cap: Bool, +out: String) -> IO(Unit):
  match cap:
    case True{}:
      do IO<Unit>:
        _ : Bool <- GS.Gs.unlinks([out])
        return Unit{}
    case False{}:
      IO.pure(Unit, Unit{})

def Init.out.pass(cap: Bool, +out: String) -> IO(Unit):
  match cap:
    case True{}:
      do IO<Unit>:
        +text : String <- Init.read(out)
        _ : Bool <- GS.Gs.unlinks([out])
        IO.write(SO.Sysop.redact(text))
    case False{}:
      IO.pure(Unit, Unit{})

# Run a program to completion (console output; at most 10 minutes, times
# VK8S_WAIT_SCALE).
def Init.run.out(+cap: Bool, +out: String, +prog: String, +args: +List<String>, s: St) -> IO(St):
  match s:
    case St{ok, svcs}:
      do IO<St>:
        Init.out.clear(cap, out)
        r : Result<&1, &1, U32 & String, U32> <- Proc.start(prog, Init.lin(args), Init.out.log(cap, out))
        +pid : U32 <- Init.start_pid(r)
        e : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_WAIT_SCALE")
        f : Fed <- Init.wait(CLI.Cli.wait_tries(Init.wait_fuel(U32.is_eq(pid, 0)), Init.env_str(e)), pid, svcs)
        +st : St = Init.fed_st(Bool.and(ok, Bool.not(U32.is_eq(pid, 0))), f)
        Init.out.pass(cap, out)
        Init.report(St.ok(st), prog ++ P.Plan.sh_words(args))
        return st

def Init.run(+prog: String, +args: +List<String>, s: St) -> IO(St):
  Init.run.out(SO.Sysop.captured(prog), SO.Sysop.capture_file(), prog, args, s)

def Init.signal_all(pids: List<&2, U32>, +sig: U32) -> IO(Unit):
  match pids:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Con{pid, rest}:
      do IO<Unit>:
        e : U32 <- Proc.signal(pid, sig)
        Init.signal_all(rest, sig)

# hwclock -s -u done here (GS.Gs.clock); where the kernel shows no RTC
# time (code 38) or refuses, busybox's hwclock runs as before and
# reports.
def Init.clock.done(ok: Bool, +prog: String, +args: +List<String>, s: St) -> IO(St):
  match ok:
    case True{}:
      IO.pure(St, s)
    case False{}:
      Init.run(prog, args, s)

# killall -SIG NAME for a daemon PID 1 supervises: the signal goes to
# the pids the supervisor holds under that name (a daemon's own process:
# Proc.start_env puts nothing in between). None running fails, as
# killall's "no process killed" does. A process of that name in a pod is
# not signalled (killall matched every process of the VM by name).
def Init.killall(pids: List<&2, U32>, +sig: U32, +what: String, s: St) -> IO(St):
  match pids:
    case Nil{}:
      do IO<St>:
        Init.report(False{}, what ++ ": no process killed")
        return St.with_ok(s, False{})
    case Con{p, t}:
      do IO<St>:
        Init.signal_all(Con{p, t}, sig)
        return s

def Init.trimmed.line(r: Result<&1, &1, U32 & String, U32 & U32>, +path: String) -> String:
  match r:
    case Fail{(code, m)}:
      "FAILED: fstrim " ++ path ++ " (errno " ++ U32.show(code) ++ ")"
    case Done{(hi, lo)}:
      String.trim(SO.Sysop.trim_line(path, hi, lo))

def Init.trimmed.ok(r: Result<&1, &1, U32 & String, U32 & U32>) -> (Bool & Result<&1, &1, U32 & String, U32 & U32>):
  match r:
    case Fail{e}:
      (False{}, Fail{e})
    case Done{n}:
      (True{}, Done{n})

def Init.trimmed(p: Bool & Result<&1, &1, U32 & String, U32 & U32>, +path: String, s: St) -> IO(St):
  match p:
    case (ok, r):
      do IO<St>:
        Init.say(Init.trimmed.line(r, path))
        return St.with_ok(s, ok)

# What PID 1 does itself for a busybox command line (SO.Sysop.of):
# mkdir -p, rm -f, hwclock -s -u, killall of a daemon, fstrim -v; any
# other command line is its process (SO.Exec).
def Init.exec(say: Bool, +prog: String, +args: +List<String>, s: St) -> IO(St):
  match say:
    case True{}:
      do IO<St>:
        Init.say("run " ++ prog ++ P.Plan.sh_words(args))
        Init.run(prog, args, s)
    case False{}:
      Init.run(prog, args, s)

def Init.op(op: SO.Op, say: Bool, +prog: String, +args: +List<String>, +s: St) -> IO(St):
  match op:
    case SO.Mkdirs{ps}:
      do IO<St>:
        +ok : Bool <- GS.Gs.mkdirs(ps)
        Init.report(ok, prog ++ P.Plan.sh_words(args))
        return St.with_ok(s, ok)
    case SO.Unlinks{ps}:
      do IO<St>:
        +ok : Bool <- GS.Gs.unlinks(ps)
        Init.report(ok, prog ++ P.Plan.sh_words(args))
        return St.with_ok(s, ok)
    case SO.Clock{}:
      do IO<St>:
        code : U32 <- GS.Gs.clock()
        Init.clock.done(U32.is_zero(code), prog, args, s)
    case SO.Signal{+sig, +name}:
      Init.killall(S.Sup.pids_named(St.svcs(s), [name]), sig, prog ++ P.Plan.sh_words(args), s)
    case SO.Trim{+path}:
      do IO<St>:
        r : Result<&1, &1, U32 & String, U32 & U32> <- GS.Gsys.fitrim(path)
        Init.trimmed(Init.trimmed.ok(r), path, s)
    case SO.Exec{}:
      Init.exec(say, prog, args, s)

# A command line of the plan (a Run step): PID 1's own operation, or the
# process, with its "run" line on the console.
def Init.cmd(+prog: String, +args: +List<String>, s: St) -> IO(St):
  Init.op(SO.Sysop.of(prog, args), True{}, prog, args, s)

# A busybox command line of PID 1's own (no "run" line, as before).
def Init.bb(+args: +List<String>, s: St) -> IO(St):
  Init.op(SO.Sysop.of(P.Plan.busybox(), args), False{}, P.Plan.busybox(), args, s)

def Init.again.go(first: Bool, r: U32) -> String:
  match first:
    case True{}:
      ""
    case False{}:
      " (restart " ++ U32.show(r) ++ ")"

def Init.again(+r: U32) -> String:
  Init.again.go(U32.is_eq(r, 0), r)

def Init.start_svc.done(ok: Bool, +pid: U32, +name: String, +now: Nat, svcs: +List<S.Svc>) -> +List<S.Svc>:
  match ok:
    case False{}:
      S.Sup.failed(svcs, name, now)
    case True{}:
      S.Sup.started(svcs, name, pid)

# Start daemon c of the table.
def Init.start_svc(c: S.Svc, svcs: +List<S.Svc>, +now: Nat) -> IO(+List<S.Svc>):
  match c:
    case S.Svc{+name, +prog, +args, +log, p, r, due}:
      do IO<+List<S.Svc>>:
        Init.say("start " ++ name ++ Init.again(r))
        setting : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_PIN_SERVICES")
        pin : U32 = Bool.pick(U32, P.Plan.pin_service(Init.env_str(setting), name), 1, 0)
        res : Result<&1, &1, U32 & String, U32> <- Proc.start_env(prog, Init.lin(P.Plan.daemon_args(name, args)), Init.lin(PC.Pair.env(name, args)), log, pin)
        +pid : U32 = Init.started(res)
        return Init.start_svc.done(Bool.not(U32.is_eq(pid, 0)), pid, name, now, svcs)

def Init.connected(r: Result<&1, &1, U32 & String, Socket>) -> IO(Bool):
  match r:
    case Fail{e}:
      IO.pure(Bool, False{})
    case Done{sk}:
      do IO<Bool>:
        Socket.close(sk)
        return True{}

def Init.restart_ready(probe: Bool) -> IO(Bool):
  match probe:
    case False{}:
      IO.pure(Bool, True{})
    case True{}:
      do IO<Bool>:
        r : Result<&1, &1, U32 & String, Socket> <- TCP.connect("127.0.0.1", 6443)
        Init.connected(r)

def Init.start_ready(ready: Bool, c: S.Svc, svcs: +List<S.Svc>, now: Nat) -> IO(+List<S.Svc>):
  match ready:
    case True{}:
      Init.start_svc(c, svcs, now)
    case False{}:
      IO.pure(+List<S.Svc>, PC.Pair.defer(svcs, now))

def Init.start_due.go(m: Maybe<&2, S.Svc>, again: +List<S.Svc> -> IO(+List<S.Svc>), svcs: +List<S.Svc>, +now: Nat) ->
  IO(+List<S.Svc>):
  match m:
    case None{}:
      IO.pure(+List<S.Svc>, svcs)
    case Some{+c}:
      do IO<+List<S.Svc>>:
        ready : Bool <- Init.restart_ready(PC.Pair.probe(c))
        +s2 : +List<S.Svc> <- Init.start_ready(ready, c, svcs, now)
        again(s2)

# Start every daemon that is due (at most n).
def Init.start_due(n: Nat, +svcs: +List<S.Svc>, +now: Nat) -> IO(+List<S.Svc>):
  match n:
    case 0n:
      IO.pure(+List<S.Svc>, svcs)
    case 1n+p:
      Init.start_due.go(S.Sup.next_due(svcs, now), s => Init.start_due(p, s, now), svcs, now)

def Init.add_daemon(+name: String, +prog: String, args: +List<String>, s: St) -> IO(St):
  match s:
    case St{ok, svcs}:
      do IO<St>:
        +now : Nat <- IO.now()
        +log : String = P.Plan.host_dir() ++ "/logs/" ++ name ++ ".log"
        +s2 : +List<S.Svc> = List.append(&2, S.Svc, svcs, [S.Sup.svc(name, prog, args, log, now)])
        +s3 : +List<S.Svc> <- Init.start_due(U32.to_nat(64), s2, now)
        return St{ok, s3}

def Init.write.close(p: File & Result<&1, &1, U32 & String, Unit>) -> IO(Bool):
  match p:
    case (f, Done{u}):
      do IO<Bool>:
        File.close(f)
        return True{}
    case (f, Fail{e}):
      do IO<Bool>:
        File.close(f)
        return False{}

def Init.write.go(r: Result<&1, &1, U32 & String, File>, +text: String) -> IO(Bool):
  match r:
    case Fail{e}:
      IO.pure(Bool, False{})
    case Done{f}:
      do IO<Bool>:
        p : File & Result<&1, &1, U32 & String, Unit> <- File.write(f, text)
        Init.write.close(p)

def Init.write(+path: String, +text: String, s: St) -> IO(St):
  do IO<St>:
    +s1 : St <- Init.bb(["mkdir", "-p", CH.Container.parent(path)], s)
    r : Result<&1, &1, U32 & String, File> <- File.open(path, "w")
    +ok : Bool <- Init.write.go(r, text)
    Init.report(ok, "write " ++ path)
    return St.with_ok(s1, ok)

def Init.insmod(empty: Bool, +m: String, s: St) -> IO(St):
  match empty:
    case True{}:
      IO.pure(St, s)
    case False{}:
      Init.bb(["insmod", String.trim(m)], s)

def Init.insmods(ms: List<&2, String>, s: St) -> IO(St):
  match ms:
    case Nil{}:
      IO.pure(St, s)
    case Con{+m, t}:
      do IO<St>:
        +s2 : St <- Init.insmod(String.is_empty(String.trim(m)), m, s)
        Init.insmods(t, s2)

def Init.or_retry(ok: Bool, retry: IO(Bool)) -> IO(Bool):
  match ok:
    case True{}:
      IO.pure(Bool, True{})
    case False{}:
      retry

def Init.pause_then(next: IO(Bool)) -> IO(Bool):
  do IO<Bool>:
    IO.sleep(250)
    next

def Init.wait_tcp(n: Nat, +host: String, +port: U32) -> IO(Bool):
  match n:
    case 0n:
      IO.pure(Bool, False{})
    case 1n+p:
      do IO<Bool>:
        r : Result<&1, &1, U32 & String, Socket> <- TCP.connect(host, port)
        ok : Bool <- Init.connected(r)
        Init.or_retry(ok, Init.pause_then(Init.wait_tcp(p, host, port)))

# A path exists: it opens, or (a socket) refuses with ENXIO.
def Init.exists_path(r: Result<&1, &1, U32 & String, File>) -> IO(Bool):
  match r:
    case Fail{(code, msg)}:
      IO.pure(Bool, U32.is_eq(code, 6))
    case Done{f}:
      do IO<Bool>:
        File.close(f)
        return True{}

def Init.wait_file(n: Nat, +path: String) -> IO(Bool):
  match n:
    case 0n:
      IO.pure(Bool, False{})
    case 1n+p:
      do IO<Bool>:
        r : Result<&1, &1, U32 & String, File> <- File.open(path, "r")
        ok : Bool <- Init.exists_path(r)
        Init.or_retry(ok, Init.pause_then(Init.wait_file(p, path)))

# Whether a file opens for reading (no read: runsc is large).
def Init.has_file(+path: String) -> IO(Bool):
  do IO<Bool>:
    r : Result<&1, &1, U32 & String, File> <- File.open(path, "r")
    Init.exists_path(r)

def Init.tries(ms: U32) -> Nat:
  U32.to_nat((ms / 250 : U32))

# The tries of a wait of ms milliseconds, times VK8S_WAIT_SCALE (the host
# puts it on the kernel command line, CLI.Cli.scale_flags, when its own
# waits are scaled): an emulated KVM host runs the guest tens of times
# slower.
def Init.scaled_tries(+ms: U32) -> IO(Nat):
  do IO<Nat>:
    r : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_WAIT_SCALE")
    return CLI.Cli.wait_tries(Init.tries(ms), Init.env_str(r))

def Init.waited(+ok: Bool, +what: String, s: St) -> IO(St):
  do IO<St>:
    Init.report(ok, "timed out waiting for " ++ what)
    return St.with_ok(s, ok)

# The guest's arch, as the host put it on the kernel command line
# (VK8S_ARCH=amd64 on x86_64, C.Cli.arch_flags); arm64 hosts name none.
def Init.arch(r: Result<&1, &1, U32 & String, String>) -> String:
  match r:
    case Fail{e}:
      ""
    case Done{a}:
      a

# A Spawn step: fstrim -v in a computation of PID 1's own (the FITRIM
# runs on a helper thread and its line goes to the log, GS.Gs.fstrim);
# any other program as its process.
def Init.spawn(op: SO.Op, +prog: String, +args: +List<String>, +log: String, s: St) -> IO(St):
  match op:
    case SO.Trim{+path}:
      do IO<St>:
        IO.spawn(Unit, GS.Gs.fstrim(path, log))
        return s
    case other:
      do IO<St>:
        r : Result<&1, &1, U32 & String, U32> <- Proc.start(prog, Init.lin(args), log)
        +pid : U32 <- Init.start_pid(r)
        return St.with_ok(s, Bool.not(U32.is_eq(pid, 0)))

def Init.step(step: P.Step, +s: St) -> IO(St):
  match step:
    case P.Mount{+fs, +src, +dst, +opts}:
      do IO<St>:
        +s1 : St <- Init.bb(["mkdir", "-p", dst], s)
        Init.bb(["mount", "-t", fs, "-o", opts, src, dst], s1)
    case P.Write{+path, +text}:
      Init.write(path, text, s)
    case P.Run{+prog, args}:
      do IO<St>:
        ra : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_ARCH")
        +a : +List<String> = P.Plan.arch_args(Init.arch(ra), args)
        Init.cmd(prog, a, s)
    case P.Daemon{+name, +prog, +args}:
      do IO<St>:
        +s1 : St <- Init.bb(["mkdir", "-p", P.Plan.host_dir() ++ "/logs"], s)
        Init.add_daemon(name, prog, args, s1)
    case P.Spawn{+name, +prog, +args}:
      do IO<St>:
        Init.say("spawn " ++ name)
        +s1 : St <- Init.bb(["mkdir", "-p", P.Plan.host_dir() ++ "/logs"], s)
        Init.spawn(SO.Sysop.of(prog, args), prog, args, P.Plan.host_dir() ++ "/logs/" ++ name ++ ".log", s1)
    case P.WaitTcp{+host, +port, +ms}:
      do IO<St>:
        n : Nat <- Init.scaled_tries(ms)
        ok : Bool <- Init.wait_tcp(n, host, port)
        Init.waited(ok, host ++ ":" ++ U32.show(port), s)
    case P.WaitFile{+path, +ms}:
      do IO<St>:
        n : Nat <- Init.scaled_tries(ms)
        ok : Bool <- Init.wait_file(n, path)
        Init.waited(ok, path, s)
    case P.Modules{+path}:
      do IO<St>:
        text : String <- Init.read(path)
        +st : St <- Init.insmods(String.lines(text), s)
        # open the input devices now (virtio_input and evdev just loaded):
        # evdev hands a key press only to descriptors open at that moment,
        # so a power button pressed during the rest of the boot waits in
        # the open descriptor until supervise's first Sys.power (bend-vmm
        # session, 2026-11-21). Presses before this point had no reader.
        _ : U32 <- Sys.power()
        return st
    case P.Stop{+names}:
      do IO<St>:
        Init.say("stop" ++ P.Plan.sh_words(names))
        Init.signal_all(S.Sup.pids_named(St.svcs(s), names), 15)
        return s
    case P.Log{+text}:
      do IO<St>:
        Init.say(text)
        return s

def Init.steps.next(ok: Bool, again: IO(St), +s: St) -> IO(St):
  match ok:
    case True{}:
      again
    case False{}:
      IO.pure(St, s)

# Steps run in order; the first failure stops the boot.
def Init.steps(ss: List<&2, P.Step>, s: St) -> IO(St):
  match ss:
    case Nil{}:
      IO.pure(St, s)
    case Con{step, t}:
      do IO<St>:
        +s2 : St <- Init.step(step, s)
        Init.steps.next(St.ok(s2), Init.steps(t, s2), s2)

def Init.none_left(pids: List<&2, U32>) -> Bool:
  match pids:
    case Nil{}:
      True{}
    case Con{p, t}:
      False{}

def Init.drain.go(done: Bool, again: IO(Unit)) -> IO(Unit):
  match done:
    case True{}:
      Init.say("every daemon stopped")
    case False{}:
      again

def Init.running_names.go(stopped: Bool, +n: String, rest: String) -> String:
  match stopped:
    case True{}:
      rest
    case False{}:
      " " ++ n ++ rest

def Init.running_names(svcs: +List<S.Svc>) -> String:
  match svcs:
    case Nil{}:
      ""
    case Con{+s, t}:
      Init.running_names.go(U32.is_eq(S.Sup.pid(s), 0), S.Sup.name(s), Init.running_names(t))

# Wait (n polls, one tick, P.Plan.tick_ms, apart) until every daemon has
# exited.
def Init.drain(n: Nat, +svcs: +List<S.Svc>) -> IO(Unit):
  match n:
    case 0n:
      Init.say("grace period over; still running:" ++ Init.running_names(svcs))
    case 1n+p:
      do IO<Unit>:
        IO.sleep(P.Plan.tick_ms())
        exits : List<(U32 & U32)> <- Proc.reap()
        +now : Nat <- IO.now()
        +s2 : +List<S.Svc> = Init.exits_noted(exits, now, svcs)
        Init.drain.go(Init.none_left(S.Sup.stop_order(s2)), Init.drain(p, s2))

def Init.stop_wait.go(gone: Bool, +svcs: +List<S.Svc>, again: IO(+List<S.Svc>)) -> IO(+List<S.Svc>):
  match gone:
    case True{}:
      IO.pure(+List<S.Svc>, svcs)
    case False{}:
      again

# Wait (n polls, 100 ms apart) for daemon `pid` to exit, noting all exits.
def Init.stop_wait(n: Nat, +pid: U32, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  match n:
    case 0n:
      IO.pure(+List<S.Svc>, svcs)
    case 1n+p:
      do IO<+List<S.Svc>>:
        IO.sleep(100)
        exits : List<(U32 & U32)> <- Proc.reap()
        +now : Nat <- IO.now()
        +s2 : +List<S.Svc> = Init.exits_noted(exits, now, svcs)
        Init.stop_wait.go(Bool.not(S.Sup.alive(s2, pid)), s2, Init.stop_wait(p, pid, s2))

# Stop the daemons one at a time, last started first, as systemd stops
# units in reverse order: each one exits while what it needs still runs.
def Init.stop_each(pids: List<&2, U32>, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  match pids:
    case Nil{}:
      IO.pure(+List<S.Svc>, svcs)
    case Con{+pid, rest}:
      do IO<+List<S.Svc>>:
        e : U32 <- Proc.signal(pid, 15)
        +s2 : +List<S.Svc> <- Init.stop_wait(Nat.div(S.Sup.stop_each_ms(), 100n), pid, svcs)
        Init.stop_each(rest, s2)

# The power button: stop the daemons, end every other process, unmount,
# power off.
def Init.shutdown(+svcs: +List<S.Svc>) -> IO(Unit):
  do IO<Unit>:
    Init.say("power button: stopping the cluster")
    +s2 : +List<S.Svc> <- Init.stop_each(S.Sup.stop_order(svcs), svcs)
    Init.say("daemons stopped; still running:" ++ Init.running_names(s2))
    e1 : U32 <- Proc.signal(4294967295, 15)
    IO.sleep(1000)
    e2 : U32 <- Proc.signal(4294967295, 9)
    IO.sleep(250)
    exits : List<(U32 & U32)> <- Proc.reap()
    st : St <- Init.bb(["umount", "-a", "-r"], St{True{}, []})
    Init.say("powering off")
    e3 : U32 <- Sys.poweroff()
    Init.say("poweroff failed (errno " ++ U32.show(e3) ++ ")")

# A container never calls the VM shutdown path. Exiting namespace PID 1
# causes Linux to kill its remaining descendants, without host signals.
def Init.shutdown.container(+svcs: +List<S.Svc>) -> IO(Unit):
  do IO<Unit>:
    Init.say("container stop: stopping the cluster")
    s : +List<S.Svc> <- Init.stop_each(S.Sup.stop_order(svcs), svcs)
    IO.exit(0)

def Init.shutdown.pick(container: Bool, svcs: +List<S.Svc>) -> IO(Unit):
  match container:
    case True{}:
      Init.shutdown.container(svcs)
    case False{}:
      Init.shutdown(svcs)

def Init.stop_requested(container: Bool) -> IO(Bool):
  match container:
    case True{}:
      do IO<Bool>:
        text : String <- Init.read(CH.Container.stop_path())
        return CH.Container.stop_requested(text)
    case False{}:
      do IO<Bool>:
        presses : U32 <- Sys.power()
        return Bool.not(U32.is_eq(presses, 0))

def Init.supervise.go(pressed: Bool, container: Bool, +svcs: +List<S.Svc>, again: IO(Unit)) -> IO(Unit):
  match pressed:
    case True{}:
      Init.shutdown.pick(container, svcs)
    case False{}:
      again

def Init.request.answer(ok: Bool) -> String:
  match ok:
    case True{}:
      " done\n"
    case False{}:
      " failed\n"

def Init.certs_auto.go(expiring: Bool, +c: P.Cfg, st: St) -> IO(St):
  match expiring:
    case True{}:
      do IO<St>:
        Init.say("a certificate expires within 90 days: rotating")
        Init.steps(NP.Netpol.restarts(P.Plan.certs_rotate(c)), st)
    case False{}:
      IO.pure(St, st)

# vcluster's cert watcher: rotate every leaf certificate when one is
# within 90 days of expiry (P.Plan.certs_expiring decides).
def Init.certs_auto(+c: P.Cfg, st: St) -> IO(St):
  do IO<St>:
    +s1 : St <- Init.steps([P.Plan.link_kubeconfigs(), P.Plan.certs_residuals()], st)
    text : String <- Init.read(P.Plan.residuals_file())
    Init.certs_auto.go(P.Plan.certs_expiring(String.lines(text)), c, s1)

# Classic mode has no open-format snapshot (P.Plan.request_mode, D4).
def Init.request.act(auto: Bool, +classic: Bool, +action: String, +c: P.Cfg, +out: String, +svcs: +List<S.Svc>) -> IO(St):
  match auto:
    case True{}:
      Init.certs_auto(c, St{True{}, svcs})
    case False{}:
      do IO<St>:
        +steps : +List<P.Step> = NP.Netpol.restarts(LN.LocalNet.request(classic, action, P.Plan.request_mode.v2(classic, action, c, out)))
        Init.steps(steps, St{Bool.not(List.is_empty(&2, P.Step, steps)), svcs})

def Init.extras_live.stop(socks: Bool, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  match socks:
    case True{}:
      do IO<+List<S.Svc>>:
        +s2 : +List<S.Svc> <- Init.stop_each(S.Sup.pids_named(svcs, [GX.Extras.proxy_mode()]), svcs)
        return S.Sup.without(s2, GX.Extras.proxy_mode())
    case False{}:
      IO.pure(+List<S.Svc>, svcs)

def Init.extras_live.setup(setup: Bool, +has: Bool, st: St) -> IO(St):
  match setup:
    case True{}:
      do IO<St>:
        code : String <- Init.read(GX.Extras.exit_file())
        return St.with_ok(st, has && String.eq(String.trim(code), "0"))
    case False{}:
      IO.pure(St, st)

# vk8s create --upgrade without a restart (src/cli/upgrade.bend): read
# node-extras again; with "sockets" stop the host-sockets daemon for
# good and start it with the new list, as boot does; with "setup" run
# the setup script as boot does, which succeeds when it exits 0.
def Init.extras_live(+ws: +List<String>, +svcs: +List<S.Svc>) -> IO(St):
  do IO<St>:
    +socks : Bool = GX.Extras.live_socks(ws)
    +setup : Bool = GX.Extras.live_setup(ws)
    +text : String <- Init.read(GX.Extras.path())
    +e : GX.Extras = GX.Extras.parse(text)
    +has : Bool = Bool.not(String.is_empty(GX.Extras.setup(e)))
    +old : +List<String> = GX.Extras.arg_paths(S.Sup.args_of(svcs, GX.Extras.proxy_mode()))
    +s1 : +List<S.Svc> <- Init.extras_live.stop(socks, svcs)
    +st : St <- Init.steps(GX.Extras.live_steps(e, socks, setup, old), St{True{}, s1})
    Init.extras_live.setup(setup, has, st)

def Init.request.pick(live: Bool, ws: +List<String>, auto: Bool, classic: Bool, +action: String, +c: P.Cfg, +out: String,
  +svcs: +List<S.Svc>) -> IO(St):
  match live:
    case True{}:
      Init.extras_live(ws, svcs)
    case False{}:
      Init.request.act(auto, classic, action, c, out, svcs)

def Init.request.run(ws: List<&2, String>, classic: Bool, +c: P.Cfg, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  match ws:
    case Con{+id, Con{+action, t}}:
      do IO<+List<S.Svc>>:
        Init.say("host request " ++ id ++ ": " ++ action)
        +dir : String = P.Plan.requests_dir()
        +st : St <- Init.request.pick(String.eq(action, GX.Extras.live_action()), t, String.eq(action, "certs-auto"), classic, action, c,
          dir ++ "/" ++ id ++ ".out", svcs)
        +s2 : St <- Init.write(dir ++ "/response", id ++ Init.request.answer(St.ok(st)), st)
        return St.svcs(s2)
    case _:
      IO.pure(+List<S.Svc>, svcs)

# A request from the host, if one waits (P.Plan.request).
def Init.request.go(empty: Bool, +text: String, classic: Bool, +c: P.Cfg, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  match empty:
    case True{}:
      IO.pure(+List<S.Svc>, svcs)
    case False{}:
      do IO<+List<S.Svc>>:
        +st : St <- Init.bb(["rm", "-f", P.Plan.requests_dir() ++ "/request"], St{True{}, svcs})
        Init.request.run(String.split(String.trim(text), ' '), classic, c, St.svcs(st))

def Init.request(classic: Bool, +c: P.Cfg, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  do IO<+List<S.Svc>>:
    +text : String <- Init.read(P.Plan.requests_dir() ++ "/request")
    Init.request.go(String.is_empty(String.trim(text)), text, classic, c, svcs)

# Buffered loop reads cache the compressed bytes on the pack's backing
# disk. Give those pages back once after boot. Use the same serial
# lookup as the snapshotter because the number of role disks varies.
def Init.assets.pack_disk(+dev: String) -> IO(Unit):
  match dev:
    case "":
      IO.pure(Unit, Unit{})
    case path:
      do IO<Unit>:
        _ : Result<&1, &1, U32 & String, U32 & U32> <- GS.Gsys.advise_pack(path)
        return Unit{}

def Init.assets.pack(vm: String) -> IO(Unit):
  match vm:
    case "":
      IO.pure(Unit, Unit{})
    case _:
      do IO<Unit>:
        +dev : String <- SD.Snapd.pack.disk(PK.Pack.disks.v7())
        Init.assets.pack_disk(dev)

# Queue one advisory operation at a time off the supervision loop.
# Missing assets and unsupported kernels leave the normal cache intact.
def Init.assets.release(paths: +List<String>) -> IO(Unit):
  match paths:
    case Nil{}:
      do IO<Unit>:
        r : Result<&1, &1, U32 & String, String> <- IO.get_env(PK.Pack.env.v7())
        Init.assets.pack(PK.Pack.guest.v7(Init.env_str(r)))
    case Con{+path, rest}:
      do IO<Unit>:
        _ : Result<&1, &1, U32 & String, U32 & U32> <- GS.Gsys.advise_unused(path)
        Init.assets.release(rest)

def Init.assets(due: Bool, +svcs: +List<S.Svc>) -> IO(Unit):
  match due:
    case False{}:
      IO.pure(Unit, Unit{})
    case True{}:
      do IO<Unit>:
        +paths : +List<String> = S.Sup.assets(svcs, P.Plan.bin())
        IO.spawn(Unit, Init.assets.release(S.Sup.assets.boot(paths, P.Plan.bin())))
        return Unit{}

# PID 1's life after boot: every second reap, then restart what is due,
# then serve a host request if one waits; the power button shuts the
# cluster down.
def Init.trim.go(trim: Bool, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  match trim:
    case True{}:
      do IO<+List<S.Svc>>:
        GS.Gs.trim_logs(P.Plan.host_dir() ++ "/logs")
        return svcs
    case False{}:
      IO.pure(+List<S.Svc>, svcs)

def Init.clock.go(sync: Bool, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  match sync:
    case True{}:
      do IO<+List<S.Svc>>:
        +st : St <- Init.steps([P.Plan.clock_sync()], St{True{}, svcs})
        return St.svcs(st)
    case False{}:
      IO.pure(+List<S.Svc>, svcs)

# Plan.fstrim: give the data disk's freed blocks back to the host.
def Init.fstrim.go(due: Bool, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  match due:
    case True{}:
      do IO<+List<S.Svc>>:
        +st : St <- Init.steps([P.Plan.fstrim()], St{True{}, svcs})
        return St.svcs(st)
    case False{}:
      IO.pure(+List<S.Svc>, svcs)

# --- Memory give-back (docs/ref/footprint-decisions.md M2, M4; review
# docs/ref/review-direct-commits-main.md F1-F3). PID 1 reads /proc in
# Bend, P.Plan.reclaim_turn and P.Plan.compact_turn decide, and the
# kernel writes go to the chore worker: one background computation that
# writes memory.reclaim or compact_memory, one at a time. File.write runs
# on an IO helper thread, so a write that takes seconds (dirty page cache
# on a slow data disk) stalls neither the reaping, the restarts, the host
# requests nor the power button. The channel has no room: a chore is
# handed over only while the worker waits, so a chore due while the last
# one still runs is skipped, not queued (no second reclaimer).

# One kernel write; its errors are ignored (memory.reclaim answers EAGAIN
# when it reclaimed less than asked).
def Init.chore.write(c: P.Chore) -> IO(Unit):
  match c:
    case P.Poke{+path, +text}:
      do IO<Unit>:
        r : Result<&1, &1, U32 & String, File> <- File.open(path, "w")
        ok : Bool <- Init.write.go(r, text)
        return Unit{}
    case _:
      IO.pure(Unit, Unit{})

def Init.chore.next(m: Maybe<&1, P.Chore>, again: IO(Unit)) -> IO(Unit):
  match m:
    case None{}:
      IO.pure(Unit, Unit{})
    case Some{c}:
      do IO<Unit>:
        Init.chore.write(c)
        again

def Init.chore.worker(n: Nat, +chan: Chan(P.Chore)) -> IO(Unit):
  match n:
    case 0n:
      IO.pure(Unit, Unit{})
    case 1n+p:
      do IO<Unit>:
        m : Maybe<&1, P.Chore> <- Chan.recv(P.Chore, chan)
        Init.chore.next(m, Init.chore.worker(p, chan))

# The chore worker's channel, with the worker started on it.
def Init.chore.start() -> IO(Chan(P.Chore)):
  do IO<Chan(P.Chore)>:
    +chan : Chan(P.Chore) <- Chan.new(P.Chore, 0)
    IO.spawn(Unit, Init.chore.worker(4294967295n, chan))
    return chan

def Init.chore.sent(r: Poll<&1, &1, Result<&1, &1, P.Chore, Unit>, P.Chore>) -> IO(Unit):
  match r:
    case Ready{x}:
      IO.pure(Unit, Unit{})
    case Wait{c}:
      Init.say("memory chore skipped: the last one still runs")

def Init.chore(c: P.Chore, +chan: Chan(P.Chore)) -> IO(Unit):
  match c:
    case P.Rest{}:
      IO.pure(Unit, Unit{})
    case P.Note{+text}:
      Init.say(text)
    case P.Poke{+path, +text}:
      do IO<Unit>:
        r : Poll<&1, &1, Result<&1, &1, P.Chore, Unit>, P.Chore> <- Chan.try_send(P.Chore, chan, P.Poke{path, text}, 0)
        Init.chore.sent(r)

def Init.mem.turned(t: P.Turn, +c: P.Gauge, +chan: Chan(P.Chore)) -> IO(P.Mem):
  match t:
    case P.Turn{g, ch}:
      do IO<P.Mem>:
        Init.chore(ch, chan)
        return P.Mem{g, c}

# Only the aggregate CPU line is needed. Its ten decimal counters fit
# in the first 512 bytes, regardless of how many per-CPU lines follow.
def Init.mem.cpu() -> IO(String):
  Init.read.limit("/proc/stat", 512)

def Init.mem.measured(r: P.Reclaim, +c: P.Gauge, +chan: Chan(P.Chore)) -> IO(P.Mem):
  match r:
    case P.Decided{turn}:
      Init.mem.turned(turn, c, chan)
    case P.MeasureCache{next}:
      do IO<P.Mem>:
        mi : String <- Init.read("/proc/meminfo")
        Init.mem.turned(P.Plan.reclaim.measured(P.MeasureCache{next}, mi), c, chan)

def Init.mem.reclaim.go(m: P.Mem, +chan: Chan(P.Chore)) -> IO(P.Mem):
  match m:
    case P.Mem{g, c}:
      do IO<P.Mem>:
        stat : String <- Init.mem.cpu()
        vm : String <- Init.read("/proc/vmstat")
        Init.mem.measured(P.Plan.reclaim.sample(g, stat, vm), c, chan)

# Every 30 s (P.Plan.reclaim_due), page cache goes back when the node is
# idle and the refault guard allows it.
def Init.mem.reclaim(due: Bool, +m: P.Mem, +chan: Chan(P.Chore)) -> IO(P.Mem):
  match due:
    case True{}:
      Init.mem.reclaim.go(m, chan)
    case False{}:
      IO.pure(P.Mem, m)

# Only an idle window can reach this probe. Keep the CPU baseline
# moving even when too few pages could benefit from compaction.
def Init.mem.compact.issue(c: P.Chore, +chan: Chan(P.Chore)) -> IO(Unit):
  match c:
    case P.Poke{path, text}:
      do IO<Unit>:
        order : String <- Init.read.limit("/sys/module/page_reporting/parameters/page_reporting_order", 32)
        buddy : String <- Init.read.limit("/proc/buddyinfo", 4096)
        Init.chore(Bool.pick(P.Chore, P.Plan.compact.fragmented(buddy, order), P.Poke{path, text}, P.Rest{}), chan)
    case _:
      IO.pure(Unit, Unit{})

def Init.mem.compact.go(m: P.Mem, +chan: Chan(P.Chore)) -> IO(P.Mem):
  match m:
    case P.Mem{g, c}:
      do IO<P.Mem>:
        stat : String <- Init.mem.cpu()
        +now : P.Gauge = P.Plan.gauge(stat)
        Init.mem.compact.issue(P.Plan.compact_turn(c, now), chan)
        return P.Mem{g, now}

# Every 10 min (P.Plan.compact_due), memory is compacted when the node was
# idle since the last run (or since boot) and free pages are fragmented.
def Init.mem.compact(due: Bool, +m: P.Mem, +chan: Chan(P.Chore)) -> IO(P.Mem):
  match due:
    case True{}:
      Init.mem.compact.go(m, chan)
    case False{}:
      IO.pure(P.Mem, m)

# The memory chores at this tick, on machines only (not in container
# mode, CH.Container.machine_maintenance).
def Init.mem(+machine: Bool, +tick: U32, +m: P.Mem, +chan: Chan(P.Chore)) -> IO(P.Mem):
  do IO<P.Mem>:
    +m2 : P.Mem <- Init.mem.reclaim(machine && P.Plan.reclaim_due(tick), m, chan)
    Init.mem.compact(machine && P.Plan.compact_due(tick), m2, chan)

# The state the memory chores start from: the compaction window opens now.
def Init.mem.start() -> IO(P.Mem):
  do IO<P.Mem>:
    stat : String <- Init.mem.cpu()
    return P.Plan.mem_init(stat)

def Init.cert_timer.go(due: Bool, cp: Bool, +c: P.Cfg, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  match due cp:
    case True{} True{}:
      do IO<+List<S.Svc>>:
        +st : St <- Init.certs_auto(c, St{True{}, svcs})
        return St.svcs(st)
    case _ _:
      IO.pure(+List<S.Svc>, svcs)

def Init.next_check(due: Bool, +now: Nat, +next: Nat) -> Nat:
  match due:
    case True{}:
      Nat.add(now, P.Plan.cert_check_ms())
    case False{}:
      next

# --- The network policy gate (src/guest/netpol.bend): the boot plan
# closed it before the kubelet started; while its marker says so, look
# each second at kube-router's KUBE-ROUTER-FORWARD chain, and once
# kube-router has finished a full sync (NP.Netpol.synced), open it.

# Write what `iptables -S KUBE-ROUTER-FORWARD` prints to path (emptied
# first), noting the daemons' exits while it runs.
def Init.netpol.look(+path: String, svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  do IO<+List<S.Svc>>:
    r : Result<&1, &1, U32 & String, File> <- File.open(path, "w")
    _ : Bool <- Init.write.go(r, "")
    rp : Result<&1, &1, U32 & String, U32> <- Proc.start(NP.Netpol.iptables(), Init.lin(NP.Netpol.probe_args()), path)
    +pid : U32 <- Init.start_pid(rp)
    f : Fed <- Init.wait(Init.wait_fuel(U32.is_eq(pid, 0)), pid, svcs)
    return Fed.svcs(f)

def Init.netpol.open(synced: Bool, run: +List<P.Step> -> St -> IO(St), +data: String, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  match synced:
    case True{}:
      do IO<+List<S.Svc>>:
        Init.say("network policy controller synced: opening the pod traffic gate")
        +st : St <- run(NP.Netpol.open_in(data), St{True{}, svcs})
        return St.svcs(st)
    case False{}:
      IO.pure(+List<S.Svc>, svcs)

def Init.netpol.go(pending: Bool, run: +List<P.Step> -> St -> IO(St), +data: String, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  match pending:
    case True{}:
      do IO<+List<S.Svc>>:
        +s2 : +List<S.Svc> <- Init.netpol.look(NP.Netpol.probe_file_in(data), svcs)
        text : String <- Init.read(NP.Netpol.probe_file_in(data))
        Init.netpol.open(NP.Netpol.synced(text), run, data, s2)
    case False{}:
      IO.pure(+List<S.Svc>, svcs)

# One look, with the steps runner of the mode (a VM's or a host's) and the
# data dir it runs with.
def Init.netpol(run: +List<P.Step> -> St -> IO(St), +data: String, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  do IO<+List<S.Svc>>:
    text : String <- Init.read(NP.Netpol.marker_in(data))
    Init.netpol.go(NP.Netpol.pending(text), run, data, svcs)

def Init.netpol.vm(ss: +List<P.Step>, s: St) -> IO(St):
  do IO<St>:
    +opened : St <- Init.steps(ss, s)
    marker : String <- Init.read.limit("/run/vk8s-local-dns", 8)
    Init.steps(LD.LocalDns.after_sync(St.ok(opened) && String.eq(marker, "v1\n")), opened)

# PID 1's life after boot: every tick (P.Plan.tick_ms, 1 s) reap, then
# restart what is due, then serve a host request if one waits, and every
# 24 h on the control plane check certificate expiry; every 10 min trim
# the data disk; every 30 s reclaim page cache and every 10 min compact
# memory if idle (Init.mem, in the background); the power button shuts
# the cluster down.
def Init.supervise(n: Nat, +container: Bool, +classic: Bool, +c: P.Cfg, +cp: Bool, +next: Nat, +tick: U32, +m: P.Mem, +chan: Chan(P.Chore), svcs: +List<S.Svc>) -> IO(Unit):
  match n:
    case 0n:
      IO.pure(Unit, Unit{})
    case 1n+p:
      do IO<Unit>:
        IO.sleep(P.Plan.tick_ms())
        exits : List<(U32 & U32)> <- Proc.reap()
        +now : Nat <- IO.now()
        stop : Bool <- Init.stop_requested(container)
        +machine : Bool = CH.Container.machine_maintenance(container)
        +s2 : +List<S.Svc> = Init.exits_noted(exits, now, svcs)
        +s3 : +List<S.Svc> <- Init.start_due(U32.to_nat(64), s2, now)
        +s4 : +List<S.Svc> <- Init.request(classic, c, s3)
        +due : Bool = Nat.is_le(next, now)
        +s5 : +List<S.Svc> <- Init.cert_timer.go(due, cp, c, s4)
        +n2 : Nat = Init.next_check(due, now, next)
        +trim : Bool = U32.is_eq((tick % P.Plan.trim_every_ticks() : U32), 0)
        +s6 : +List<S.Svc> <- Init.trim.go(trim, s5)
        +s7 : +List<S.Svc> <- Init.clock.go(machine && U32.is_eq((tick % P.Plan.clock_every_ticks() : U32), 0), s6)
        +s8 : +List<S.Svc> <- Init.fstrim.go(machine && P.Plan.fstrim_due(tick), s7)
        Init.assets(S.Sup.asset_due(machine, tick), s8)
        +m2 : P.Mem <- Init.mem(machine, tick, m, chan)
        +s9 : +List<S.Svc> <- Init.netpol(Init.netpol.vm, P.Plan.data(), s8)
        Init.supervise.go(stop, container, s9, Init.supervise(p, container, classic, c, cp, n2, (tick + 1 : U32), m2, chan, s9))

def Init.name(r: Result<&1, &1, U32 & String, String>) -> String:
  match r:
    case Fail{e}:
      "vk8s"
    case Done{s}:
      s

def Init.port.read(m: Maybe<&2, U32>) -> U32:
  match m:
    case None{}:
      6443
    case Some{p}:
      p

def Init.port(r: Result<&1, &1, U32 & String, String>) -> U32:
  match r:
    case Fail{e}:
      6443
    case Done{s}:
      Init.port.read(U32.read(s))

def Init.env_or(r: Result<&1, &1, U32 & String, String>, +d: String) -> String:
  match r:
    case Fail{e}:
      d
    case Done{s}:
      s

def Init.sans.go(none: Bool, +san: String) -> +List<String>:
  match none:
    case True{}:
      Nil{}
    case False{}:
      String.split(san, ',')

# Classic mode (vk8s create --host-kubeconfig): the control plane and the
# syncer, which reads the host kubeconfig the CLI put on the share.
def Init.sans(+san: String) -> +List<String>:
  Init.sans.go(String.is_empty(san), san)

def Init.plan.cp(classic: Bool, +c: P.Cfg, +ns: String, +san: String) -> +List<P.Step>:
  match classic:
    case True{}:
      P.Plan.classic_x(c, P.Plan.host_dir() ++ "/host-kubeconfig", ns, Init.sans(san))
    case False{}:
      P.Plan.boot(c)

def Init.plan.cfg(classic: Bool, +name: String, +port: U32, +etcd: Bool, +svc: String) -> P.Cfg:
  match classic:
    case True{}:
      P.Plan.classic_cfg(name, port, etcd, svc)
    case False{}:
      P.Plan.default_cfg(name, port, etcd)

def Init.plan(worker: Bool, cache: Bool, +classic: Bool, +name: String, +port: U32, +etcd: Bool, +ip: String, +token: String, +ns: String, +svc: String, +san: String) -> +List<P.Step>:
  match worker cache:
    case True{} _:
      P.Plan.worker(P.WCfg{name, ip, token})
    case False{} True{}:
      P.Plan.cache()
    case False{} False{}:
      Init.plan.cp(classic, Init.plan.cfg(classic, name, port, etcd, svc), ns, san)

def Init.classic(classic: Bool, +cfg: J.Json, +c: P.Cfg, file: Bool, +plan: +List<P.Step>) -> +List<P.Step>:
  match classic:
    case True{}:
      VL.Values.classic(cfg, c, file, plan)
    case False{}:
      plan

# A vcluster.yaml on the share (vk8s create -f): its extraArgs go into the
# control plane's flags, privateNodes.kubelet.config into the kubelet
# configurations, and vk8s.nodes.proxyArp sets the node sysctls first (v6:
# the kernel has IPv6); the host validated it already. In classic mode
# the syncer reads it too, and its virtual scheduler adds kube-scheduler.
def Init.with_values(r: Result<&2, &2, String, J.Json>, +plan: +List<P.Step>, classic: Bool, +c: P.Cfg, file: Bool, v6: Bool) -> +List<P.Step>:
  match r:
    case Done{+cfg}:
      VL.Values.with_node(Init.classic(classic, cfg, c, file, plan), cfg, v6)
    case Fail{e}:
      plan

def Init.post.of(sp: VL.Split) -> +List<P.Step>:
  match sp:
    case VL.Split{pre, post}:
      post

# The steps after the share's mount: with the restore marker on the share
# (vk8s restore of an open-format snapshot, D12), those of
# P.Plan.boot_restore, which restore the store before the API server
# starts (rpost: that plan with the node's sets and layer store, split).
def Init.restore_post(restore: Bool, rpost: +List<P.Step>, post: +List<P.Step>) -> +List<P.Step>:
  match restore:
    case True{}:
      rpost
    case False{}:
      post

# Boot up to the share's mount, read its vcluster.yaml and, on a
# standalone control plane (cp), the restore marker, then the rest, with
# IPv6 off first when the kernel has it (P.Plan.with_ipv6_off: the
# node's own network namespace, a VM's or a node container's).
# controlPlane.standalone.joinNode.enabled false: the control plane runs
# without its node's daemons (VL.Values.join_node.v2, GOAL section 11).
def Init.join_node(r: Result<&2, &2, String, J.Json>, cp: Bool, +plan: +List<P.Step>) -> +List<P.Step>:
  match r:
    case Done{+cfg}:
      VL.Values.join_node.v2(cp, cfg, plan)
    case Fail{e}:
      plan

# gv: whether this node runs gVisor (P.Plan.gvisor_on); without it the
# runsc runtime and the gvisor RuntimeClass leave every step, the restore
# boot's too (P.Plan.with_gvisor).
# The node's extras (vk8s create --mount, --host-socket, --node-setup;
# src/guest/extras.bend): the share's node-extras file, which the host
# writes for a VM node. With a setup script, PID 1's children (containerd
# among them) get /usr/local/bin first on their PATH, where the script
# may put a runtime's shim.
def Init.extras.path(on: Bool) -> IO(Unit):
  match on:
    case True{}:
      do IO<Unit>:
        e : U32 <- Sys.setenv("PATH", GX.Extras.env_path())
        return Unit{}
    case False{}:
      IO.pure(Unit, Unit{})

def Init.extras.note(none: Bool, +e: GX.Extras) -> IO(Unit):
  match none:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      Init.say("node extras: " ++ Nat.show(List.length(&2, GX.Mnt, GX.Extras.mounts(e))) ++ " mount(s), "
        ++ Nat.show(List.length(&2, GX.Sock, GX.Extras.socks(e))) ++ " host socket(s), setup script "
        ++ Bool.pick(String, String.is_empty(GX.Extras.setup(e)), "none", GX.Extras.setup(e)))

def Init.extras() -> IO(GX.Extras):
  do IO<GX.Extras>:
    +text : String <- Init.read(GX.Extras.path())
    +e : GX.Extras = GX.Extras.parse(text)
    Init.extras.note(GX.Extras.is_none(e), e)
    Init.extras.path(Bool.not(String.is_empty(GX.Extras.setup(e))))
    return e

def Init.boot_plan(sp: VL.Split, classic: Bool, +cp: Bool, +c: P.Cfg, +gv: Bool, rplan: +List<P.Step>) -> IO(St):
  match sp:
    case VL.Split{pre, post}:
      do IO<St>:
        +s1 : St <- Init.steps(P.Plan.with_gvisor(gv, pre), St{True{}, []})
        +vtext : String <- Init.read(P.Plan.host_dir() ++ "/vcluster.yaml")
        +ex : GX.Extras <- Init.extras()
        mark : String <- Init.read(P.Plan.restore_marker())
        ndp : String <- Init.read("/proc/sys/net/ipv6/conf/all/proxy_ndp")
        +v6 : Bool = Bool.not(String.is_empty(ndp))
        +restore : Bool = cp && Bool.not(String.is_empty(String.trim(mark)))
        marker : String <- Init.read.limit(P.Plan.bin() ++ "/vk8s-paired-v1", 32)
        local : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_LOCAL_PODS")
        dns : String <- Init.read.limit(P.Plan.bin() ++ "/vk8s-dns-v1", 32)
        +bridge : Bool = cp && Bool.not(restore) && String.eq(Init.env_or(local, ""), "1")
        +steps : +List<P.Step> = GX.Extras.apply(ex, P.Plan.with_gvisor(gv, Init.join_node(CF.Config.parse(vtext), cp, P.Plan.with_ipv6_off(v6, NP.Netpol.with_cfg.v2(cp, c, Init.with_values(CF.Config.parse(vtext), Init.restore_post(restore, Init.post.of(VL.Values.split(rplan)), post), classic, c,
          Bool.not(String.is_empty(vtext)), v6))))))
        Init.steps.next(St.ok(s1), Init.steps(PC.Pair.plan(PC.Pair.enabled(cp, marker), c, LD.LocalDns.plan(LD.LocalDns.enabled(bridge, dns), LN.LocalNet.plan(bridge, steps))), s1), s1)

def Init.gvisor_note(on: Bool) -> String:
  match on:
    case True{}:
      "gVisor: on (the runsc runtime and the gvisor RuntimeClass)"
    case False{}:
      "gVisor: off (no gvisor set; vk8s create --gvisor turns it on)"

def Init.finished(ok: Bool) -> String:
  match ok:
    case True{}:
      "boot finished; supervising"
    case False{}:
      "boot FAILED; supervising what started (see the console and share/logs)"

# PID 1's boot.
def Init.container_guard.go(ok: Bool) -> IO(Unit):
  match ok:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      IO.die(Unit, 1, "container mode requires namespace PID 1 and a standalone control-plane or worker role")

def Init.container_guard(container: Bool, role: String, classic: Bool) -> IO(Unit):
  match container:
    case True{}:
      do IO<Unit>:
        stat : String <- Init.read("/proc/self/stat")
        Init.container_guard.go(String.starts_with(stat, "1 (") && CH.Container.supported(role, classic))
    case False{}:
      IO.pure(Unit, Unit{})

# On the shared layer store, ctr's imports (the plan's and node
# load-image's) unpack for the CRI's snapshotter: PID 1's children get
# CONTAINERD_SNAPSHOTTER (P.Plan.layers_env_name).
def Init.layers_env(on: Bool) -> IO(Unit):
  match on:
    case True{}:
      do IO<Unit>:
        Init.say("shared layer store: " ++ P.Plan.layers_dir() ++ ", snapshotter " ++ P.Plan.snapshotter_name())
        e : U32 <- Sys.setenv(P.Plan.layers_env_name(), P.Plan.snapshotter_name())
        return Unit{}
    case False{}:
      IO.pure(Unit, Unit{})

def Init.boot() -> IO(Unit):
  do IO<Unit>:
    Init.say("starting")
    r : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_NAME")
    +name : String = Init.name(r)
    rp : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_PORT")
    +port : U32 = Init.port(rp)
    rs : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_STORE")
    +etcd : Bool = String.eq(Init.name(rs), "etcd")
    rr : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_ROLE")
    ri : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_NODE_IP")
    rt : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_TOKEN")
    rm : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_MODE")
    rn : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_HOST_NAMESPACE")
    rc : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_SERVICE_CIDR")
    rx : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_EXTRA_SAN")
    rb : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_BACKEND")
    rv : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_SETS")
    # gVisor (docs/GOAL.md section 11): VK8S_GVISOR on a VM's command
    # line, else runsc in bin/ (a container node's bin/ is bound already)
    rg : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_GVISOR")
    runsc : Bool <- Init.has_file(P.Plan.bin() ++ "/runsc")
    +gv : Bool = P.Plan.gvisor_on(Init.env_or(rg, ""), runsc)
    +container : Bool = String.eq(Init.env_or(rb, ""), "container")
    +role : String = Init.name(rr)
    +classic : Bool = String.eq(Init.env_or(rm, ""), "classic")
    Init.container_guard(container, role, classic)
    +svc : String = Init.env_or(rc, "10.96.0.0/12")
    +ip : String = Init.env_or(ri, "")
    +token : String = Init.env_or(rt, "")
    # the role's asset sets, one disk each from /dev/vdc on, in this order
    # (docs/ref/footprint-decisions.md D1); none: the single assets disk
    # the shared layer store (VK8S_LAYERS=1 with the layers share, or in
    # a node container with the store bound at /mnt/layers-store): its
    # mount and the Bend snapshotter before containerd, and the CRI
    # snapshot annotations on for the snapshotter's ask (Plan.with_layers.v5)
    rl : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_LAYERS")
    +layers : Bool = P.Plan.layers_on.v2(container, role, Init.env_or(rl, ""))
    # the home's image cache ports (VK8S_CACHE_PORT, a word on the command
    # line; none: 15001), which every hosts.toml names
    rk : Result<&1, &1, U32 & String, String> <- IO.get_env(PT.Ports.cache_env())
    +cache : U32 = CLI.Cli.num(U32.read(String.trim(Init.env_or(rk, ""))), PT.Ports.cache_default())
    Init.layers_env(layers)
    +sets : +List<String> = Init.sans(Init.env_or(rv, ""))
    # the restore boot (an open-format snapshot's marker on the share)
    # is the same node: the sets' mounts, the shared layer store and its
    # snapshotter, the rshared / (it used to be the bare plan, so with
    # the layer store on containerd asked for a snapshotter nothing had
    # started: "snapshotter not loaded: bend", kvm-smoke 2026-11-25)
    +rplan : +List<P.Step> = P.Plan.with_cache_port(cache, P.Plan.with_rshared(Bool.not(container), P.Plan.with_layers.v5(layers, container,
      P.Plan.with_sets(sets, P.Plan.boot_restore(CH.Container.cfg(container, ip, P.Plan.default_cfg(name, port, etcd)), True{})))))
    # the timer slack (P.Plan.with_slack) right after /proc, before any
    # service, so every process PID 1 starts inherits it
    +plan : +List<P.Step> = P.Plan.with_cache_port(cache, P.Plan.with_slack(Bool.not(container), P.Plan.with_rshared(Bool.not(container), P.Plan.with_layers.v5(layers, container, CH.Container.adapt(container, CH.Container.select(container, String.eq(role, "worker"),
      CH.Container.cfg(container, ip, P.Plan.default_cfg(name, port, etcd)), P.WCfg{name, ip, token},
      P.Plan.with_sets(sets, Init.plan(String.eq(role, "worker"), String.eq(role, "cache"), classic,
        name, port, etcd, ip, token, Init.env_or(rn, "vcluster-" ++ name), svc, Init.env_or(rx, "")))))))))
    +cp : Bool = Bool.not(classic) && Bool.not(String.eq(role, "worker")) && Bool.not(String.eq(role, "cache"))
    Init.say(Init.gvisor_note(gv))
    +st : St <- Init.boot_plan(VL.Values.split(plan), classic, cp, CH.Container.cfg(container, ip, Init.plan.cfg(classic, name, port, etcd, svc)), gv, rplan)
    Init.say(Init.finished(St.ok(st)))
    +t0 : Nat <- IO.now()
    +chan : Chan(P.Chore) <- Init.chore.start()
    +m : P.Mem <- Init.mem.start()
    Init.supervise(U32.to_nat(4294967295), container, classic, CH.Container.cfg(container, ip, P.Plan.default_cfg(name, port, etcd)), String.eq(role, "") || String.eq(role, "vk8s") || String.eq(role, "control-plane"),
      Nat.add(t0, P.Plan.cert_check_ms()), 1, m, chan, St.svcs(st))

# --- The node host (role node-host; docs/ref/explore-linux-hosts.md
# Phase 6 C4): the shared VM that runs every container-mode node on
# macOS. PID 1 boots HN.Nh.boot (the machine layer, the data disk and
# sets, the share, the nodes' assets overlay), then each second reaps,
# serves a request of the Mac (HN.Nh.parse: up, join, down, pause,
# resume) by running the steps HN.Nh.up, HN.Nh.join, HN.Nh.down and
# HN.Nh.freeze make, writes runc's container list to the share for
# `vk8s list` after each request and every 30 s, and runs a cluster VM's
# periodic chores (HN.Nh.chores). The power button shuts the VM down.

def Nhi.first.go(ok: Bool, +c: String, more: IO(String)) -> IO(String):
  match ok:
    case True{}:
      IO.pure(String, c)
    case False{}:
      more

# The first candidate path that exists ("" when none does).
def Nhi.first(cs: +List<String>) -> IO(String):
  match cs:
    case Nil{}:
      IO.pure(String, "")
    case Con{+c, t}:
      do IO<String>:
        r : Result<&1, &1, U32 & String, File> <- File.open(c, "r")
        ok : Bool <- Init.exists_path(r)
        Nhi.first.go(ok, c, Nhi.first(t))

def Nhi.tools() -> IO(HN.Tools):
  do IO<HN.Tools>:
    +ip : String <- Nhi.first(HN.Nh.candidates("ip"))
    +cpio : String <- Nhi.first(HN.Nh.candidates("cpio"))
    return HN.Tools{ip, cpio, HN.Nh.iptables(), HN.Nh.runc()}

# Every step, whatever each exits with (stopping and cleanup). Each
# starts from a clean state, so the log names as FAILED only the steps
# that failed (not every step after the first failure).
def Nhi.all(ss: List<&2, P.Step>, s: St) -> IO(St):
  match ss:
    case Nil{}:
      IO.pure(St, s)
    case Con{step, t}:
      do IO<St>:
        s2 : St <- Init.step(step, St{True{}, []})
        Nhi.all(t, St.with_ok(s, St.ok(s2)))

# Wait until a cgroup holds no process (n tries, 250 ms apart).
def Nhi.wait_empty(n: Nat, +path: String) -> IO(Bool):
  match n:
    case 0n:
      IO.pure(Bool, False{})
    case 1n+p:
      do IO<Bool>:
        exits : List<(U32 & U32)> <- Proc.reap()
        text : String <- Init.read(path)
        Init.or_retry(Bool.not(HN.Nh.populated(text)), Init.pause_then(Nhi.wait_empty(p, path)))

# A node that outlived its grace: its PID 1 killed (HN.Nh.kill), then
# whether its cgroup emptied within HN.Nh.kill_ms.
def Nhi.kill(gone: Bool, +runc: String, +name: String, +i: U32) -> IO(Bool):
  match gone:
    case True{}:
      IO.pure(Bool, True{})
    case False{}:
      do IO<Bool>:
        _ : St <- Nhi.all(HN.Nh.kill(runc, name, i), St{True{}, []})
        Nhi.wait_empty(Init.tries(HN.Nh.kill_ms()), HN.Nh.events(name, i))

# Delete node i (a down request is a cluster's delete): ask its PID 1 to
# stop (HN.Nh.stop_pre), give it vcluster's grace for a container it
# deletes (HN.Nh.delete_ms: `docker stop -t=1`), kill what is left, then
# remove its container, namespace and directory.
def Nhi.stop(+ip: String, +runc: String, +name: String, +i: U32) -> IO(Unit):
  do IO<Unit>:
    _ : St <- Nhi.all(HN.Nh.stop_pre(runc, name, i), St{True{}, []})
    gone : Bool <- Nhi.wait_empty(Init.tries(HN.Nh.delete_ms()), HN.Nh.events(name, i))
    dead : Bool <- Nhi.kill(gone, runc, name, i)
    Init.report(dead, "node " ++ RC.Ctr.id(name, i) ++ " still holds processes after the kill; removing it")
    _ : St <- Nhi.all(HN.Nh.stop_post(ip, runc, name, i), St{True{}, []})
    return Unit{}

def Nhi.stop_all(ns: List<&2, U32>, +ip: String, +runc: String, +name: String) -> IO(Unit):
  match ns:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Con{+i, t}:
      do IO<Unit>:
        Nhi.stop(ip, runc, name, i)
        Nhi.stop_all(t, ip, runc, name)

# A table's rules (`iptables -t TABLE -S`, HN.Nh.list_rules), read from
# a file under /run that goes again.
def Nhi.rules(+iptables: String, +table: String) -> IO(String):
  do IO<String>:
    +tmp : String = "/run/vk8s/rules." ++ table
    _ : Bool <- GS.Gs.unlinks([tmp])
    r : Result<&1, &1, U32 & String, U32> <- Proc.start(iptables, Init.lin(HN.Nh.list_rules(table)), tmp)
    +pid : U32 <- Init.start_pid(r)
    f : Fed <- Init.wait(Init.wait_fuel(U32.is_eq(pid, 0)), pid, [])
    text : String <- Init.read(tmp)
    _ : Bool <- GS.Gs.unlinks([tmp])
    return text

# After a down request, on the console: what of the cluster is left in
# the VM's own mount namespace and in its rules, and the loop devices in
# use in the whole VM (HN.Nh.after). A node's layer mounts were in its
# container's mount namespace and went with it; the kernel frees their
# loop devices a moment after the last process is gone.
def Nhi.after(+iptables: String, +name: String) -> IO(Unit):
  do IO<Unit>:
    mounts : String <- Init.read("/proc/mounts")
    parts : String <- Init.read("/proc/partitions")
    nat : String <- Nhi.rules(iptables, "nat")
    filter : String <- Nhi.rules(iptables, "filter")
    Init.say(HN.Nh.after(name, HN.Nh.mounts_left(mounts, name), HN.Nh.rules_left(name, nat, filter), HN.Nh.loops(parts)))

def Nhi.ports.or_default(r: Result<&2, &2, String, PT.Ports>) -> PT.Ports:
  match r:
    case Done{p}:
      p
    case Fail{e}:
      PT.Ports.default()

# The home's ports, from the words on the node host's kernel command line
# (CLI.Cli.port_words; none: the defaults).
def Nhi.ports() -> IO(PT.Ports):
  do IO<PT.Ports>:
    rc : Result<&1, &1, U32 & String, String> <- IO.get_env(PT.Ports.cache_env())
    rl : Result<&1, &1, U32 & String, String> <- IO.get_env(PT.Ports.layers_env())
    rn : Result<&1, &1, U32 & String, String> <- IO.get_env(PT.Ports.nodehost_env())
    return Nhi.ports.or_default(PT.Ports.of(Init.env_or(rc, ""), Init.env_or(rl, ""), Init.env_or(rn, "")))

def Nhi.down(t: HN.Tools, +name: String, +k: U32, +ws: List<&2, U32>) -> IO(Bool):
  match t:
    case HN.Tools{+ip, cpio, +iptables, +runc}:
      do IO<Bool>:
        Nhi.stop_all(HN.Nh.nodes(ws), ip, runc, name)
        _ : St <- Nhi.all(HN.Nh.unlink(ip, k, ws), St{True{}, []})
        +ports : PT.Ports <- Nhi.ports()
        _ : St <- Nhi.all(HN.Nh.down.v2(PT.Ports.nodehost(ports), ip, iptables, name, k), St{True{}, []})
        Nhi.after(iptables, name)
        return True{}

def Nhi.freeze(t: HN.Tools, +verb: String, +name: String, ws: List<&2, U32>) -> IO(Bool):
  match t:
    case HN.Tools{ip, cpio, iptables, +runc}:
      do IO<Bool>:
        _ : St <- Nhi.all(HN.Nh.freeze(runc, verb, name, Con{0, ws}), St{True{}, []})
        return True{}

def Nhi.run(+steps: +List<P.Step>) -> IO(Bool):
  do IO<Bool>:
    +st : St <- Init.steps(steps, St{True{}, []})
    return St.ok(st)

# A request's action: up and join stop at the first failure (and answer
# failed); down and pause or resume run every step; a bad request fails.
# lay: the new node uses the shared layer store (HN.Nh.req_on).
def Nhi.op(op: HN.Op, t: HN.Tools, +arch: String, +lay: Bool) -> IO(Bool):
  match op:
    case HN.Up{+name, +k, etcd}:
      IO.bind(PT.Ports, Bool, Nhi.ports(), p => Nhi.run(HN.Nh.up.v3(t, name, k, etcd, arch, lay, p)))
    case HN.Join{+name, +k, +i, +token}:
      IO.bind(PT.Ports, Bool, Nhi.ports(), p => Nhi.run(HN.Nh.join.v3(t, name, k, i, token, arch, lay, p)))
    case HN.Down{+name, +k, +ws}:
      Nhi.down(t, name, k, ws)
    case HN.Freeze{+verb, +name, ws}:
      Nhi.freeze(t, verb, name, ws)
    case HN.Bad{}:
      do IO<Bool>:
        Init.say("node host: refusing a request it does not know")
        return False{}

# runc's container list on the share (HN.Nh.list_file), replaced whole.
def Nhi.list(due: Bool) -> IO(Unit):
  match due:
    case True{}:
      do IO<Unit>:
        +tmp : String = HN.Nh.list_file() ++ ".tmp"
        _ : St <- Init.bb(["rm", "-f", tmp], St{True{}, []})
        r : Result<&1, &1, U32 & String, U32> <- Proc.start(HN.Nh.runc(), Init.lin(RC.Ctr.runc(["list"])), tmp)
        +pid : U32 <- Init.start_pid(r)
        f : Fed <- Init.wait(Init.wait_fuel(U32.is_eq(pid, 0)), pid, [])
        _ : Bool <- GS.Gs.rename(tmp, HN.Nh.list_file())
        return Unit{}
    case False{}:
      IO.pure(Unit, Unit{})

# Write runc's list until it shows the row the request must leave
# (HN.Nh.shown; n tries, 250 ms apart): `runc run -d` is spawned, not
# waited for, and registers its container a moment later. Whether a list
# showed it; the list on the share is then that one.
def Nhi.settle(n: Nat, +id: String, +state: String) -> IO(Bool):
  match n:
    case 0n:
      IO.pure(Bool, False{})
    case 1n+p:
      do IO<Bool>:
        Nhi.list(True{})
        text : String <- Init.read(HN.Nh.list_file())
        Init.or_retry(HN.Nh.shown(HN.Want{id, state}, text), Init.pause_then(Nhi.settle(p, id, state)))

# After a request's steps, before its answer: the list on the share. A
# request whose steps worked is done only once a list shows its effect
# (HN.Nh.want, within HN.Nh.settle_ms); one whose steps failed gets the
# list as it is.
def Nhi.settled(ok: Bool, w: HN.Want) -> IO(Bool):
  match ok:
    case True{}:
      match w:
        case HN.Want{+id, +state}:
          do IO<Bool>:
            n : Nat <- Init.scaled_tries(HN.Nh.settle_ms())
            +shown : Bool <- Nhi.settle(n, id, state)
            Init.report(shown, "runc's list does not show " ++ id ++ " " ++ state)
            return shown
    case False{}:
      do IO<Bool>:
        Nhi.list(True{})
        return False{}

# lay: the VM mounted the shared layer store (Nhi.boot). An up or join
# request whose last word asks for the store (HN.Nh.parse.v2) starts its
# node on it only then.
def Nhi.request.run(ws: List<&2, String>, +arch: String, lay: Bool) -> IO(Unit):
  match ws:
    case Con{+id, +rest}:
      do IO<Unit>:
        Init.say("node host request " ++ id ++ ": " ++ String.join(rest, " "))
        +t : HN.Tools <- Nhi.tools()
        ran : Bool <- Nhi.op(HN.Nh.req_op(HN.Nh.parse.v2(rest)), t, arch, HN.Nh.req_on(HN.Nh.parse.v2(rest), lay))
        ok : Bool <- Nhi.settled(ran, HN.Nh.want(HN.Nh.req_op(HN.Nh.parse.v2(rest))))
        _ : St <- Init.write(P.Plan.requests_dir() ++ "/response", id ++ Init.request.answer(ok), St{True{}, []})
        return Unit{}
    case _:
      IO.pure(Unit, Unit{})

def Nhi.request.go(empty: Bool, +text: String, +arch: String, lay: Bool) -> IO(Unit):
  match empty:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      do IO<Unit>:
        _ : St <- Init.bb(["rm", "-f", P.Plan.requests_dir() ++ "/request"], St{True{}, []})
        Nhi.request.run(String.split(String.trim(text), ' '), arch, lay)

# A request from the Mac, if one waits (P.Plan.requests_dir, as the
# cluster VMs take theirs); whether one did.
def Nhi.request(+arch: String, lay: Bool) -> IO(Bool):
  do IO<Bool>:
    +text : String <- Init.read(P.Plan.requests_dir() ++ "/request")
    +empty : Bool = String.is_empty(String.trim(text))
    Nhi.request.go(empty, text, arch, lay)
    return Bool.not(empty)

# The share's logs trimmed (GS.Gs.trim_logs), when due.
def Nhi.trim(due: Bool) -> IO(Unit):
  match due:
    case True{}:
      GS.Gs.trim_logs(P.Plan.host_dir() ++ "/logs")
    case False{}:
      IO.pure(Unit, Unit{})

def Nhi.serve.go(pressed: Bool, again: IO(Unit)) -> IO(Unit):
  match pressed:
    case True{}:
      Init.shutdown([])
    case False{}:
      again

# Every tick (P.Plan.tick_ms): reap, serve a request (which writes runc's
# list before its answer, Nhi.settled), write the list every 30 s
# (HN.Nh.list_due: a node that died shows then), and run the periodic
# chores a cluster VM's PID 1 runs (the log trim, Nhi.trim; HN.Nh.chores.v3:
# clock and fstrim, each whatever the other answers; Init.mem: idle
# reclaim and compaction in the background). None of them is a process
# (SO.Sysop.of, host/gsys.bend).
def Nhi.serve(n: Nat, +arch: String, +tick: U32, +m: P.Mem, +chan: Chan(P.Chore), +lay: Bool) -> IO(Unit):
  match n:
    case 0n:
      IO.pure(Unit, Unit{})
    case 1n+p:
      do IO<Unit>:
        IO.sleep(P.Plan.tick_ms())
        exits : List<(U32 & U32)> <- Proc.reap()
        presses : U32 <- Sys.power()
        served : Bool <- Nhi.request(arch, lay)
        Nhi.list(Bool.not(served) && HN.Nh.list_due(tick))
        Nhi.trim(HN.Nh.every(tick, P.Plan.trim_every_ticks()))
        _ : St <- Nhi.all(HN.Nh.chores.v3(tick), St{True{}, []})
        +m2 : P.Mem <- Init.mem(True{}, tick, m, chan)
        Nhi.serve.go(Bool.not(U32.is_eq(presses, 0)), Nhi.serve(p, arch, (tick + 1 : U32), m2, chan, lay))

# The shared layer store (HN.Nh.layers_mount): the Mac started this VM
# with the store's share when the kernel command line says VK8S_LAYERS=1
# (HN.Nh.flags.v2). Whether the share is mounted: only then does a node
# container bind it. PID 1 says so on its share (HN.Nh.layers_ack) before
# it says ready, so a create reads it once it has seen ready; a mount
# that fails does not stop the boot.
def Nhi.layers(+on: Bool) -> IO(Bool):
  do IO<Bool>:
    +st : St <- Init.steps(HN.Nh.layers_mount(on), St{True{}, []})
    +have : Bool = on && St.ok(st)
    Init.say(Bool.pick(String, have, "node host: shared layer store at " ++ HN.Nh.layers_store(),
      Bool.pick(String, on, "node host: the layers share did not mount; nodes unpack their layers themselves", "node host: no shared layer store")))
    _ : St <- Init.write(HN.Nh.layers_ack(), HN.Nh.layers_mark(have), St{True{}, []})
    return have

# The rest of the boot plan (the ready marker), when the first part
# worked: a failed boot says ready no more than before.
def Nhi.boot.tail(ok: Bool) -> IO(Bool):
  match ok:
    case True{}:
      do IO<Bool>:
        +st : St <- Init.steps(HN.Nh.boot_tail(), St{True{}, []})
        return St.ok(st)
    case False{}:
      IO.pure(Bool, False{})

# The boot plan in its two parts (HN.Nh.boot_head and HN.Nh.boot_tail
# are HN.Nh.boot, law nodehost.boot_parts), the store between them.
def Nhi.boot(+arch: String, +sets: String) -> IO(Unit):
  do IO<Unit>:
    Init.say("node host: starting")
    +st : St <- Init.steps(P.Plan.with_slack(True{}, HN.Nh.boot_head(Init.sans(sets))), St{True{}, []})
    rl : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_LAYERS")
    +lay : Bool <- Nhi.layers(St.ok(st) && String.eq(Init.env_or(rl, ""), "1"))
    ok : Bool <- Nhi.boot.tail(St.ok(st))
    Init.say(Init.finished(ok))
    +chan : Chan(P.Chore) <- Init.chore.start()
    +m : P.Mem <- Init.mem.start()
    Nhi.serve(U32.to_nat(4294967295), arch, 0, m, chan, lay)

def Init.boot.pick(nh: Bool) -> IO(Unit):
  match nh:
    case True{}:
      do IO<Unit>:
        ra : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_ARCH")
        rv : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_SETS")
        Nhi.boot(Init.arch(ra), Init.env_or(rv, ""))
    case False{}:
      Init.boot()

# PID 1 of a VM: the node host (VK8S_ROLE=node-host) or a cluster's VM.
def Init.boot.role() -> IO(Unit):
  do IO<Unit>:
    rr : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_ROLE")
    Init.boot.pick(String.eq(Init.name(rr), "node-host"))

# --- Native mode (docs/ref/explore-linux-hosts.md Phase 5, N1 and N2):
# vk8s on a Linux host as a normal process, not PID 1, with the native
# plan of src/standalone/native.bend (the cluster layer relocated under a
# data dir, no machine step). It supervises its daemons as PID 1 does; on
# SIGTERM or SIGINT it stops them one at a time, last started first, then
# exits. It signals nothing but its own daemons (N.Native.stop_pids), each
# only while its table still holds it (N.Native.signal_now): no kill(-1),
# no umount, no poweroff. A SIGTERM or SIGINT during boot ends the boot
# at once (N.Native.go_on); a boot command that does not exit is killed
# and reaped (N.Native.orphan). The data dir and the share are 0700, the
# kubeconfig 0600 (N.Native.lock), and kubectl's cache is in the data dir
# (N.Native.cache_dir).

def NInit.wait.term(quiet: Bool, svcs: +List<S.Svc>, again: IO(Fed)) -> IO(Fed):
  match quiet:
    case True{}:
      again
    case False{}:
      IO.pure(Fed, Fed{None{}, svcs})

def NInit.wait.go(st: Maybe<&2, U32>, +terms: U32, svcs: +List<S.Svc>, again: IO(Fed)) -> IO(Fed):
  match st:
    case Some{c}:
      IO.pure(Fed, Fed{Some{c}, svcs})
    case None{}:
      NInit.wait.term(U32.is_eq(terms, 0), svcs, again)

# Init.wait for a host: a pending SIGTERM or SIGINT ends the wait too, as
# if it timed out (the command is then killed and reaped).
def NInit.wait(n: Nat, +pid: U32, svcs: +List<S.Svc>) -> IO(Fed):
  match n:
    case 0n:
      IO.pure(Fed, Fed{None{}, svcs})
    case 1n+p:
      do IO<Fed>:
        exits : List<(U32 & U32)> <- Proc.reap()
        +now : Nat <- IO.now()
        terms : U32 <- Sys.pending()
        +f : Fed = Init.feed(exits, pid, now, Fed{None{}, svcs})
        NInit.wait.go(Fed.status(f), terms, Fed.svcs(f), Init.sleep_then(NInit.wait(p, pid, Fed.svcs(f))))

def NInit.retry(quiet: Bool, retry: IO(Bool)) -> IO(Bool):
  match quiet:
    case True{}:
      retry
    case False{}:
      IO.pure(Bool, False{})

def NInit.or_retry(ok: Bool, +terms: U32, retry: IO(Bool)) -> IO(Bool):
  match ok:
    case True{}:
      IO.pure(Bool, True{})
    case False{}:
      NInit.retry(U32.is_eq(terms, 0), retry)

# Init.wait_tcp and Init.wait_file for a host: a pending SIGTERM or
# SIGINT ends the wait.
def NInit.wait_tcp(n: Nat, +host: String, +port: U32) -> IO(Bool):
  match n:
    case 0n:
      IO.pure(Bool, False{})
    case 1n+p:
      do IO<Bool>:
        r : Result<&1, &1, U32 & String, Socket> <- TCP.connect(host, port)
        ok : Bool <- Init.connected(r)
        terms : U32 <- Sys.pending()
        NInit.or_retry(ok, terms, Init.pause_then(NInit.wait_tcp(p, host, port)))

def NInit.wait_file(n: Nat, +path: String) -> IO(Bool):
  match n:
    case 0n:
      IO.pure(Bool, False{})
    case 1n+p:
      do IO<Bool>:
        r : Result<&1, &1, U32 & String, File> <- File.open(path, "r")
        ok : Bool <- Init.exists_path(r)
        terms : U32 <- Sys.pending()
        NInit.or_retry(ok, terms, Init.pause_then(NInit.wait_file(p, path)))

# A boot command that did not exit (N.Native.orphan): SIGKILL, then reap
# it (at most 5 s), so it does not outlive the runner.
def NInit.reap_orphan(kill: List<&2, U32>, svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  match kill:
    case Nil{}:
      IO.pure(+List<S.Svc>, svcs)
    case Con{+pid, rest}:
      do IO<+List<S.Svc>>:
        Init.say("native: killing pid " ++ U32.show(pid) ++ ", which did not exit")
        e : U32 <- Proc.signal(pid, 9)
        f : Fed <- Init.wait(250n, pid, svcs)
        return Fed.svcs(f)

# Init.run for a host: a command that has not exited when the wait ends
# (10 minutes times VK8S_WAIT_SCALE, or a SIGTERM or SIGINT) is killed
# and reaped, not forgotten.
# A captured program's output (Init.run.out) goes through out, a file in
# the data dir.
def NInit.run_cmd.out(+cap: Bool, +out: String, +prog: String, +args: +List<String>, s: St) -> IO(St):
  match s:
    case St{ok, svcs}:
      do IO<St>:
        Init.out.clear(cap, out)
        r : Result<&1, &1, U32 & String, U32> <- Proc.start(prog, Init.lin(args), Init.out.log(cap, out))
        +pid : U32 <- Init.start_pid(r)
        e : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_WAIT_SCALE")
        +f : Fed <- NInit.wait(CLI.Cli.wait_tries(Init.wait_fuel(U32.is_eq(pid, 0)), Init.env_str(e)), pid, svcs)
        +s2 : +List<S.Svc> <- NInit.reap_orphan(N.Native.orphan(Fed.status(f), pid), Fed.svcs(f))
        +st : St = Init.fed_st(Bool.and(ok, Bool.not(U32.is_eq(pid, 0))), Fed{Fed.status(f), s2})
        Init.out.pass(cap, out)
        Init.report(St.ok(st), prog ++ P.Plan.sh_words(args))
        return st

def NInit.run_cmd(+prog: String, +args: +List<String>, s: St) -> IO(St):
  NInit.run_cmd.out(False{}, "", prog, args, s)

def NInit.mkdir(+env: N.Env, +dir: String, s: St) -> IO(St):
  NInit.run_cmd(N.Native.busybox(env), ["mkdir", "-p", dir], s)

def NInit.write(+env: N.Env, +path: String, +text: String, s: St) -> IO(St):
  do IO<St>:
    +s1 : St <- NInit.mkdir(env, N.Native.dirname(path), s)
    r : Result<&1, &1, U32 & String, File> <- File.open(path, "w")
    +ok : Bool <- Init.write.go(r, text)
    Init.report(ok, "write " ++ path)
    return St.with_ok(s1, ok)

def NInit.add_daemon(+env: N.Env, +name: String, +prog: String, args: +List<String>, s: St) -> IO(St):
  match s:
    case St{ok, svcs}:
      do IO<St>:
        +now : Nat <- IO.now()
        +s2 : +List<S.Svc> = List.append(&2, S.Svc, svcs, [S.Sup.svc(name, prog, args, N.Native.log(env, name), now)])
        +s3 : +List<S.Svc> <- Init.start_due(U32.to_nat(64), s2, now)
        return St{ok, s3}

# A step on the host. Mounts and modules never reach here (N.Native.strip
# drops them); an unsupervised Spawn would outlive the runner, so it is
# refused too.
def NInit.step(+env: N.Env, step: P.Step, +s: St) -> IO(St):
  match step:
    case P.Write{+path, +text}:
      NInit.write(env, path, text, s)
    case P.Run{+prog, +args}:
      do IO<St>:
        Init.say("run " ++ prog ++ P.Plan.sh_words(args))
        NInit.run_cmd.out(SO.Sysop.captured(prog), N.Native.data(env) ++ "/" ++ SO.Sysop.capture_name(), prog, args, s)
    case P.Daemon{+name, +prog, +args}:
      do IO<St>:
        +s1 : St <- NInit.mkdir(env, N.Native.logs(env), s)
        NInit.add_daemon(env, name, prog, args, s1)
    case P.WaitTcp{+host, +port, +ms}:
      do IO<St>:
        n : Nat <- Init.scaled_tries(ms)
        ok : Bool <- NInit.wait_tcp(n, host, port)
        Init.waited(ok, host ++ ":" ++ U32.show(port), s)
    case P.WaitFile{+path, +ms}:
      do IO<St>:
        n : Nat <- Init.scaled_tries(ms)
        ok : Bool <- NInit.wait_file(n, path)
        Init.waited(ok, path, s)
    case P.Stop{+names}:
      do IO<St>:
        Init.say("stop" ++ P.Plan.sh_words(names))
        Init.signal_all(N.Native.safe_pids(S.Sup.pids_named(St.svcs(s), names)), 15)
        return s
    case P.Log{+text}:
      do IO<St>:
        Init.say(text)
        return s
    case _:
      do IO<St>:
        Init.say("native: refusing a step that only the VM runs")
        return St.with_ok(s, False{})

# Steps run in order; the first failure, or a SIGTERM or SIGINT, stops
# the boot (N.Native.go_on).
def NInit.steps(+env: N.Env, ss: List<&2, P.Step>, s: St) -> IO(St):
  match ss:
    case Nil{}:
      IO.pure(St, s)
    case Con{step, t}:
      do IO<St>:
        +s2 : St <- NInit.step(env, step, s)
        terms : U32 <- Sys.pending()
        Init.steps.next(N.Native.go_on(St.ok(s2), terms), NInit.steps(env, t, s2), s2)

# Init.stop_each for a host: before each SIGTERM, the current table
# (N.Native.signal_now) says whether the pid is still the daemon's. A
# daemon that exited while an earlier one stopped is reaped, and the host
# may have given its pid to another process.
def NInit.stop_each(pids: List<&2, U32>, +svcs: +List<S.Svc>) -> IO(+List<S.Svc>):
  match pids:
    case Nil{}:
      IO.pure(+List<S.Svc>, svcs)
    case Con{+pid, rest}:
      do IO<+List<S.Svc>>:
        Init.signal_all(N.Native.signal_now(svcs, pid), 15)
        +s2 : +List<S.Svc> <- Init.stop_wait(Nat.div(S.Sup.stop_each_ms(), 100n), pid, svcs)
        NInit.stop_each(rest, s2)

# Stop the runner's own daemons, last started first, each given
# Sup.stop_each_ms to exit after SIGTERM; then SIGKILL to those of them
# still running. Nothing else is signalled: every signal goes to a pid
# that the table holds at that moment, and only the runner reaps.
def NInit.shutdown(+svcs: +List<S.Svc>) -> IO(Unit):
  do IO<Unit>:
    Init.say("native: stop order: " ++ String.join(N.Native.stop_names(svcs), " "))
    +s2 : +List<S.Svc> <- NInit.stop_each(N.Native.stop_pids(svcs), svcs)
    Init.signal_all(N.Native.stop_pids(s2), 9)
    IO.sleep(250)
    exits : List<(U32 & U32)> <- Proc.reap()
    +now : Nat <- IO.now()
    Init.say("native: stopped; still running:" ++ Init.running_names(Init.exits_noted(exits, now, s2)))

def NInit.supervise.go(term: Bool, +svcs: +List<S.Svc>, again: IO(Unit)) -> IO(Unit):
  match term:
    case True{}:
      NInit.shutdown(svcs)
    case False{}:
      again

# Every second: reap, restart what is due, and on SIGTERM or SIGINT shut
# down. (The VM's periodic chores, clock, fstrim and reclaim, are the
# host's own business here.)
def NInit.supervise(n: Nat, +env: N.Env, svcs: +List<S.Svc>) -> IO(Unit):
  match n:
    case 0n:
      IO.pure(Unit, Unit{})
    case 1n+p:
      do IO<Unit>:
        IO.sleep(1000)
        exits : List<(U32 & U32)> <- Proc.reap()
        +now : Nat <- IO.now()
        sigs : U32 <- Sys.term()
        +s2 : +List<S.Svc> = Init.exits_noted(exits, now, svcs)
        +s3 : +List<S.Svc> <- Init.start_due(U32.to_nat(64), s2, now)
        +s4 : +List<S.Svc> <- Init.netpol(ss => s => NInit.steps(env, ss, s), N.Native.data(env), s3)
        NInit.supervise.go(Bool.not(U32.is_eq(sigs, 0)), s4, NInit.supervise(p, env, s4))

# After the boot: supervise, or, when a SIGTERM or SIGINT came during
# boot, stop the daemons started so far and exit.
def NInit.after(quiet: Bool, +env: N.Env, +st: St) -> IO(Unit):
  match quiet:
    case True{}:
      do IO<Unit>:
        Init.say(Init.finished(St.ok(st)))
        NInit.supervise(U32.to_nat(4294967295), env, St.svcs(st))
    case False{}:
      do IO<Unit>:
        Init.say("native: SIGTERM or SIGINT during boot; stopping")
        NInit.shutdown(St.svcs(st))

def NInit.is_smoke(+args: +List<String>) -> Bool:
  match args:
    case Con{a, Con{m, Con{x, t}}}:
      String.eq(x, "smoke")
    case _:
      False{}

def NInit.plan(smoke: Bool, +env: N.Env, +o: NH.Opts, +c: P.Cfg) -> +List<P.Step>:
  match smoke:
    case True{}:
      N.Native.smoke(env, c)
    case False{}:
      NP.Netpol.native_boot.v3(env, o, c)

# The share's vcluster.yaml (vk8s create -f): its extraArgs and kubelet
# configuration, as a guest applies them; the host's preflight asked for
# its node sysctls.
def NInit.values(r: Result<&2, &2, String, J.Json>, +plan: +List<P.Step>) -> +List<P.Step>:
  match r:
    case Done{+cfg}:
      VL.Values.with_values(plan, cfg)
    case Fail{e}:
      plan

def NInit.run(ok: Bool, +env: N.Env, +plan: +List<P.Step>) -> IO(Unit):
  match ok:
    case False{}:
      do IO<Unit>:
        Init.say("native: VK8S_DATA must be an absolute directory other than /, and every VK8S_* path absolute, with only letters, digits and / . _ - + @ , : =")
        IO.exit(1)
    case True{}:
      do IO<Unit>:
        Init.say("native: data in " ++ N.Native.data(env))
        ec : U32 <- Sys.setenv("KUBECACHEDIR", N.Native.cache_dir(env))
        Init.report(U32.is_eq(ec, 0), "setenv KUBECACHEDIR")
        +s0 : St <- NInit.run_cmd(N.Native.busybox(env), N.Native.private_mkdir(env), St{True{}, []})
        +s1 : St <- NInit.run_cmd(N.Native.busybox(env), N.Native.private_chmod(env), s0)
        +s2 : St <- NInit.mkdir(env, N.Native.logs(env), s1)
        +st : St <- Init.steps.next(St.ok(s2), NInit.steps(env, plan, s2), s2)
        terms : U32 <- Sys.pending()
        NInit.after(U32.is_eq(terms, 0), env, st)

# A native host node on the shared layer store: the supervisor's
# children get ctr's default snapshotter, as a VM node's
# (Init.layers_env), and the filler's address, the host's loopback
# (the snapshotter reads VK8S_LAYERS_ASK).
def NInit.layers_env(on: Bool, +store: String, +data: String) -> IO(Unit):
  match on:
    case True{}:
      do IO<Unit>:
        Init.say("native: shared layer store " ++ store ++ ", layers mount under " ++ NH.NHost.layers_mounts(data) ++ ", snapshotter "
          ++ P.Plan.snapshotter_name())
        a : U32 <- Sys.setenv(P.Plan.layers_env_name(), P.Plan.snapshotter_name())
        b : U32 <- Sys.setenv("VK8S_LAYERS_ASK", NH.NHost.layers_ask())
        return Unit{}
    case False{}:
      IO.pure(Unit, Unit{})

# `vk8s native [smoke]` (the systemd unit of src/standalone/native_host.bend
# runs it; `vk8s-init native` in the guest image): the native plan
# (NP.Netpol.native_boot.v3, or the reduced CI plan) from VK8S_DATA (required),
# VK8S_BIN, VK8S_SHARE, VK8S_ETC, VK8S_SELF, VK8S_BUSYBOX (N.Native.env_of's
# defaults when unset), VK8S_NAME, VK8S_STORE (etcd, or kine),
# VK8S_NODE_IP (default 127.0.0.1), VK8S_PORT (the API port, default
# 6443), VK8S_HOST_NODE (1: containerd and the kubelet on this host too),
# VK8S_ARCH (the image imports' platform) and VK8S_RESOLV (the pods'
# resolv.conf, default /etc/resolv.conf).
def NInit.main(+args: +List<String>) -> IO(Unit):
  do IO<Unit>:
    t0 : U32 <- Sys.term()
    rd : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_DATA")
    rb : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_BIN")
    rs : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_SHARE")
    re : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_ETC")
    rx : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_SELF")
    ry : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_BUSYBOX")
    rn : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_NAME")
    rt : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_STORE")
    ri : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_NODE_IP")
    rp : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_PORT")
    rh : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_HOST_NODE")
    ra : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_ARCH")
    rr : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_RESOLV")
    +env : N.Env = N.Native.env_of(Init.env_or(rd, ""), Init.env_or(rb, ""), Init.env_or(rs, ""), Init.env_or(re, ""),
      Init.env_or(rx, ""), Init.env_or(ry, ""))
    +port : U32 = Init.port(rp)
    +o : NH.Opts = NH.Opts{port, String.eq(Init.env_or(rh, "0"), "1"), Init.env_or(ra, ""), Init.env_or(rr, "/etc/resolv.conf")}
    +c : P.Cfg = NH.NHost.cfg(Init.name(rn), Init.env_or(ri, "127.0.0.1"), port, String.eq(Init.env_or(rt, ""), "etcd"))
    vtext : String <- Init.read(N.Native.share(env) ++ "/vcluster.yaml")
    # gVisor (docs/GOAL.md section 11): the cluster's bin/ holds runsc when
    # it was made with --gvisor (NH.NHost.sets.v2); VK8S_GVISOR overrides
    rg : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_GVISOR")
    rb2 : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_BIN")
    rd2 : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_DATA")
    runsc : Bool <- Init.has_file(N.Native.or(Init.env_or(rb2, ""), Init.env_or(rd2, "") ++ "/bin") ++ "/runsc")
    +gv : Bool = P.Plan.gvisor_on(Init.env_or(rg, ""), runsc)
    Init.say(Init.gvisor_note(gv))
    # the shared layer store (docs/GOAL.md section 11, the native half):
    # the unit names the host's store for the cluster that runs the
    # host's node (NH.NHost.unit.v2)
    rls : Result<&1, &1, U32 & String, String> <- IO.get_env(NH.NHost.layers_env_name())
    +lstore : String = Init.env_or(rls, "")
    +lon : Bool = NH.NHost.layers_native(lstore, NH.NHost.node(o))
    NInit.layers_env(lon, lstore, N.Native.data(env))
    NInit.run(N.Native.env_ok.v2(env), env, NH.NHost.with_layers(lon, env, lstore,
      N.Native.lock(env, P.Plan.with_gvisor(gv, NInit.values(CF.Config.parse(vtext), NInit.plan(NInit.is_smoke(args), env, o, c))))))

def Init.args(xs: List<String>) -> +List<String>:
  match xs:
    case Nil{}:
      Nil{}
    case Con{+x, t}:
      Con{x, Init.args(t)}

def Init.is_mode(+args: +List<String>, +mode: String) -> Bool:
  match args:
    case Con{a, Con{m, t}}:
      String.eq(m, mode)
    case _:
      False{}

def Init.dispatch.more(js: Bool, native: Bool, +args: +List<String>) -> IO(Unit):
  match js native:
    case True{} _:
      JS.JoinSrv.serve(JS.JoinSrv.cfg(args))
    case False{} True{}:
      NInit.main(args)
    case False{} False{}:
      Init.boot.role()

# argv[1] "syncer": the classic-mode syncer (host/syncer.bend), which the
# classic plan starts as a daemon; "kubelet-proxy": the fake kubelet alone
# (host/kubelet_proxy.bend), for tests; "join-server": the standalone
# /node/join server (host/join_server.bend), which the standalone plan
# starts as a daemon; "native": the control plane on a Linux host
# (NInit.main); anything else boots the VM as PID 1 (Init.boot.role).
def Init.dispatch(syncer: Bool, kp: Bool, js: Bool, native: Bool, +args: +List<String>) -> IO(Unit):
  match syncer kp:
    case True{} _:
      Sy.Syncer.main(args)
    case False{} True{}:
      KP.Kubelet.serve(KP.Kubelet.cfg(args))
    case False{} False{}:
      Init.dispatch.more(js, native, args)

# argv[1] "snapshotter": the node's containerd proxy snapshotter
# (host/snapshotter.bend), which a VM node on the shared layer store
# starts as a daemon (P.Plan.snapshotter); the rest as Init.dispatch.
def Init.dispatch.top(snap: Bool, +args: +List<String>) -> IO(Unit):
  match snap:
    case True{}:
      SD.Snapd.main(args)
    case False{}:
      Init.dispatch(Init.is_mode(args, "syncer"), Init.is_mode(args, "kubelet-proxy"), Init.is_mode(args, "join-server"),
        Init.is_mode(args, "native"), args)

# argv[1] "host-sockets": the node's host-socket proxy
# (host/host_socket.bend), which a VM node with host sockets starts as a
# daemon (GX.Extras.sock_steps); the rest as Init.dispatch.top.
def Init.dispatch.first(hs: Bool, +args: +List<String>) -> IO(Unit):
  match hs:
    case True{}:
      HS.HSock.main(args)
    case False{}:
      Init.dispatch.top(Init.is_mode(args, "snapshotter"), args)

def main() -> IO(Unit):
  do IO<Unit>:
    xs : List<String> <- IO.args()
    +args : +List<String> = Init.args(xs)
    Init.dispatch.first(Init.is_mode(args, GX.Extras.proxy_mode()), args)
