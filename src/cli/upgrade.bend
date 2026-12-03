import Base
import ./extras.bend as X
import ./cli.bend as C
import ./ctr.bend as R
import ./lan_wire.bend as LW
import ./idle.bend as ID
import ../guest/extras.bend as G

# vk8s create NAME --upgrade without a reboot (vk8s design; vcluster has
# no equivalent: its create --upgrade always recreates the control plane).
# A change of the host sockets (--host-socket) or a new run of the node
# setup (--node-setup) reaches a running cluster's VMs through PID 1's
# request channel when nothing else that the VMs were started with
# changed. Anything else, and anything unsure, restarts the VMs as
# before.
#
# The host compares the cluster's cluster.env with the upgrade's settings
# (Want: the flags, VK8S_GVISOR, VK8S_IDLE_SLEEP, VK8S_NODE_EXTRAS, the
# guest assets this binary would boot, and whether every VM runs) and
# gets a Plan: Reboot with the first reason found, or Live with the host
# socket changes and whether the setup script runs again.

type SockChange is Data:
  SockAdd{guest: String, host: String}
  SockDel{guest: String, host: String}

# port 0: keep the cluster's; nodes 0: keep its workers; gvisor and idle:
# VK8S_GVISOR and VK8S_IDLE_SLEEP ("" when unset); extras: VK8S_NODE_EXTRAS;
# assets: Upgrade.assets_id.
type Want is Data:
  Want{port: U32, cpus: U32, mem: U32, etcd: Bool, nodes: U32, gvisor: String, idle: String, extras: String, assets: String,
    running: Bool}

type Plan is Data:
  Reboot{why: String}
  Live{changes: +List<SockChange>, setup: Bool}

# The Kubernetes version every VM of this vk8s runs (cluster.env
# KUBERNETES).
def Upgrade.kubernetes() -> String:
  "v1.36.6"

# What identifies the guest assets in cluster.env ASSETS: the release's
# directory, which names its version; "" for a local build (VK8S_ASSETS),
# whose content a path does not identify.
def Upgrade.assets_id(+local: String, +dir: String) -> String:
  Bool.pick(String, String.is_empty(local), dir, "")

def Upgrade.other_lines(ls: +List<String>, +key: String) -> String:
  match ls:
    case Nil{}:
      ""
    case Con{+l, t}:
      Bool.pick(String, String.is_empty(l) || String.starts_with(l, key ++ "="), "", l ++ "\n") ++ Upgrade.other_lines(t, key)

# A cluster.env with ASSETS=v last (an old ASSETS line, and empty lines,
# gone).
def Upgrade.with_assets(+env: String, +v: String) -> String:
  Upgrade.other_lines(String.split(env, '\n'), "ASSETS") ++ "ASSETS=" ++ v ++ "\n"

# --- The decision

def Upgrade.or(bad: Bool, +why: String, more: String) -> String:
  match bad:
    case True{}:
      why
    case False{}:
      more

def Upgrade.was(+v: String) -> String:
  Bool.pick(String, String.is_empty(v), "(none recorded)", v)

def Upgrade.ws_show(+v: String) -> String:
  Bool.pick(String, String.is_empty(v), "none", v)

# The cluster's workers as cluster.env records them (WORKERS; NODES for
# a cluster made before WORKERS existed).
def Upgrade.rec_workers(+env: String) -> String:
  +w = R.Ctr.setting(env, "WORKERS")
  Bool.pick(String, String.is_empty(w), C.Cli.workers_show(C.Cli.workers_upto(C.Cli.num(U32.read(R.Ctr.setting(env, "NODES")), 0))), w)

def Upgrade.idle_text(m: Maybe<&2, U32>) -> String:
  match m:
    case Some{v}:
      U32.show(v) ++ "s"
    case None{}:
      "?"

def Upgrade.on_off(b: Bool) -> String:
  match b:
    case True{}:
      "on"
    case False{}:
      "off"

def Upgrade.mounts_text(h: X.Host) -> String:
  X.Extras.share_mounts(X.Extras.sorted(X.Extras.mounts(h)), 0)

def Upgrade.sock_in(ss: +List<X.HSock>, +g: String, +h: String) -> Bool:
  match ss:
    case Nil{}:
      False{}
    case Con{X.HSock{+g2, +h2}, t}:
      (String.eq(g2, g) && String.eq(h2, h)) || Upgrade.sock_in(t, g, h)

def Upgrade.keep_del(gone: Bool, +g: String, +h: String, rest: +List<SockChange>) -> +List<SockChange>:
  match gone:
    case True{}:
      Con{SockDel{g, h}, rest}
    case False{}:
      rest

def Upgrade.keep_add(added: Bool, +g: String, +h: String, rest: +List<SockChange>) -> +List<SockChange>:
  match added:
    case True{}:
      Con{SockAdd{g, h}, rest}
    case False{}:
      rest

# The sockets of old that new lacks, as removals.
def Upgrade.dels(old: +List<X.HSock>, +new: +List<X.HSock>) -> +List<SockChange>:
  match old:
    case Nil{}:
      Nil{}
    case Con{X.HSock{+g, +h}, t}:
      Upgrade.keep_del(Bool.not(Upgrade.sock_in(new, g, h)), g, h, Upgrade.dels(t, new))

# The sockets of new that old lacks, as additions.
def Upgrade.adds(new: +List<X.HSock>, +old: +List<X.HSock>) -> +List<SockChange>:
  match new:
    case Nil{}:
      Nil{}
    case Con{X.HSock{+g, +h}, t}:
      Upgrade.keep_add(Bool.not(Upgrade.sock_in(old, g, h)), g, h, Upgrade.adds(t, old))

# The host socket changes from the record to the setting: removals in
# the record's order, then additions in the setting's.
def Upgrade.changes(+env: String, +setting: String) -> +List<SockChange>:
  +old = X.Extras.socks(X.Extras.of_env(env))
  +new = X.Extras.socks(X.Extras.merge(setting, env))
  List.append(&2, SockChange, Upgrade.dels(old, new), Upgrade.adds(new, old))

# The first reason the VMs must start again ("" when none): what a VM
# was started with (its assets, Kubernetes, LAN wire, port, CPUs, memory,
# store, workers, gVisor, idle limit, mounts) changed, or the change
# needs a device or a containerd config the VMs did not boot with.
def Upgrade.why(+env: String, +port: U32, +cpus: U32, +mem: U32, +etcd: Bool, +nodes: U32, +gv: String, +idle: String, +ex: String,
  +assets: String) -> String:
  +rec_assets = R.Ctr.setting(env, "ASSETS")
  +k8s = R.Ctr.setting(env, "KUBERNETES")
  +lan = LW.LanWire.recorded(env)
  +rport = R.Ctr.setting(env, "PORT")
  +rcpus = R.Ctr.setting(env, "CPUS")
  +rmem = R.Ctr.setting(env, "MEMORY")
  +rstore = R.Ctr.setting(env, "STORE")
  +rws = Upgrade.rec_workers(env)
  +wws = C.Cli.workers_show(C.Cli.workers_upto(nodes))
  +rgv = R.Ctr.setting(env, "GVISOR")
  +gv0 = C.Cli.gvisor.on("", rgv)
  +gv1 = C.Cli.gvisor.on(gv, rgv)
  +idle0 = Upgrade.idle_text(ID.Idle.setting(R.Ctr.setting(env, "IDLE_SLEEP"), ""))
  +idle1 = Upgrade.idle_text(ID.Idle.setting("", idle))
  +rec = X.Extras.of_env(env)
  +set = X.Extras.merge(ex, env)
  +socks0 = List.is_empty(&2, X.HSock, X.Extras.socks(rec))
  +socks1 = List.is_empty(&2, X.HSock, X.Extras.socks(set))
  Upgrade.or(Bool.not(String.is_empty(R.Ctr.setting(env, "BACKEND"))), "not a VM cluster",
  Upgrade.or(String.is_empty(assets), "the guest assets are a local build (VK8S_ASSETS)",
  Upgrade.or(Bool.not(String.eq(rec_assets, assets)), "guest assets " ++ Upgrade.was(rec_assets) ++ " -> " ++ assets,
  Upgrade.or(Bool.not(String.eq(k8s, Upgrade.kubernetes())), "Kubernetes " ++ Upgrade.was(k8s) ++ " -> " ++ Upgrade.kubernetes(),
  Upgrade.or(Bool.not(U32.is_eq(lan, LW.LanWire.current())), "LAN wire version " ++ U32.show(lan) ++ " -> " ++ U32.show(LW.LanWire.current()),
  Upgrade.or(Bool.not(U32.is_zero(port)) && Bool.not(String.eq(rport, U32.show(port))), "port " ++ Upgrade.was(rport) ++ " -> " ++ U32.show(port),
  Upgrade.or(Bool.not(String.eq(rcpus, U32.show(cpus))), "CPUs " ++ Upgrade.was(rcpus) ++ " -> " ++ U32.show(cpus),
  Upgrade.or(Bool.not(String.eq(rmem, U32.show(mem))), "memory " ++ Upgrade.was(rmem) ++ " -> " ++ U32.show(mem) ++ " MiB",
  Upgrade.or(Bool.not(String.eq(rstore, C.Cli.store_name(etcd))), "store " ++ Upgrade.was(rstore) ++ " -> " ++ C.Cli.store_name(etcd),
  Upgrade.or(Bool.not(U32.is_zero(nodes)) && Bool.not(String.eq(rws, wws)), "workers " ++ Upgrade.ws_show(rws) ++ " -> " ++ Upgrade.ws_show(wws),
  Upgrade.or(Bool.xor(gv0, gv1), "gVisor " ++ Upgrade.on_off(gv0) ++ " -> " ++ Upgrade.on_off(gv1),
  Upgrade.or(Bool.not(String.eq(idle0, idle1)) || String.eq(idle0, "?") || String.eq(idle1, "?"), "idle sleep " ++ idle0 ++ " -> " ++ idle1,
  Upgrade.or(Bool.not(String.eq(Upgrade.mounts_text(rec), Upgrade.mounts_text(set))), "the mounts changed",
  Upgrade.or(socks0 && Bool.not(socks1), "the VMs have no host sockets yet",
  Upgrade.or(Bool.xor(String.is_empty(X.Extras.setup(rec)), String.is_empty(X.Extras.setup(set))), "the node setup is new or gone",
  "")))))))))))))))

def Upgrade.live.go(none: Bool, cs: +List<SockChange>, setup: Bool) -> Plan:
  match none:
    case True{}:
      Reboot{"nothing to apply without a restart"}
    case False{}:
      Live{cs, setup}

# The live plan: the socket changes, and the setup again when the
# setting names one (the flag was given) and the cluster has one.
def Upgrade.live(+env: String, +ex: String) -> Plan:
  +cs = Upgrade.changes(env, ex)
  +setup = X.Extras.sets(ex, "NODE_SETUP=") && Bool.not(String.is_empty(X.Extras.setup(X.Extras.merge(ex, env))))
  Upgrade.live.go(List.is_empty(&2, SockChange, cs) && Bool.not(setup), cs, setup)

def Upgrade.decide.go(ok: Bool, +why: String, +env: String, +ex: String) -> Plan:
  match ok:
    case True{}:
      Upgrade.live(env, ex)
    case False{}:
      Reboot{why}

def Upgrade.decide.run(running: Bool, +env: String, +port: U32, +cpus: U32, +mem: U32, +etcd: Bool, +nodes: U32, +gv: String,
  +idle: String, +ex: String, +assets: String) -> Plan:
  match running:
    case False{}:
      Reboot{"the cluster is not running"}
    case True{}:
      +why = Upgrade.why(env, port, cpus, mem, etcd, nodes, gv, idle, ex, assets)
      Upgrade.decide.go(String.is_empty(why), why, env, ex)

# Live when every VM runs, nothing but the host sockets and the setup
# changed, and something is to be applied; else Reboot with why.
def Upgrade.decide(+env: String, w: Want) -> Plan:
  match w:
    case Want{port, cpus, mem, etcd, nodes, gv, idle, ex, assets, running}:
      Upgrade.decide.run(running, env, port, cpus, mem, etcd, nodes, gv, idle, ex, assets)

# --- The new record

def Upgrade.host.go(same: Bool, h: X.Host, +old: +List<X.HSock>) -> X.Host:
  match same:
    case True{}:
      match h:
        case X.Host{m, s, u}:
          X.Host{m, old, u}
    case False{}:
      h

# The extras cluster.env records after the change (X.Extras.merge), with
# the record's socket order when the set of sockets is the same: each
# socket keeps its vsock port, so the VMs need no new link.
def Upgrade.host(+env: String, +setting: String) -> X.Host:
  Upgrade.host.go(List.is_empty(&2, SockChange, Upgrade.changes(env, setting)), X.Extras.merge(setting, env), X.Extras.socks(X.Extras.of_env(env)))

# --- The request and the messages

# PID 1's request (src/guest/extras.bend Extras.live_action): "sockets"
# when the host sockets changed, "setup" when the script runs again; ""
# for a reboot.
def Upgrade.action(p: Plan) -> String:
  match p:
    case Reboot{why}:
      ""
    case Live{cs, s}:
      G.Extras.live_action() ++ Bool.pick(String, List.is_empty(&2, SockChange, cs), "", " sockets") ++ Bool.pick(String, s, " setup", "")

# Whether the host sockets change (the VMs' links are made again).
def Upgrade.socks_change(p: Plan) -> Bool:
  match p:
    case Reboot{why}:
      False{}
    case Live{cs, s}:
      Bool.not(List.is_empty(&2, SockChange, cs))

def Upgrade.change_line(c: SockChange) -> String:
  match c:
    case SockAdd{+g, +h}:
      "\n  + host socket " ++ g ++ " -> " ++ h
    case SockDel{+g, +h}:
      "\n  - host socket " ++ g ++ " -> " ++ h

def Upgrade.change_lines(cs: +List<SockChange>) -> String:
  match cs:
    case Nil{}:
      ""
    case Con{c, t}:
      Upgrade.change_line(c) ++ Upgrade.change_lines(t)

# What a live upgrade says it did ("" for a reboot).
def Upgrade.applied(+name: String, p: Plan) -> String:
  match p:
    case Reboot{why}:
      ""
    case Live{cs, s}:
      "Applied the change to virtual cluster " ++ name ++ " without a restart:" ++ Upgrade.change_lines(cs)
        ++ Bool.pick(String, s, "\n  ran the node setup script again", "")

# Why the VMs restart, when the flags asked for a host socket or the
# setup ("" otherwise, and for a live plan).
def Upgrade.note(p: Plan, +setting: String) -> String:
  match p:
    case Reboot{+why}:
      Bool.pick(String, X.Extras.sets(setting, "HOST_SOCKET_") || X.Extras.sets(setting, "NODE_SETUP="), "Restarting the VMs: " ++ why, "")
    case Live{cs, s}:
      ""

# A live change a VM refused or did not answer: the upgrade restarts the
# VMs as before.
def Upgrade.fallback(+name: String) -> String:
  "Could not apply the change to virtual cluster " ++ name ++ " without a restart; restarting the VMs instead"
