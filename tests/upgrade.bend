import Base
import ../src/cli/upgrade.bend as U
import ../src/cli/extras.bend as X
import ../src/guest/extras.bend as G
import ../src/guest/plan.bend as P
import ../src/guest/supervise.bend as S

# vk8s create NAME --upgrade without a reboot (src/cli/upgrade.bend): the
# decision between a live change of the host sockets or a new run of the
# node setup and a restart of the VMs, the host's messages, and the
# guest's side of the request (src/guest/extras.bend,
# src/guest/supervise.bend).

def T.check(+name: String, ok: Bool) -> IO(Unit):
  match ok:
    case True{}:
      IO.print("PASS " ++ name)
    case False{}:
      IO.print("FAIL " ++ name)

def T.change(c: U.SockChange) -> String:
  match c:
    case U.SockAdd{+g, +h}:
      "+" ++ g ++ "=" ++ h
    case U.SockDel{+g, +h}:
      "-" ++ g ++ "=" ++ h

def T.changes(cs: +List<U.SockChange>) -> String:
  match cs:
    case Nil{}:
      ""
    case Con{c, t}:
      T.change(c) ++ " " ++ T.changes(t)

def T.setup(s: Bool) -> String:
  match s:
    case True{}:
      "setup"
    case False{}:
      "no-setup"

# The plan as text: "reboot: WHY" or "live: CHANGES SETUP".
def T.plan(p: U.Plan) -> String:
  match p:
    case U.Reboot{+why}:
      "reboot: " ++ why
    case U.Live{cs, s}:
      "live: " ++ T.changes(cs) ++ T.setup(s)

def T.env_of(+lan: String, +socks: String, +setup: String) -> String:
  "NAME=a\nGUEST=a\nPORT=10001\nCPUS=4\nMEMORY=8192\nSTORE=sqlite\nNODES=1\nWORKERS=1\nKUBERNETES=v1.36.6\n" ++ lan ++ "CREATED=1\n"
    ++ "GVISOR=0\nIDLE_SLEEP=0s\nASSETS=/h/.vk8s/assets/v1\nMOUNT_0=ro:/src\n" ++ socks ++ setup

def T.env() -> String:
  T.env_of("LAN_WIRE=2\n", "HOST_SOCKET_0=/run/a.sock=/tmp/a.sock\n", "NODE_SETUP=/src/setup.sh\n")

def T.flags() -> String:
  "MOUNT_0=ro:/src\nHOST_SOCKET_0=/run/a.sock=/tmp/a.sock\nNODE_SETUP=/src/setup.sh\n"

def T.two() -> String:
  "MOUNT_0=ro:/src\nHOST_SOCKET_0=/run/a.sock=/tmp/a.sock\nHOST_SOCKET_1=/run/b.sock=/tmp/b.sock\nNODE_SETUP=/src/setup.sh\n"

# The owner's command again: same CPUs, memory, idle limit, mounts.
def T.want(+extras: String) -> U.Want:
  U.Want{0, 4, 8192, False{}, 0, "", "0", extras, "/h/.vk8s/assets/v1", True{}}

def T.with_cpus(+c: U32, +extras: String) -> U.Want:
  U.Want{0, c, 8192, False{}, 0, "", "0", extras, "/h/.vk8s/assets/v1", True{}}

def T.decide(+env: String, w: U.Want) -> String:
  T.plan(U.Upgrade.decide(env, w))

def T.hsocks(ss: +List<X.HSock>) -> String:
  match ss:
    case Nil{}:
      ""
    case Con{X.HSock{+g, +h}, t}:
      g ++ "=" ++ h ++ " " ++ T.hsocks(t)

def T.svc(+n: String, +args: +List<String>, +p: U32) -> S.Svc:
  S.Svc{n, "/p", args, "/l", p, 0, 0n}

def T.names(ss: +List<S.Svc>) -> String:
  match ss:
    case Nil{}:
      ""
    case Con{s, t}:
      S.Sup.name(s) ++ " " ++ T.names(t)

def T.step(s: P.Step) -> String:
  match s:
    case P.Run{+prog, +args}:
      "run " ++ String.join(args, " ")
    case P.Daemon{+name, +prog, +args}:
      "daemon " ++ name ++ " " ++ String.join(args, " ")
    case _:
      "other"

def T.steps(ss: +List<P.Step>) -> String:
  match ss:
    case Nil{}:
      ""
    case Con{s, t}:
      T.step(s) ++ "\n" ++ T.steps(t)

def T.extras() -> G.Extras:
  G.Extras.parse("mount m0 ro /src\nsocket 100 /run/a.sock\nsocket 101 /run/b.sock\nsetup /src/setup.sh\n")

def main() -> IO(Unit):
  do IO<Unit>:
    # The decision
    T.check("a host socket added is applied live",
      String.eq(T.decide(T.env(), T.want(T.two())), "live: +/run/b.sock=/tmp/b.sock setup"))
    T.check("a host socket removed is applied live",
      String.eq(T.decide(T.env() ++ "HOST_SOCKET_1=/run/b.sock=/tmp/b.sock\n", T.want(T.flags())), "live: -/run/b.sock=/tmp/b.sock setup"))
    T.check("a host socket moved on the host is a removal and an addition",
      String.eq(T.decide(T.env(), T.want("HOST_SOCKET_0=/run/a.sock=/tmp/new.sock\n")), "live: -/run/a.sock=/tmp/a.sock +/run/a.sock=/tmp/new.sock no-setup"))
    T.check("--node-setup again runs the setup live",
      String.eq(T.decide(T.env(), T.want(T.flags())), "live: setup"))
    T.check("--node-setup naming another script runs it live",
      String.eq(T.decide(T.env(), T.want("NODE_SETUP=/src/other.sh\n")), "live: setup"))
    T.check("the sockets in another order change nothing",
      String.eq(T.decide(T.env() ++ "HOST_SOCKET_1=/run/b.sock=/tmp/b.sock\n",
        T.want("HOST_SOCKET_0=/run/b.sock=/tmp/b.sock\nHOST_SOCKET_1=/run/a.sock=/tmp/a.sock\n")), "reboot: nothing to apply without a restart"))
    T.check("a plain --upgrade reboots",
      String.eq(T.decide(T.env(), T.want("")), "reboot: nothing to apply without a restart"))
    T.check("a stopped cluster reboots",
      String.eq(T.decide(T.env(), U.Want{0, 4, 8192, False{}, 0, "", "0", T.two(), "/h/.vk8s/assets/v1", False{}}), "reboot: the cluster is not running"))
    T.check("new CPUs reboot",
      String.eq(T.decide(T.env(), T.with_cpus(2, T.two())), "reboot: CPUs 4 -> 2"))
    T.check("new memory reboots",
      String.eq(T.decide(T.env(), U.Want{0, 4, 4096, False{}, 0, "", "0", T.two(), "/h/.vk8s/assets/v1", True{}}), "reboot: memory 8192 -> 4096 MiB"))
    T.check("a new port reboots",
      String.eq(T.decide(T.env(), U.Want{10002, 4, 8192, False{}, 0, "", "0", T.two(), "/h/.vk8s/assets/v1", True{}}), "reboot: port 10001 -> 10002"))
    T.check("the same port given again does not reboot",
      String.eq(T.decide(T.env(), U.Want{10001, 4, 8192, False{}, 0, "", "0", T.flags(), "/h/.vk8s/assets/v1", True{}}), "live: setup"))
    T.check("another store reboots",
      String.eq(T.decide(T.env(), U.Want{0, 4, 8192, True{}, 0, "", "0", T.two(), "/h/.vk8s/assets/v1", True{}}), "reboot: store sqlite -> etcd"))
    T.check("new workers reboot",
      String.eq(T.decide(T.env(), U.Want{0, 4, 8192, False{}, 2, "", "0", T.two(), "/h/.vk8s/assets/v1", True{}}), "reboot: workers 1 -> 1 2"))
    T.check("the same workers do not reboot",
      String.eq(T.decide(T.env(), U.Want{0, 4, 8192, False{}, 1, "", "0", T.flags(), "/h/.vk8s/assets/v1", True{}}), "live: setup"))
    T.check("gVisor on reboots",
      String.eq(T.decide(T.env(), U.Want{0, 4, 8192, False{}, 0, "1", "0", T.two(), "/h/.vk8s/assets/v1", True{}}), "reboot: gVisor off -> on"))
    T.check("another idle limit reboots",
      String.eq(T.decide(T.env(), U.Want{0, 4, 8192, False{}, 0, "", "", T.two(), "/h/.vk8s/assets/v1", True{}}), "reboot: idle sleep 0s -> 900s"))
    T.check("other assets reboot",
      String.eq(T.decide(T.env(), U.Want{0, 4, 8192, False{}, 0, "", "0", T.two(), "/h/.vk8s/assets/v2", True{}}), "reboot: guest assets /h/.vk8s/assets/v1 -> /h/.vk8s/assets/v2"))
    T.check("local assets (VK8S_ASSETS) reboot",
      String.eq(T.decide(T.env(), U.Want{0, 4, 8192, False{}, 0, "", "0", T.two(), "", True{}}), "reboot: the guest assets are a local build (VK8S_ASSETS)"))
    T.check("a cluster with no recorded assets reboots",
      String.eq(T.decide(U.Upgrade.with_assets(T.env(), ""), T.want(T.two())), "reboot: guest assets (none recorded) -> /h/.vk8s/assets/v1"))
    T.check("another Kubernetes reboots",
      String.eq(T.decide("KUBERNETES=v1.35.0\n" ++ T.env(), T.want(T.two())), "reboot: Kubernetes v1.35.0 -> v1.36.6"))
    T.check("an old LAN wire reboots",
      String.eq(T.decide(T.env_of("", "HOST_SOCKET_0=/run/a.sock=/tmp/a.sock\n", "NODE_SETUP=/src/setup.sh\n"), T.want(T.two())), "reboot: LAN wire version 1 -> 2"))
    T.check("a new mount reboots",
      String.eq(T.decide(T.env(), T.want("MOUNT_0=ro:/src\nMOUNT_1=rw:/out\n")), "reboot: the mounts changed"))
    T.check("a mount made writable reboots",
      String.eq(T.decide(T.env(), T.want("MOUNT_0=rw:/src\n")), "reboot: the mounts changed"))
    T.check("the first host socket reboots (the VM has no vsock device)",
      String.eq(T.decide(T.env_of("LAN_WIRE=2\n", "", "NODE_SETUP=/src/setup.sh\n"), T.want(T.two())), "reboot: the VMs have no host sockets yet"))
    T.check("removing every host socket is applied live",
      String.eq(T.decide(T.env(), T.want("HOST_SOCKET_NONE=\n")), "live: -/run/a.sock=/tmp/a.sock no-setup"))
    T.check("a first setup script reboots",
      String.eq(T.decide(T.env_of("LAN_WIRE=2\n", "HOST_SOCKET_0=/run/a.sock=/tmp/a.sock\n", ""), T.want(T.flags())), "reboot: the node setup is new or gone"))
    T.check("removing the setup script reboots",
      String.eq(T.decide(T.env(), T.want("NODE_SETUP=\n")), "reboot: the node setup is new or gone"))
    T.check("another backend reboots",
      String.eq(T.decide("BACKEND=container\n" ++ T.env(), T.want(T.two())), "reboot: not a VM cluster"))
    # The new record
    T.check("the record keeps the old socket order when the set is the same",
      String.eq(T.hsocks(X.Extras.socks(U.Upgrade.host(T.env() ++ "HOST_SOCKET_1=/run/b.sock=/tmp/b.sock\n",
        "HOST_SOCKET_0=/run/b.sock=/tmp/b.sock\nHOST_SOCKET_1=/run/a.sock=/tmp/a.sock\n"))), "/run/a.sock=/tmp/a.sock /run/b.sock=/tmp/b.sock "))
    T.check("the record takes the new sockets",
      String.eq(T.hsocks(X.Extras.socks(U.Upgrade.host(T.env(), T.two()))), "/run/a.sock=/tmp/a.sock /run/b.sock=/tmp/b.sock "))
    T.check("the record keeps the setup",
      String.eq(X.Extras.setup(U.Upgrade.host(T.env(), T.two())), "/src/setup.sh"))
    T.check("ASSETS replaced, not added",
      String.eq(U.Upgrade.with_assets("NAME=a\nASSETS=/x\nPORT=1\n", "/y"), "NAME=a\nPORT=1\nASSETS=/y\n"))
    T.check("assets id of a release", String.eq(U.Upgrade.assets_id("", "/h/.vk8s/assets/v1"), "/h/.vk8s/assets/v1"))
    T.check("assets id of a local build is unknown", String.eq(U.Upgrade.assets_id("/build/out", "/build/out"), ""))
    # The request and the messages
    T.check("the request for sockets and setup", String.eq(U.Upgrade.action(U.Upgrade.decide(T.env(), T.want(T.two()))), "node-extras sockets setup"))
    T.check("the request for setup only", String.eq(U.Upgrade.action(U.Upgrade.decide(T.env(), T.want(T.flags()))), "node-extras setup"))
    T.check("the request for sockets only", String.eq(U.Upgrade.action(U.Upgrade.decide(T.env(), T.want("HOST_SOCKET_NONE=\n"))), "node-extras sockets"))
    T.check("the live message",
      String.eq(U.Upgrade.applied("a", U.Upgrade.decide(T.env(), T.want(T.two()))),
        "Applied the change to virtual cluster a without a restart:\n  + host socket /run/b.sock -> /tmp/b.sock\n  ran the node setup script again"))
    T.check("the live message for a removal",
      String.eq(U.Upgrade.applied("a", U.Upgrade.decide(T.env(), T.want("HOST_SOCKET_NONE=\n"))),
        "Applied the change to virtual cluster a without a restart:\n  - host socket /run/a.sock -> /tmp/a.sock"))
    T.check("a reboot says why when the flags asked for a socket or setup",
      String.eq(U.Upgrade.note(U.Upgrade.decide(T.env(), T.with_cpus(2, T.two())), T.two()), "Restarting the VMs: CPUs 4 -> 2"))
    T.check("a plain --upgrade says nothing more",
      String.is_empty(U.Upgrade.note(U.Upgrade.decide(T.env(), T.want("")), "")))
    T.check("a failed live change says it falls back",
      String.eq(U.Upgrade.fallback("a"), "Could not apply the change to virtual cluster a without a restart; restarting the VMs instead"))
    # The guest's side
    T.check("the guest reads the sockets word", G.Extras.live_socks(["sockets", "setup"]) && Bool.not(G.Extras.live_socks(["setup"])))
    T.check("the guest reads the setup word", G.Extras.live_setup(["sockets", "setup"]) && Bool.not(G.Extras.live_setup(["sockets"])))
    T.check("the guest knows the action", String.eq(G.Extras.live_action(), "node-extras"))
    T.check("the old daemon's socket paths", String.eq(String.join(G.Extras.arg_paths(["host-sockets", "/run/a.sock", "100", "/run/b c.sock", "101"]), ","), "/run/a.sock,/run/b c.sock"))
    T.check("live steps: old sockets gone, the daemon again, the setup",
      String.eq(T.steps(G.Extras.live_steps(T.extras(), True{}, True{}, ["/run/old.sock"])),
        "run rm -f /run/old.sock\n" ++ T.steps(G.Extras.sock_steps([G.Sock{100, "/run/a.sock"}, G.Sock{101, "/run/b.sock"}])) ++ T.steps(G.Extras.setup_steps("/src/setup.sh"))))
    T.check("live steps: setup only",
      String.eq(T.steps(G.Extras.live_steps(T.extras(), False{}, True{}, ["/run/old.sock"])), T.steps(G.Extras.setup_steps("/src/setup.sh"))))
    T.check("live steps: no sockets left",
      String.eq(T.steps(G.Extras.live_steps(G.Extras.none(), True{}, False{}, ["/run/a.sock"])), "run rm -f /run/a.sock\n"))
    T.check("the supervisor forgets a stopped daemon",
      String.eq(T.names(S.Sup.without([T.svc("containerd", [], 3), T.svc("host-sockets", [], 0), T.svc("kubelet", [], 5)], "host-sockets")), "containerd kubelet "))
    T.check("the supervisor's args of a daemon",
      String.eq(String.join(S.Sup.args_of([T.svc("containerd", ["x"], 3), T.svc("host-sockets", ["host-sockets", "/run/a.sock", "100"], 4)], "host-sockets"), " "), "host-sockets /run/a.sock 100"))
    T.check("no such daemon has no args", List.is_empty(&2, String, S.Sup.args_of([T.svc("containerd", ["x"], 3)], "host-sockets")))
