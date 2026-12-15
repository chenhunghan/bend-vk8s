import Base
import ../lib/args.bend as A
import bend-kube-runtime@0.12.0.0/src/json.bend as J
import ../translate/endpoint.bend as E
import ./coredns.bend as CD

# The control-plane VM's boot plan: everything vk8s does as PID 1, as data.
# host/init.bend runs it. The process flags follow vcluster pkg/k8s/k8s.go
# (standalone, private nodes, kine on SQLite); paths follow vcluster's
# standalone data dir (/var/lib/vcluster).

type Cfg is Data:
  Cfg{name: String, node_ip: String, service_cidr: String, pod_cidr: String, domain: String, port: U32, etcd: Bool}

type Step is Data:
  # mount -t fstype -o opts src dst (mkdir -p dst first)
  Mount{fstype: String, src: String, dst: String, opts: String}
  # write a file (parents created)
  Write{path: String, text: String}
  # run to completion; a non-zero exit stops the boot
  Run{prog: String, args: +List<String>}
  # start in the background, output appended to /var/log/<name>.log
  Daemon{name: String, prog: String, args: +List<String>}
  # start in the background once, not supervised (output to the log)
  Spawn{name: String, prog: String, args: +List<String>}
  # wait until a TCP port accepts connections, up to ms
  WaitTcp{host: String, port: U32, ms: U32}
  # stop these supervised daemons (SIGTERM); the supervisor restarts them
  Stop{names: +List<String>}
  # wait until a file exists, up to ms
  WaitFile{path: String, ms: U32}
  # insmod every module listed (one path per line) in this file
  Modules{path: String}
  Log{text: String}

def Plan.data() -> String:
  "/var/lib/vcluster"

def Plan.pki() -> String:
  "/var/lib/vcluster/pki"

def Plan.bin() -> String:
  "/var/lib/vcluster/bin"

def Plan.busybox() -> String:
  "/bin/busybox"

def Plan.bb(args: +List<String>) -> Step:
  Run{Plan.busybox(), args}

def Plan.p(+name: String) -> String:
  Plan.pki() ++ "/" ++ name

def Plan.flag(+k: String, +v: String) -> String:
  "--" ++ k ++ "=" ++ v

# kubelet's image garbage collection (KubeletConfiguration, every node):
# an image no container used for 1 h goes, whatever the disk use. kubelet's
# defaults remove images only above 85 % use of the image file system, and
# the 16 GiB sparse data disk seldom gets there, so pulled images kept host
# disk for ever. kubelet checks every 5 min; containerd's garbage collector
# then frees the content and snapshots, and Plan.fstrim gives the blocks
# back. The pause image is pinned and add-ons stay in use. A pod that
# needs a removed image pulls it again, from the image cache VM when it
# runs. (vk8s design: vcluster keeps kubelet's defaults.)
def Plan.image_gc() -> String:
  "imageMaximumGCAge: 1h\n"

# The base system: virtual filesystems, cgroup v2, sysctls for pod networking.
def Plan.system() -> +List<Step>:
  [ Plan.bb(["mkdir", "-p", "/sbin", "/usr/bin", "/usr/sbin"]),
    Plan.bb(["--install", "-s"]),
    Mount{"proc", "proc", "/proc", "nosuid,noexec,nodev"},
    Mount{"sysfs", "sys", "/sys", "nosuid,noexec,nodev"},
    Mount{"devtmpfs", "dev", "/dev", "mode=0755"},
    Mount{"devpts", "devpts", "/dev/pts", "mode=0620,ptmxmode=0666"},
    Mount{"tmpfs", "shm", "/dev/shm", "mode=1777,nosuid,nodev"},
    Mount{"mqueue", "mqueue", "/dev/mqueue", "nosuid,nodev,noexec"},
    Mount{"tmpfs", "tmpfs", "/run", "mode=0755"},
    Mount{"tmpfs", "tmpfs", "/tmp", "mode=1777"},
    Mount{"cgroup2", "cgroup2", "/sys/fs/cgroup", "nsdelegate"} ]

# Free page reporting at order 2 (16 KiB: the Mac's page size and, since
# bend-vmm 3aa445a, its release unit) instead of the default 9 (2 MiB):
# after a pod burst a worker's free memory held about 270 MB in blocks
# under 2 MiB that were never reported. Measured on the Mac
# (docs/ref/footprint-decisions.md M3): phys_footprint 1.1 GB at order 9,
# 778 MB at order 4 (64 KiB, bend-vmm's earlier release unit).
def Plan.page_reporting_order() -> String:
  "2"

def Plan.sysctls() -> +List<Step>:
  [ Write{"/proc/sys/net/ipv4/ip_forward", "1"},
    Write{"/proc/sys/net/bridge/bridge-nf-call-iptables", "1"},
    Write{"/proc/sys/net/bridge/bridge-nf-call-ip6tables", "1"},
    Write{"/proc/sys/fs/inotify/max_user_watches", "524288"},
    Write{"/sys/module/page_reporting/parameters/page_reporting_order", Plan.page_reporting_order()} ]

# bend-vmm's NICs: eth0 behind its user-mode NAT (10.0.2.15/24, the host
# 10.0.2.2, its resolver 10.0.2.3), the default route; eth1 on the
# cluster's LAN (bend-vmm --lan), the node's address.
def Plan.net(+name: String, +ip: String) -> +List<Step>:
  [ Plan.bb(["hostname", name]),
    Plan.bb(["ip", "link", "set", "lo", "up"]),
    Plan.bb(["ip", "link", "set", "eth0", "up"]),
    Plan.bb(["ip", "addr", "add", "10.0.2.15/24", "dev", "eth0"]),
    Plan.bb(["ip", "route", "add", "default", "via", "10.0.2.2"]),
    Plan.bb(["ip", "link", "set", "eth1", "up"]),
    Plan.bb(["ip", "addr", "add", ip ++ "/24", "dev", "eth1"]),
    Write{"/etc/resolv.conf", "nameserver 10.0.2.3\n"},
    Write{"/etc/hosts", "127.0.0.1 localhost\n" ++ ip ++ " " ++ name ++ "\n"} ]

# bend-vmm's user-mode NAT: the guest is 10.0.2.15/24, the host 10.0.2.2,
# its resolver 10.0.2.3.
def Plan.network(+c: Cfg) -> +List<Step>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      Plan.net(name, ip)

# /dev/vdb: this cluster's data disk (ext4, made by the host), at the data dir;
# /dev/vda: the read-only assets disk (Kubernetes binaries), at its bin/.
def Plan.disks() -> +List<Step>:
  [ Mount{"ext4", "/dev/vdb", Plan.data(), "rw"},
    Mount{"ext4", "/dev/vda", Plan.bin(), "ro"} ]

# The disks every boot plan mounts. The assets disk became squashfs (zstd)
# for docs/GOAL.md section 9 (docs/ref/footprint-decisions.md A1); stage 0
# mounts it at /assets first, and both read-only mounts share one
# superblock. Plan.disks above stays as its laws pin it (ext4).
def Plan.disks.v2() -> +List<Step>:
  [ Mount{"ext4", "/dev/vdb", Plan.data(), "rw"},
    Mount{"squashfs", "/dev/vda", Plan.bin(), "ro"} ]

# --- Per-role asset sets (docs/ref/footprint-decisions.md D1). /dev/vda
# is the base disk (stage 0's /assets), /dev/vdb the data disk, and
# /dev/vdc onward the role's sets in the order of VK8S_SETS, each mounted
# read-only at /sets/<set> (in stage 0's tmpfs root: /assets is read-only)
# and joined at bin/ by a read-only overlay of lower directories only.
def Plan.set_letters() -> +List<String>:
  ["c", "d", "e", "f", "g", "h", "i", "j"]

def Plan.set_dir(+s: String) -> String:
  "/sets/" ++ s

def Plan.set_mounts.go(sets: +List<String>, ls: +List<String>) -> +List<Step>:
  match sets:
    case Nil{}:
      Nil{}
    case Con{s, t}:
      match ls:
        case Nil{}:
          Nil{}
        case Con{l, lt}:
          Con{Mount{"squashfs", "/dev/vd" ++ l, Plan.set_dir(s), "ro"}, Plan.set_mounts.go(t, lt)}

def Plan.lowerdir.rest(sets: +List<String>) -> String:
  match sets:
    case Nil{}:
      ""
    case Con{s, t}:
      ":" ++ Plan.set_dir(s) ++ Plan.lowerdir.rest(t)

# bin/: one set's disk mounted again (no overlay needs a single lower
# directory), or an overlay of every set's directory.
def Plan.bin_mount(sets: +List<String>) -> +List<Step>:
  match sets:
    case Nil{}:
      Nil{}
    case Con{s, t}:
      match t:
        case Nil{}:
          [Mount{"squashfs", "/dev/vdc", Plan.bin(), "ro"}]
        case Con{s2, t2}:
          [Mount{"overlay", "overlay", Plan.bin(), "ro,lowerdir=" ++ Plan.set_dir(s) ++ ":" ++ Plan.set_dir(s2) ++ Plan.lowerdir.rest(t2)}]

def Plan.set_mounts(+sets: +List<String>) -> +List<Step>:
  List.append(&2, Step, Plan.set_mounts.go(sets, Plan.set_letters()), Plan.bin_mount(sets))

def Plan.disks.v3(+sets: +List<String>) -> +List<Step>:
  Con{Mount{"ext4", "/dev/vdb", Plan.data(), "rw"}, Plan.set_mounts(sets)}

# The assets disk's mount at bin/ (Plan.disks.v2).
def Plan.is_assets_mount(st: Step) -> Bool:
  match st:
    case Mount{fs, src, dst, opts}:
      String.eq(src, "/dev/vda") && String.eq(dst, Plan.bin())
    case _:
      False{}

def Plan.with_sets.swap(hit: Bool, +st: Step, +sets: +List<String>, +rest: +List<Step>) -> +List<Step>:
  match hit:
    case True{}:
      List.append(&2, Step, Plan.set_mounts(sets), rest)
    case False{}:
      Con{st, rest}

def Plan.with_sets.go(+sets: +List<String>, steps: +List<Step>) -> +List<Step>:
  match steps:
    case Nil{}:
      Nil{}
    case Con{+st, rest}:
      Plan.with_sets.swap(Plan.is_assets_mount(st), st, sets, Plan.with_sets.go(sets, rest))

# A boot plan with the host's sets (VK8S_SETS): the assets disk's bin/
# mount becomes the sets' mounts; with no sets (an older, single
# assets.img) the plan stays as it is.
def Plan.with_sets(sets: +List<String>, steps: +List<Step>) -> +List<Step>:
  match sets:
    case Nil{}:
      steps
    case Con{+s, +t}:
      Plan.with_sets.go(Con{s, t}, steps)

# kubeadm's view of the cluster, for its certs and kubeconfig phases
# (vcluster pkg/kubeadm/config.go).
def Plan.kubeadm_config(+c: Cfg) -> String:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      "apiVersion: kubeadm.k8s.io/v1beta4\nkind: InitConfiguration\n"
      ++ "localAPIEndpoint:\n  advertiseAddress: " ++ ip ++ "\n  bindPort: 6443\n"
      ++ "nodeRegistration:\n  name: " ++ name ++ "\n"
      ++ "---\napiVersion: kubeadm.k8s.io/v1beta4\nkind: ClusterConfiguration\n"
      ++ "clusterName: " ++ name ++ "\n"
      ++ "kubernetesVersion: v1.36.6\n"
      ++ "controlPlaneEndpoint: " ++ ip ++ ":6443\n"
      ++ "certificatesDir: " ++ Plan.pki() ++ "\n"
      ++ "networking:\n  serviceSubnet: " ++ svc ++ "\n  podSubnet: " ++ pod ++ "\n  dnsDomain: " ++ dom ++ "\n"
      ++ "apiServer:\n  certSANs:\n  - 127.0.0.1\n  - localhost\n  - 10.0.2.15\n  - 10.0.2.2\n  - " ++ name ++ "\n"
      ++ "---\napiVersion: kubelet.config.k8s.io/v1beta1\nkind: KubeletConfiguration\n"
      ++ "cgroupDriver: cgroupfs\nfailSwapOn: false\nresolvConf: /etc/resolv.conf\n" ++ Plan.image_gc()

# The fake kubelet's serving certificate (host/kubelet_proxy.bend, on
# :10250): CN the node name, SANs the node name, the node IP, localhost
# and 127.0.0.1, signed by the cluster CA. kubeadm makes no kubelet
# serving certificate, but its etcd-server certificate has exactly this
# shape (CN nodeRegistration.name; SANs localhost, 127.0.0.1, ::1, the
# node name and the advertise address; server and client auth), so it
# is made in a scratch certificates dir whose etcd CA is the cluster CA,
# then moved to kubelet-serving.crt/.key. It is made anew at every boot.
def Plan.kubelet_serving_dir() -> String:
  Plan.pki() ++ "/kubelet-serving"

def Plan.kubelet_serving_config(+name: String, +ip: String) -> String:
  "apiVersion: kubeadm.k8s.io/v1beta4\nkind: InitConfiguration\n"
  ++ "localAPIEndpoint:\n  advertiseAddress: " ++ ip ++ "\n  bindPort: 6443\n"
  ++ "nodeRegistration:\n  name: " ++ name ++ "\n"
  ++ "---\napiVersion: kubeadm.k8s.io/v1beta4\nkind: ClusterConfiguration\n"
  ++ "kubernetesVersion: v1.36.6\n"
  ++ "certificatesDir: " ++ Plan.kubelet_serving_dir() ++ "\n"

def Plan.kubelet_serving(+c: Cfg) -> +List<Step>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      +dir = Plan.kubelet_serving_dir()
      +conf = Plan.data() ++ "/kubelet-serving.yaml"
      [ Plan.bb(["sh", "-c", "set -e; rm -rf " ++ dir ++ "; mkdir -p " ++ dir ++ "/etcd; cp " ++ Plan.p("ca.crt") ++ " " ++ dir ++ "/etcd/ca.crt; cp "
          ++ Plan.p("ca.key") ++ " " ++ dir ++ "/etcd/ca.key"]),
        Write{conf, Plan.kubelet_serving_config(name, ip)},
        Run{Plan.bin() ++ "/kubeadm", ["init", "phase", "certs", "etcd-server", "--config", conf]},
        Plan.bb(["sh", "-c", "set -e; mv " ++ dir ++ "/etcd/server.crt " ++ Plan.p("kubelet-serving.crt") ++ "; mv " ++ dir ++ "/etcd/server.key "
          ++ Plan.p("kubelet-serving.key") ++ "; rm -rf " ++ dir]) ]

def Plan.pki_steps(+c: Cfg) -> +List<Step>:
  +kubeadm = Plan.bin() ++ "/kubeadm"
  +conf = Plan.data() ++ "/kubeadm.yaml"
  List.append(&2, Step, [ Write{conf, Plan.kubeadm_config(c)},
    Run{kubeadm, ["init", "phase", "certs", "all", "--config", conf]},
    Run{kubeadm, ["init", "phase", "kubeconfig", "admin", "--config", conf, "--kubeconfig-dir", Plan.pki()]},
    Run{kubeadm, ["init", "phase", "kubeconfig", "super-admin", "--config", conf, "--kubeconfig-dir", Plan.pki()]},
    Run{kubeadm, ["init", "phase", "kubeconfig", "controller-manager", "--config", conf, "--kubeconfig-dir", Plan.pki()]},
    Run{kubeadm, ["init", "phase", "kubeconfig", "scheduler", "--config", conf, "--kubeconfig-dir", Plan.pki()]},
    Plan.bb(["cp", Plan.p("ca.crt"), Plan.p("client-ca.crt")]),
    Plan.bb(["cp", Plan.p("ca.crt"), Plan.p("server-ca.crt")]),
    Plan.bb(["cp", Plan.p("ca.key"), Plan.p("server-ca.key")]) ], Plan.kubelet_serving(c))

def Plan.kine_sock() -> String:
  "unix://" ++ Plan.data() ++ "/kine.sock"

def Plan.etcd_servers(etcd: Bool) -> String:
  match etcd:
    case True{}:
      "https://127.0.0.1:2379"
    case False{}:
      Plan.kine_sock()

# Embedded etcd, single member (vcluster's embedded etcd flags, with the
# peer on loopback: one control-plane VM).
def Plan.etcd_args(+name: String) -> +List<String>:
  [ Plan.flag("name", name),
    Plan.flag("data-dir", Plan.data() ++ "/etcd"),
    Plan.flag("listen-client-urls", "https://127.0.0.1:2379"),
    Plan.flag("advertise-client-urls", "https://127.0.0.1:2379"),
    Plan.flag("listen-peer-urls", "https://127.0.0.1:2380"),
    Plan.flag("initial-advertise-peer-urls", "https://127.0.0.1:2380"),
    Plan.flag("initial-cluster", name ++ "=https://127.0.0.1:2380"),
    Plan.flag("initial-cluster-token", "vcluster"),
    Plan.flag("initial-cluster-state", "new"),
    Plan.flag("listen-metrics-urls", "http://127.0.0.1:2381"),
    Plan.flag("heartbeat-interval", "500"),
    Plan.flag("election-timeout", "5000"),
    Plan.flag("snapshot-count", "10000"),
    Plan.flag("client-cert-auth", "true"),
    Plan.flag("cert-file", Plan.p("etcd/server.crt")),
    Plan.flag("key-file", Plan.p("etcd/server.key")),
    Plan.flag("trusted-ca-file", Plan.p("etcd/ca.crt")),
    Plan.flag("peer-client-cert-auth", "true"),
    Plan.flag("peer-cert-file", Plan.p("etcd/peer.crt")),
    Plan.flag("peer-key-file", Plan.p("etcd/peer.key")),
    Plan.flag("peer-trusted-ca-file", Plan.p("etcd/ca.crt")) ]

# vcluster pkg/k8s/k8s.go StartKineWithDone, as StartBackingStore calls it
# for the embedded database: SQLite (SQLiteParams), no TLS (the embedded
# CaFile, KeyFile and CertFile are empty), the metrics on 2381, the unix
# socket. vcluster merges backingStore.database.embedded.extraArgs over
# it; vk8s has none.
def Plan.kine_args.base() -> +List<String>:
  [ Plan.flag("endpoint", "sqlite://" ++ Plan.data() ++ "/state.db?_journal=WAL&cache=shared&_busy_timeout=30000&_txlock=immediate"),
    Plan.flag("metrics-bind-address", "127.0.0.1:2381"),
    Plan.flag("listen-address", Plan.kine_sock()) ]

def Plan.kine_args() -> +List<String>:
  A.Args.merge(Plan.kine_args.base(), [])

def Plan.store(etcd: Bool, +name: String) -> +List<Step>:
  match etcd:
    case True{}:
      [ Daemon{"etcd", Plan.bin() ++ "/etcd", Plan.etcd_args(name)},
        WaitTcp{"127.0.0.1", 2379, 60000} ]
    case False{}:
      [ Daemon{"kine", Plan.bin() ++ "/kine", Plan.kine_args()},
        WaitFile{Plan.data() ++ "/kine.sock", 30000} ]

# The etcd client certificates go only with etcd (kine listens on a unix
# socket without TLS), as vcluster's StartBackingStore hands them out:
# kubeadm's etcd CA and apiserver-etcd-client pair.
def Plan.etcd_client(etcd: Bool) -> +List<String>:
  match etcd:
    case True{}:
      [ Plan.flag("etcd-cafile", Plan.p("etcd/ca.crt")),
        Plan.flag("etcd-certfile", Plan.p("apiserver-etcd-client.crt")),
        Plan.flag("etcd-keyfile", Plan.p("apiserver-etcd-client.key")) ]
    case False{}:
      []

# vcluster pkg/k8s/k8s.go StartK8S, the apiserver's base flags with
# PrivateNodes.Enabled (and Konnectivity off), in vcluster's order and with
# vcluster's values; vk8s's paths. It passes --endpoint-reconciler-type=none
# twice, as vcluster does.
def Plan.apiserver_args.base(+c: Cfg) -> +List<String>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      List.append(&2, String,
        [ Plan.flag("service-cluster-ip-range", svc),
          Plan.flag("bind-address", "127.0.0.1"),
          Plan.flag("allow-privileged", "true"),
          Plan.flag("authorization-mode", "Node,RBAC"),
          Plan.flag("client-ca-file", Plan.p("client-ca.crt")),
          Plan.flag("enable-bootstrap-token-auth", "true"),
          Plan.flag("etcd-servers", Plan.etcd_servers(etcd)) ],
      List.append(&2, String, Plan.etcd_client(etcd),
        [ Plan.flag("proxy-client-cert-file", Plan.p("front-proxy-client.crt")),
          Plan.flag("proxy-client-key-file", Plan.p("front-proxy-client.key")),
          Plan.flag("requestheader-allowed-names", "front-proxy-client"),
          Plan.flag("requestheader-client-ca-file", Plan.p("front-proxy-ca.crt")),
          Plan.flag("requestheader-extra-headers-prefix", "X-Remote-Extra-"),
          Plan.flag("requestheader-group-headers", "X-Remote-Group"),
          Plan.flag("requestheader-username-headers", "X-Remote-User"),
          Plan.flag("secure-port", "6443"),
          Plan.flag("service-account-issuer", "https://kubernetes.default.svc." ++ dom),
          Plan.flag("service-account-key-file", Plan.p("sa.pub")),
          Plan.flag("service-account-signing-key-file", Plan.p("sa.key")),
          Plan.flag("tls-cert-file", Plan.p("apiserver.crt")),
          Plan.flag("tls-private-key-file", Plan.p("apiserver.key")),
          Plan.flag("profiling", "false"),
          Plan.flag("advertise-address", "127.0.0.1"),
          Plan.flag("endpoint-reconciler-type", "none"),
          Plan.flag("kubelet-client-certificate", Plan.p("apiserver-kubelet-client.crt")),
          Plan.flag("kubelet-client-key", Plan.p("apiserver-kubelet-client.key")),
          Plan.flag("enable-admission-plugins", "NodeRestriction"),
          Plan.flag("endpoint-reconciler-type", "none"),
          Plan.flag("kubelet-preferred-address-types", "InternalDNS,InternalIP,Hostname,ExternalDNS,ExternalIP") ]))

# vk8s's apiServer.extraArgs: merged over the base list as vcluster merges
# them (command.MergeArgs), so each replaces vcluster's flag of that name.
# - --bind-address=0.0.0.0: vcluster binds 127.0.0.1 and serves the API
#   through its own proxy; vk8s's API is reached through bend-vmm's port
#   forward to the guest's 6443 and, from worker VMs, over the VM LAN, so
#   it binds every address.
# - --advertise-address=<node ip>: for the same reason it advertises the
#   node's address on the VM LAN, which workers reach, not 127.0.0.1.
# - --endpoint-reconciler-type=lease: vcluster passes none and its
#   k8sdefaultendpoint controller keeps default/kubernetes; until that
#   controller is ported, the apiserver's lease reconciler keeps it.
def Plan.apiserver_overrides(+ip: String) -> +List<String>:
  [ Plan.flag("bind-address", "0.0.0.0"),
    Plan.flag("advertise-address", ip),
    Plan.flag("endpoint-reconciler-type", "lease") ]

# Since the k8sdefaultendpoint port (src/translate/endpoint.bend): vcluster's
# --endpoint-reconciler-type=none stays, and PID 1 writes default/kubernetes
# (Plan.default_endpoints). The plan uses these; apiserver_overrides and
# apiserver_args above keep the lease reconciler, as their laws state.
def Plan.apiserver_overrides_ep(+ip: String) -> +List<String>:
  [ Plan.flag("bind-address", "0.0.0.0"),
    Plan.flag("advertise-address", ip) ]

def Plan.apiserver_args_ep(+c: Cfg) -> +List<String>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      A.Args.merge(Plan.apiserver_args.base(Cfg{name, ip, svc, pod, dom, port, etcd}), Plan.apiserver_overrides_ep(ip))

def Plan.apiserver_args(+c: Cfg) -> +List<String>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      A.Args.merge(Plan.apiserver_args.base(Cfg{name, ip, svc, pod, dom, port, etcd}), Plan.apiserver_overrides(ip))

# vcluster pkg/k8s/k8s.go StartK8S, the controller manager's base flags with
# PrivateNodes.Enabled. The cluster signing pair is the server CA's
# (appendClusterSigningArgs without a split CA: vk8s copies kubeadm's ca.crt
# to both client-ca.crt and server-ca.crt). Sync.ToHost.
# ResourceClaimTemplates is off, so the controllers list has no suffix.
def Plan.controller_manager_args.base(+c: Cfg) -> +List<String>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      +kc = Plan.p("controller-manager.conf")
      [ Plan.flag("service-cluster-ip-range", svc),
        Plan.flag("authentication-kubeconfig", kc),
        Plan.flag("authorization-kubeconfig", kc),
        Plan.flag("bind-address", "127.0.0.1"),
        Plan.flag("client-ca-file", Plan.p("client-ca.crt")),
        Plan.flag("cluster-name", "kubernetes"),
        Plan.flag("kubeconfig", kc),
        Plan.flag("requestheader-client-ca-file", Plan.p("front-proxy-ca.crt")),
        Plan.flag("root-ca-file", Plan.p("server-ca.crt")),
        Plan.flag("service-account-private-key-file", Plan.p("sa.key")),
        Plan.flag("use-service-account-credentials", "true"),
        Plan.flag("leader-elect", "true"),
        Plan.flag("cluster-signing-cert-file", Plan.p("server-ca.crt")),
        Plan.flag("cluster-signing-key-file", Plan.p("server-ca.key")),
        Plan.flag("controllers", "*,bootstrapsigner,tokencleaner"),
        Plan.flag("allocate-node-cidrs", "true"),
        Plan.flag("cluster-cidr", pod),
        Plan.flag("cloud-provider", "external") ]

# vcluster pkg/k8s/k8s.go, classic mode without the virtual scheduler
# (the default): the shared flags, then its controller set and periods
# instead of the private-nodes ones (no node lifecycle: the syncer keeps
# the fake nodes' status).
def Plan.controller_manager_classic_flags() -> +List<String>:
  [ Plan.flag("controllers", "*,-nodeipam,-nodelifecycle,-persistentvolume-binder,-attachdetach,-persistentvolume-expander,-cloud-node-lifecycle,-ttl"),
    Plan.flag("node-monitor-grace-period", "180s"),
    Plan.flag("node-monitor-period", "30s"),
    Plan.flag("pvclaimbinder-sync-period", "60s"),
    Plan.flag("horizontal-pod-autoscaler-sync-period", "60s") ]

def Plan.controller_manager_args_classic(+c: Cfg) -> +List<String>:
  List.append(&2, String, List.take(&2, String, Plan.controller_manager_args.base(c), 14n), Plan.controller_manager_classic_flags())

# vk8s has no controllerManager.extraArgs.
def Plan.controller_manager_args(+c: Cfg) -> +List<String>:
  A.Args.merge(Plan.controller_manager_args.base(c), [])

# vcluster pkg/k8s/k8s.go StartK8S, the scheduler's base flags (it runs
# with PrivateNodes.Enabled).
def Plan.scheduler_args.base() -> +List<String>:
  +kc = Plan.p("scheduler.conf")
  [ Plan.flag("authentication-kubeconfig", kc),
    Plan.flag("authorization-kubeconfig", kc),
    Plan.flag("bind-address", "127.0.0.1"),
    Plan.flag("kubeconfig", kc),
    Plan.flag("leader-elect", "true") ]

# vk8s has no scheduler.extraArgs.
def Plan.scheduler_args() -> +List<String>:
  A.Args.merge(Plan.scheduler_args.base(), [])

# --- Idle tuning of the standalone control plane (vk8s design, docs/GOAL.md
# section 10). Laid over vcluster's base lists as vcluster lays extraArgs
# (command.MergeArgs), so the base lists and their laws stay vcluster's.
#
# - --leader-elect=false: a vk8s cluster has one control plane (no
#   control-plane join). Upstream defaults to true with a 15 s lease, a
#   10 s renew deadline and a 2 s retry period (component-base
#   config/v1alpha1 RecommendedDefaultLeaderElectionConfiguration), so each
#   component writes its Lease every 2 s, and the API server and the store
#   serve each write, for ever. No conformance test reads those Leases.
# - -ttl: the TTL controller annotates nodes with
#   node.alpha.kubernetes.io/ttl for the kubelet's TTL-based Secret and
#   ConfigMap cache; the kubelet's default change detection is Watch, which
#   ignores it. No test of the conformance list (test/conformance/testdata/
#   conformance.yaml, v1.36.0) names TTL, the e2e framework reads a missing
#   annotation as 0 (GetPodSecretUpdateTimeout), and vcluster turns it off
#   in both its classic controller sets. Every other default controller
#   stays: conformance exercises it (persistentvolume-binder, the PV and
#   PVC lifecycle), the cluster needs it (nodeipam for flannel,
#   bootstrapsigner for token joins), or it has no idle work to save.
def Plan.controller_manager_idle() -> +List<String>:
  [ Plan.flag("leader-elect", "false"),
    Plan.flag("controllers", "*,bootstrapsigner,tokencleaner,-ttl") ]

def Plan.controller_manager_args.v2(+c: Cfg) -> +List<String>:
  A.Args.merge(Plan.controller_manager_args.base(c), Plan.controller_manager_idle())

def Plan.scheduler_idle() -> +List<String>:
  [ Plan.flag("leader-elect", "false") ]

def Plan.scheduler_args.v2() -> +List<String>:
  A.Args.merge(Plan.scheduler_args.base(), Plan.scheduler_idle())

# vcluster pkg/k8s/k8s.go, classic mode with the virtual scheduler
# (IsVirtualSchedulerEnabled): the node lifecycle controller runs, with
# hour-long node monitor periods (the syncer keeps the real nodes' status).
def Plan.controller_manager_vsched_flags() -> +List<String>:
  [ Plan.flag("controllers", "*,-nodeipam,-persistentvolume-binder,-attachdetach,-persistentvolume-expander,-cloud-node-lifecycle,-ttl"),
    Plan.flag("node-monitor-grace-period", "1h"),
    Plan.flag("node-monitor-period", "1h"),
    Plan.flag("pvclaimbinder-sync-period", "60s"),
    Plan.flag("horizontal-pod-autoscaler-sync-period", "60s") ]

def Plan.controller_manager_args_vsched(+c: Cfg) -> +List<String>:
  List.append(&2, String, List.take(&2, String, Plan.controller_manager_args.base(c), 14n), Plan.controller_manager_vsched_flags())

def Plan.vsched.daemon(cm: Bool, +c: Cfg, +name: String, +prog: String, +args: +List<String>) -> +List<Step>:
  match cm:
    case True{}:
      [Daemon{name, prog, Plan.controller_manager_args_vsched(c)},
       Daemon{"kube-scheduler", Plan.bin() ++ "/kube-scheduler", Plan.scheduler_args()}]
    case False{}:
      [Daemon{name, prog, args}]

def Plan.vsched.step(+c: Cfg, s: Step) -> +List<Step>:
  match s:
    case Daemon{+name, +prog, +args}:
      Plan.vsched.daemon(String.eq(name, "kube-controller-manager"), c, name, prog, args)
    case other:
      [other]

# A classic plan with vcluster's virtual scheduler: the controller manager
# takes the virtual-scheduler flags and kube-scheduler starts after it
# (k8s.go StartK8S runs the scheduler when IsVirtualSchedulerEnabled).
def Plan.virtual_scheduler(+c: Cfg, ss: +List<Step>) -> +List<Step>:
  match ss:
    case Nil{}:
      Nil{}
    case Con{s, t}:
      List.append(&2, Step, Plan.vsched.step(c, s), Plan.virtual_scheduler(c, t))

def Plan.syncer_config.daemon(hit: Bool, +path: String, +name: String, +prog: String, +args: +List<String>) -> Step:
  match hit:
    case True{}:
      Daemon{name, prog, List.append(&2, String, args, ["--config", path])}
    case False{}:
      Daemon{name, prog, args}

def Plan.syncer_config.step(+path: String, s: Step) -> Step:
  match s:
    case Daemon{+name, +prog, +args}:
      Plan.syncer_config.daemon(String.eq(name, "syncer"), path, name, prog, args)
    case other:
      other

# The syncer reads the vcluster.yaml at path (vk8s create -f puts it on
# the share).
def Plan.syncer_config(+path: String, ss: +List<Step>) -> +List<Step>:
  match ss:
    case Nil{}:
      Nil{}
    case Con{s, t}:
      Con{Plan.syncer_config.step(path, s), Plan.syncer_config(path, t)}

# A POSIX shell single-quoted word: ' becomes '\''.
def Plan.sh_quote.char(q: Bool, c: U32, rest: String) -> String:
  match q:
    case True{}:
      "'\\''" ++ rest
    case False{}:
      SCon{Chr{c}, rest}

def Plan.sh_quote.go(s: String) -> String:
  match s:
    case SNil{}:
      ""
    case SCon{Chr{+c}, t}:
      Plan.sh_quote.char(U32.is_eq(c, 39), c, Plan.sh_quote.go(t))

def Plan.sh_quote(s: String) -> String:
  "'" ++ Plan.sh_quote.go(s) ++ "'"

# vcluster's k8sdefaultendpoint for vk8s (src/translate/endpoint.bend,
# standalone): default/kubernetes Endpoints and EndpointSlice at the node's
# address and 6443, applied once the API server answers (its address never
# changes, and with the reconciler off the API server leaves them alone).
# It waits up to 10 s for the default namespace, times VK8S_WAIT_SCALE
# (PID 1's environment, from the kernel command line).
def Plan.default_endpoints.script(+c: Cfg) -> String:
  match c:
    case Cfg{name, +ip, svc, pod, dom, port, etcd}:
      +ep = "{\"apiVersion\":\"v1\",\"kind\":\"Endpoints\"," ++ String.drop(J.Json.show(E.Ep.standalone_endpoints(ip, 6443)), 1n)
      +sl = "{\"apiVersion\":\"discovery.k8s.io/v1\",\"kind\":\"EndpointSlice\"," ++ String.drop(J.Json.show(E.Ep.standalone_slice(ip, 6443)), 1n)
      "set -e; k=" ++ Plan.sh_quote(Plan.bin() ++ "/kubectl") ++ "; a=" ++ Plan.sh_quote(Plan.p("super-admin.conf"))
        ++ "; w=${VK8S_WAIT_SCALE:-1}; case $w in *[!0-9]*) w=1;; esac; n=$((10 * w)); i=0; while [ $i -lt $n ]; do"
        ++ " $k --kubeconfig $a get ns default >/dev/null 2>&1 && break; sleep 1; i=$((i + 1)); done; printf %s "
        ++ Plan.sh_quote(ep) ++ " | $k --kubeconfig $a apply -f - && printf %s " ++ Plan.sh_quote(sl) ++ " | $k --kubeconfig $a apply -f -"

def Plan.default_endpoints(+c: Cfg) -> Step:
  Plan.bb(["sh", "-c", Plan.default_endpoints.script(c)])

# The API server healthy before kube-controller-manager starts (vk8s
# design, docs/GOAL.md section 10). Without leader election
# (Plan.controller_manager_idle) kube-controller-manager builds its
# controller context at once, and that waits only 10 s for the API
# server's /healthz, then the process exits (kubernetes v1.36.0
# cmd/kube-controller-manager/app/controllermanager.go Run, "No leader
# election, run directly", and CreateControllerContext:
# genericcontrollermanager.WaitForAPIServer(versionedClient,
# 10*time.Second)). With leader election it first retried its lease every
# 2 s until the API server served it, so it never met that limit. The API
# server opens 6443 before its post-start hooks finish, and on a slow or
# emulated CPU /healthz stays unhealthy for longer than 10 s. So the plan
# waits for /healthz itself, up to 120 s (WaitTcp's limit for 6443) times
# VK8S_WAIT_SCALE; a wait that runs out does not stop the boot (the
# supervisor still restarts an exited kube-controller-manager).
def Plan.apiserver_healthy.script() -> String:
  "k=" ++ Plan.sh_quote(Plan.bin() ++ "/kubectl") ++ "; a=" ++ Plan.sh_quote(Plan.p("super-admin.conf"))
    ++ "; w=${VK8S_WAIT_SCALE:-1}; case $w in *[!0-9]*) w=1;; esac; n=$((120 * w)); i=0;"
    ++ " until $k --kubeconfig $a get --raw=/healthz >/dev/null 2>&1; do [ $i -ge $n ] && break; sleep 1; i=$((i + 1)); done"

def Plan.apiserver_healthy() -> Step:
  Plan.bb(["sh", "-c", Plan.apiserver_healthy.script()])

# The default endpoints step, after the /healthz wait: the step right
# before kube-controller-manager in Plan.control_plane.k8s.
def Plan.default_endpoints.v2(+c: Cfg) -> Step:
  Plan.bb(["sh", "-c", Plan.apiserver_healthy.script() ++ "; " ++ Plan.default_endpoints.script(c)])

# The guest image installs host/init.bend once: /usr/bin/vk8s-guest
# (dynamic glibc, with libssl.so.3 and libcrypto.so.3 for
# bend-kube-runtime's dlopen'd TLS client). /sbin/vk8s-init, PID 1, is a
# link to it. The daemons (the syncer, the join server, the snapshotter)
# run it by this path.
def Plan.guest_bin() -> String:
  "/usr/bin/vk8s-guest"

# The standalone /node/join server (host/join_server.bend; vk8s design,
# docs/ref/standalone-decisions.md J1: vcluster's handler is closed
# source). It listens on 8443 with the API server's serving certificate,
# and reads token Secrets from the API server as Plan.join_server_user().
def Plan.join_server() -> Step:
  Daemon{"join-server", Plan.guest_bin(), ["join-server"]}

# The join server's user at the API server: the front-proxy client
# certificate with this X-Remote-User and no groups (not system:masters).
def Plan.join_server_user() -> String:
  "vk8s:join-server"

def Plan.control_plane.k8s(+c: Cfg) -> +List<Step>:
  [ Daemon{"kube-apiserver", Plan.bin() ++ "/kube-apiserver", Plan.apiserver_args_ep(c)},
    WaitTcp{"127.0.0.1", 6443, 120000},
    Plan.default_endpoints.v2(c),
    Daemon{"kube-controller-manager", Plan.bin() ++ "/kube-controller-manager", Plan.controller_manager_args.v2(c)},
    Daemon{"kube-scheduler", Plan.bin() ++ "/kube-scheduler", Plan.scheduler_args.v2()},
    Plan.join_server(),
    Log{"vk8s: control plane up"} ]

def Plan.control_plane(+c: Cfg) -> +List<Step>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      List.append(&2, Step, Plan.store(etcd, name), Plan.control_plane.k8s(Cfg{name, ip, svc, pod, dom, port, etcd}))

# The host's state dir for this cluster, shared over virtio-9p (bend-vmm --share).
def Plan.host_dir() -> String:
  "/var/lib/vk8s-host"

# The admin kubeconfig as the host reaches the API: through bend-vmm's
# forward of 127.0.0.1:<port> to the guest's 6443, with the context named
# vk8s_<name> (vcluster's docker driver names it vcluster-docker_<name>).
def Plan.publish(+c: Cfg) -> +List<Step>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      +ctx = "vk8s_" ++ name
      [ Plan.bb(["sh", "-c",
          "sed -e 's#https://" ++ ip ++ ":6443#https://127.0.0.1:" ++ U32.show(port) ++ "#'"
          ++ " -e 's#kubernetes-super-admin@" ++ name ++ "#" ++ ctx ++ "#g'"
          ++ " " ++ Plan.p("super-admin.conf") ++ " > " ++ Plan.host_dir() ++ "/kubeconfig.yaml.tmp"
          ++ " && mv " ++ Plan.host_dir() ++ "/kubeconfig.yaml.tmp " ++ Plan.host_dir() ++ "/kubeconfig.yaml"]),
        Log{"vk8s: kubeconfig published"} ]

# --- The control-plane VM as a node (vcluster joinNode.enabled, the
# default): containerd, kubelet and kube-proxy run beside the control plane.

# The CRI image service. Layer blobs go once unpacked
# (docs/GOAL.md section 10): discard_unpacked_layers lets containerd's GC
# remove a layer from the content store after the snapshotter unpacked
# it (containerd v2.2.3 internal/cri/config/config.go ImageConfig), so a
# node keeps each layer once (the snapshot), not twice. The transfer
# service does not support it; containerd 2.1+ then falls back to the
# local pull by itself (docs/cri/config.md, "Configuration differences
# and automatic fallback to Local Mode"). use_local_image_pull says so
# in the config instead of in a warning at every start.
def Plan.containerd_images() -> String:
  "[plugins.'io.containerd.cri.v1.images']\n  snapshotter = \"overlayfs\"\n"
  ++ "  discard_unpacked_layers = true\n  use_local_image_pull = true\n"
  ++ "  [plugins.'io.containerd.cri.v1.images'.pinned_images]\n    sandbox = \"registry.k8s.io/pause:3.10.2\"\n"
  ++ "  [plugins.'io.containerd.cri.v1.images'.registry]\n    config_path = \"/etc/containerd/certs.d\"\n"

def Plan.containerd_config() -> String:
  "version = 3\nroot = \"/var/lib/vcluster/containerd\"\nstate = \"/run/containerd\"\n"
  ++ "[grpc]\n  address = \"/run/containerd/containerd.sock\"\n"
  ++ Plan.containerd_images()
  ++ "[plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runc]\n  runtime_type = \"io.containerd.runc.v2\"\n"
  ++ "  [plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runc.options]\n    SystemdCgroup = false\n    BinaryName = \"/var/lib/vcluster/bin/runc\"\n"
  ++ "[plugins.'io.containerd.cri.v1.runtime'.cni]\n  bin_dirs = [\"/opt/cni/bin\"]\n  conf_dir = \"/etc/cni/net.d\"\n"

# gVisor (docs/GOAL.md section 8): an opt-in runtime for pods that name
# the RuntimeClass gvisor. containerd 2.x config v3 keys (containerd
# docs/cri/config.md, "Runtime classes"); runtime_path is the shim on the
# node set, so no PATH lookup; the generic runtimeoptions/v1 options hand
# the shim its own file (gVisor g3doc/user_guide/containerd/
# configuration.md). No default_runtime_name: runc stays the default.
def Plan.containerd_runsc() -> String:
  "[plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runsc]\n"
  ++ "  runtime_type = \"io.containerd.runsc.v1\"\n"
  ++ "  runtime_path = \"" ++ Plan.bin() ++ "/containerd-shim-runsc-v1\"\n"
  ++ "  [plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runsc.options]\n"
  ++ "    TypeUrl = \"io.containerd.runsc.v1.options\"\n"
  ++ "    ConfigPath = \"/etc/containerd/runsc.toml\"\n"

# The shim's options (gVisor pkg/shim/v1/runsc/options.go): runsc from the
# node set (it finds its gvisor-bin/ beside itself), and the systrap
# platform (seccomp traps, no nested virtualization; runsc's default,
# named so a later default does not change it).
def Plan.runsc_toml() -> String:
  "binary_name = \"" ++ Plan.bin() ++ "/runsc\"\n[runsc_config]\n  platform = \"systrap\"\n"

def Plan.containerd_config.v2() -> String:
  Plan.containerd_config() ++ Plan.containerd_runsc()

# The RuntimeClass (gVisor g3doc/user_guide/containerd/quick_start.md).
def Plan.runtimeclass_gvisor() -> String:
  "apiVersion: node.k8s.io/v1\nkind: RuntimeClass\nmetadata:\n  name: gvisor\nhandler: runsc\n"

def Plan.runtimeclass_path() -> String:
  "/etc/vk8s/runtimeclass-gvisor.yaml"

# One node: a bridge with this node's /24 of the pod CIDR (the first /24
# is what kube-controller-manager allocates to the first node).
def Plan.cni_config() -> String:
  "{\"cniVersion\":\"1.0.0\",\"name\":\"vk8s\",\"plugins\":["
  ++ "{\"type\":\"bridge\",\"bridge\":\"cni0\",\"isGateway\":true,\"ipMasq\":true,\"hairpinMode\":true,"
  ++ "\"ipam\":{\"type\":\"host-local\",\"ranges\":[[{\"subnet\":\"10.244.0.0/24\"}]],\"routes\":[{\"dst\":\"0.0.0.0/0\"}]}},"
  ++ "{\"type\":\"portmap\",\"capabilities\":{\"portMappings\":true}}]}\n"

def Plan.kubelet_config(+dom: String) -> String:
  "apiVersion: kubelet.config.k8s.io/v1beta1\nkind: KubeletConfiguration\n"
  ++ "authentication:\n  anonymous:\n    enabled: false\n  webhook:\n    enabled: true\n  x509:\n    clientCAFile: " ++ Plan.p("ca.crt") ++ "\n"
  ++ "authorization:\n  mode: Webhook\n"
  ++ "cgroupDriver: cgroupfs\n"
  ++ "clusterDNS:\n- 10.96.0.10\nclusterDomain: " ++ dom ++ "\n"
  ++ "containerRuntimeEndpoint: unix:///run/containerd/containerd.sock\n"
  ++ "failSwapOn: false\nresolvConf: /etc/resolv.conf\nstaticPodPath: /etc/kubernetes/manifests\n" ++ Plan.image_gc()

def Plan.kubelet_args(+c: Cfg) -> +List<String>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      [ Plan.flag("config", Plan.data() ++ "/kubelet-config.yaml"),
        Plan.flag("kubeconfig", Plan.p("kubelet.conf")),
        Plan.flag("root-dir", Plan.data() ++ "/kubelet"),
        Plan.flag("hostname-override", name),
        Plan.flag("node-ip", ip) ]

# The kubelet's idle tuning on every node (vk8s design, docs/GOAL.md
# section 10):
# - --housekeeping-interval=30s: cAdvisor's per-container stats period.
#   The kubelet's default is 10 s, and dynamic housekeeping backs an
#   unchanged container off to at most 15 s (pkg/kubelet/cadvisor/
#   cadvisor_linux.go, v1.36.0: defaultHousekeepingInterval,
#   maxHousekeepingInterval); a base at or above that maximum stays the
#   period (cadvisor v0.56.2 manager/container.go
#   nextHousekeepingInterval). The eviction manager asks for fresh root
#   stats on demand (MaxAge 0), so it does not wait for this period.
# Kept at upstream defaults, on purpose:
# - syncFrequency (1m, pkg/kubelet/apis/config/v1beta1/defaults.go): it
#   bounds how late a ConfigMap or Secret update reaches a volume, and the
#   conformance tests wait 240 s for that, "based on default Kubelet sync
#   period (1 minute)" (test/e2e/framework/pod/resource.go
#   GetPodSecretUpdateTimeout); the per-pod resync jitters up to 1.5 times.
# - The image and container GC periods are constants (pkg/kubelet/
#   kubelet.go: ImageGCPeriod 5 min, ContainerGCPeriod 1 min), not
#   settings; Plan.image_gc already sets the image age.
# - nodeStatusUpdateFrequency, nodeStatusReportFrequency and the node
#   lease: node health, which docs/GOAL.md section 10 keeps.
def Plan.kubelet_idle() -> +List<String>:
  [ Plan.flag("housekeeping-interval", "30s") ]

def Plan.kubelet_args.v2(+c: Cfg) -> +List<String>:
  List.append(&2, String, Plan.kubelet_args(c), Plan.kubelet_idle())

# --- Go runtime settings per daemon (vk8s design, docs/GOAL.md section 10).
# Upstream runs every component with Go's defaults: GOGC=100 (the heap
# grows to twice the live heap before a collection) and no GOMEMLIMIT.
# GOGC=50 lets each heap grow to 1.5 times its live data, so an idle
# component holds about a quarter less heap, at the price of collecting
# twice as often under load. GOMEMLIMIT is a soft limit near which the
# runtime collects and returns memory sooner; it never kills a process.
# Each limit sits well above what the component holds in a busy
# single-node cluster (conformance), so it bounds spikes without making
# the collector run all the time. PID 1 puts a daemon's settings in its
# environment when it starts it (host/init.bend Proc.start_env; it used
# to start it under `busybox env`, Plan.env_prog and Plan.env_args,
# which stay for their laws); the boot plans and their laws keep the
# daemons' own programs.
type GoEnv is Data:
  GoEnv{name: String, gogc: String, limit: String}

def Plan.go_envs() -> +List<GoEnv>:
  [ GoEnv{"kube-apiserver", "50", "640MiB"},
    GoEnv{"kube-controller-manager", "50", "256MiB"},
    GoEnv{"kube-scheduler", "50", "128MiB"},
    GoEnv{"kubelet", "50", "192MiB"},
    GoEnv{"containerd", "50", "128MiB"},
    GoEnv{"kine", "50", "128MiB"},
    GoEnv{"etcd", "50", "256MiB"} ]

def Plan.go_env.name(e: GoEnv) -> String:
  match e:
    case GoEnv{n, g, l}:
      n

def Plan.go_env.words(e: GoEnv) -> +List<String>:
  match e:
    case GoEnv{n, +g, +l}:
      ["GOGC=" ++ g, "GOMEMLIMIT=" ++ l]

def Plan.go_env.pick(hit: Bool, +e: GoEnv, later: +List<String>) -> +List<String>:
  match hit:
    case True{}:
      Plan.go_env.words(e)
    case False{}:
      later

def Plan.go_env.find(es: +List<GoEnv>, +name: String) -> +List<String>:
  match es:
    case Nil{}:
      []
    case Con{+e, t}:
      Plan.go_env.pick(String.eq(name, Plan.go_env.name(e)), e, Plan.go_env.find(t, name))

# The environment words of a daemon, by its name; none for the others.
def Plan.go_env(+name: String) -> +List<String>:
  Plan.go_env.find(Plan.go_envs(), name)

# Optional CPU 0 placement for the five single-node services tested
# together. Never constrain containerd or its descendants (user pods).
def Plan.pin_service(setting: String, name: String) -> Bool:
  match setting:
    case "1":
      match name:
        case "kube-apiserver":
          True{}
        case "kube-controller-manager":
          True{}
        case "kube-scheduler":
          True{}
        case "kine":
          True{}
        case "kubelet":
          True{}
        case _:
          False{}
    case _:
      False{}

# Every vk8s control plane has one API server, including clusters with
# workers. Kubernetes 1.36's version-skew proxy has no peer to forward
# to, but renews a storage lease every ten seconds. Apply this default
# at service start so restore and supervisor restarts use it too.
# A caller supplying feature gates owns the entire flag (Args.merge).
def Plan.daemon_args(name: String, args: +List<String>) -> +List<String>:
  match name:
    case "kube-apiserver":
      A.Args.merge([Plan.flag("feature-gates", "UnknownVersionInteroperabilityProxy=false")], args)
    case _:
      args

# What PID 1 starts for a daemon with environment words env: the program
# itself when there are none, else busybox (bb) running
# `env WORD... PROG ARGS...`.
def Plan.env_prog(env: +List<String>, +bb: String, +prog: String) -> String:
  match env:
    case Nil{}:
      prog
    case Con{e, t}:
      bb

def Plan.env_args(env: +List<String>, +prog: String, +args: +List<String>) -> +List<String>:
  match env:
    case Nil{}:
      args
    case Con{+e, +t}:
      Con{"env", Con{e, List.append(&2, String, t, Con{prog, args})}}

def Plan.kube_proxy_args(+c: Cfg) -> +List<String>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      [ Plan.flag("kubeconfig", Plan.p("kube-proxy.conf")),
        Plan.flag("cluster-cidr", pod),
        Plan.flag("hostname-override", name),
        Plan.flag("proxy-mode", "iptables") ]

# containerd and the CNI plugins (copied to /opt/cni/bin, where flannel
# adds its own), the same on every node.
# vk8s's image cache: a pull-through registry per upstream, in the cache VM
# (Plan.cache), reached from every cluster at the host (10.0.2.2) on these
# ports. (vind's analogue is experimental.docker.registryProxy, which reads
# the host Docker's image store.)
type Mirror is Data:
  Mirror{registry: String, upstream: String, port: U32}

def Plan.mirrors() -> +List<Mirror>:
  [ Mirror{"docker.io", "https://registry-1.docker.io", 15001},
    Mirror{"registry.k8s.io", "https://registry.k8s.io", 15002},
    Mirror{"ghcr.io", "https://ghcr.io", 15003},
    Mirror{"quay.io", "https://quay.io", 15004} ]

# Plan.mirrors with the host side of the cache at base, base+1, ...: a
# home's VK8S_CACHE_PORT (docs/ref/isolated-instances.md). Plan.mirrors is
# Plan.mirrors_at(15001).
def Plan.mirrors_at(+base: U32) -> +List<Mirror>:
  [ Mirror{"docker.io", "https://registry-1.docker.io", base},
    Mirror{"registry.k8s.io", "https://registry.k8s.io", (base + 1 : U32)},
    Mirror{"ghcr.io", "https://ghcr.io", (base + 2 : U32)},
    Mirror{"quay.io", "https://quay.io", (base + 3 : U32)} ]

def Plan.mirror_port(m: Mirror) -> U32:
  match m:
    case Mirror{r, up, port}:
      port

def Plan.mirror_ports(ms: +List<Mirror>) -> +List<U32>:
  match ms:
    case Nil{}:
      Nil{}
    case Con{+m, rest}:
      Con{Plan.mirror_port(m), Plan.mirror_ports(rest)}

# containerd's hosts.toml for one registry: the cache first; containerd
# falls back to the upstream server when the cache does not answer.
def Plan.hosts_toml(m: Mirror) -> String:
  match m:
    case Mirror{r, +up, +port}:
      "server = \"" ++ up ++ "\"\n\n[host.\"http://10.0.2.2:" ++ U32.show(port) ++ "\"]\n  capabilities = [\"pull\", \"resolve\"]\n"

def Plan.mirror_name(m: Mirror) -> String:
  match m:
    case Mirror{r, up, port}:
      r

# The cache with `pull` only (security review F5): containerd resolves a
# tag to a digest at the upstream and fetches content by digest from the
# cache, so a cache never chooses what a tag means (containerd docs/hosts.md:
# resolving "must be considered a trusted operation").
def Plan.hosts_toml_pull(m: Mirror) -> String:
  match m:
    case Mirror{r, +up, +port}:
      "server = \"" ++ up ++ "\"\n\n[host.\"http://10.0.2.2:" ++ U32.show(port) ++ "\"]\n  capabilities = [\"pull\"]\n"

def Plan.mirror_steps(ms: +List<Mirror>) -> +List<Step>:
  match ms:
    case Nil{}:
      Nil{}
    case Con{+m, rest}:
      Con{Write{"/etc/containerd/certs.d/" ++ Plan.mirror_name(m) ++ "/hosts.toml", Plan.hosts_toml_pull(m)}, Plan.mirror_steps(rest)}

def Plan.mirror_path(m: Mirror) -> String:
  "/etc/containerd/certs.d/" ++ Plan.mirror_name(m) ++ "/hosts.toml"

def Plan.cache_write.pick(hit: Bool, +p: String, m: Mirror, more: Maybe<&2, Step>) -> Maybe<&2, Step>:
  match hit:
    case True{}:
      Some{Write{p, Plan.hosts_toml_pull(m)}}
    case False{}:
      more

def Plan.cache_write.find(ms: +List<Mirror>, +p: String) -> Maybe<&2, Step>:
  match ms:
    case Nil{}:
      None{}
    case Con{+m, rest}:
      Plan.cache_write.pick(String.eq(p, Plan.mirror_path(m)), p, m, Plan.cache_write.find(rest, p))

# A mirror's hosts.toml step, rewritten for the cache at base (None: any
# other step).
def Plan.cache_write(+base: U32, st: Step) -> Maybe<&2, Step>:
  match st:
    case Write{+p, t}:
      Plan.cache_write.find(Plan.mirrors_at(base), p)
    case _:
      None{}

def Plan.cache_step.pick(m: Maybe<&2, Step>, st: Step) -> Step:
  match m:
    case None{}:
      st
    case Some{w}:
      w

def Plan.cache_steps(+base: U32, steps: +List<Step>) -> +List<Step>:
  match steps:
    case Nil{}:
      Nil{}
    case Con{+st, rest}:
      Con{Plan.cache_step.pick(Plan.cache_write(base, st), st), Plan.cache_steps(base, rest)}

def Plan.with_cache_port.go(dflt: Bool, +base: U32, steps: +List<Step>) -> +List<Step>:
  match dflt:
    case True{}:
      steps
    case False{}:
      Plan.cache_steps(base, steps)

# A boot plan whose hosts.toml files name the cache at base (PID 1's
# VK8S_CACHE_PORT): the plan as it is for the default 15001.
def Plan.with_cache_port(+base: U32, steps: +List<Step>) -> +List<Step>:
  Plan.with_cache_port.go(U32.is_eq(base, 15001), base, steps)

# The cache VM's registry config for one upstream (distribution v3).
def Plan.registry_config(m: Mirror) -> String:
  match m:
    case Mirror{+r, +up, +port}:
      "version: 0.1\nlog:\n  level: warn\nstorage:\n  filesystem:\n    rootdirectory: " ++ Plan.data() ++ "/cache/" ++ r
        ++ "\n  delete:\n    enabled: true\nhttp:\n  addr: :" ++ U32.show(port) ++ "\nproxy:\n  remoteurl: " ++ up ++ "\n  ttl: 168h\n"

def Plan.registry_steps(ms: +List<Mirror>) -> +List<Step>:
  match ms:
    case Nil{}:
      Nil{}
    case Con{+m, rest}:
      +cfg = "/etc/registry/" ++ Plan.mirror_name(m) ++ ".yml"
      Con{Write{cfg, Plan.registry_config(m)},
        Con{Daemon{"registry-" ++ Plan.mirror_name(m), "/bin/sh", ["-c", "OTEL_TRACES_EXPORTER=none exec " ++ Plan.sh_quote(Plan.bin() ++ "/registry")
          ++ " serve " ++ Plan.sh_quote(cfg)]}, Plan.registry_steps(rest)}}

# The cache VM: NAT only, its data disk holds the cached blobs.
def Plan.cache() -> +List<Step>:
  List.append(&2, Step, Plan.system(),
  List.append(&2, Step, [Modules{"/etc/vk8s/modules"}],
  List.append(&2, Step, [ Plan.bb(["hostname", "vk8s-cache"]),
      Plan.bb(["ip", "link", "set", "lo", "up"]),
      Plan.bb(["ip", "link", "set", "eth0", "up"]),
      Plan.bb(["ip", "addr", "add", "10.0.2.15/24", "dev", "eth0"]),
      Plan.bb(["ip", "route", "add", "default", "via", "10.0.2.2"]),
      Write{"/etc/resolv.conf", "nameserver 10.0.2.3\n"},
      Write{"/etc/hosts", "127.0.0.1 localhost vk8s-cache\n"} ],
  List.append(&2, Step, Plan.disks.v2(),
  List.append(&2, Step, [Mount{"9p", "share", Plan.host_dir(), "trans=virtio,version=9p2000.L"}],
  List.append(&2, Step, Plan.registry_steps(Plan.mirrors()),
    [ WaitTcp{"127.0.0.1", 15004, 30000},
      Plan.bb(["sh", "-c", "echo ok > " ++ Plan.host_dir() ++ "/ready"]),
      Log{"vk8s: image cache ready"} ]))))))

# Preserve relative links in the verified bundle on writable tmpfs.
def Plan.install_cni() -> Step:
  Plan.bb(["sh", "-c", "mkdir -p /opt/cni/bin /etc/cni/net.d /var/lib/cni /etc/kubernetes/manifests && if [ -f /var/lib/vcluster/bin/cni/vk8s-shared-v1 ]; then cp -a /var/lib/vcluster/bin/cni/bin/* /opt/cni/bin/; else cp /var/lib/vcluster/bin/cni/bin/* /opt/cni/bin/; fi"])

def Plan.runtime() -> +List<Step>:
  List.append(&2, Step, Plan.mirror_steps(Plan.mirrors()),
  [ Write{"/etc/containerd/config.toml", Plan.containerd_config.v2()},
    Write{"/etc/containerd/runsc.toml", Plan.runsc_toml()},
    Plan.install_cni(),
    Daemon{"containerd", Plan.bin() ++ "/containerd", ["--config", "/etc/containerd/config.toml"]},
    WaitFile{"/run/containerd/containerd.sock", 30000},
    Run{Plan.bin() ++ "/ctr", ["--address", "/run/containerd/containerd.sock", "-n", "k8s.io", "images", "import", Plan.bin() ++ "/pause-image.tar"]},
    # images preloaded on the assets disk (scripts/guest/images.sh): the
    # cluster's own add-ons start without a pull
    Plan.bb(["sh", "-c", "for f in " ++ Plan.bin() ++ "/images/*.tar; do [ -f \"$f\" ] || continue; " ++ Plan.bin()
      ++ "/ctr --address /run/containerd/containerd.sock -n k8s.io images import --platform linux/arm64 \"$f\" >/dev/null || exit 1; done"]) ])

# `ctr images import` with layer blobs discarded once unpacked:
# containerd v2.2.3 ctr needs --local for --discard-unpacked-layers.
def Plan.ctr_import.v2() -> String:
  "images import --local --discard-unpacked-layers"

# Plan.runtime's two imports, layer blobs discarded once unpacked.
def Plan.imports.v2() -> +List<Step>:
  [ Run{Plan.bin() ++ "/ctr", ["--address", "/run/containerd/containerd.sock", "-n", "k8s.io", "images", "import",
      "--local", "--discard-unpacked-layers", Plan.bin() ++ "/pause-image.tar"]},
    Plan.bb(["sh", "-c", "for f in " ++ Plan.bin() ++ "/images/*.tar; do [ -f \"$f\" ] || continue; " ++ Plan.bin()
      ++ "/ctr --address /run/containerd/containerd.sock -n k8s.io " ++ Plan.ctr_import.v2()
      ++ " --platform linux/arm64 \"$f\" >/dev/null || exit 1; done"]) ]

# Plan.runtime, its imports replaced by Plan.imports.v2.
def Plan.runtime.v2() -> +List<Step>:
  List.append(&2, Step, Plan.mirror_steps(Plan.mirrors()),
  List.append(&2, Step,
    [ Write{"/etc/containerd/config.toml", Plan.containerd_config.v2()},
      Write{"/etc/containerd/runsc.toml", Plan.runsc_toml()},
      Plan.install_cni(),
      Daemon{"containerd", Plan.bin() ++ "/containerd", ["--config", "/etc/containerd/config.toml"]},
      WaitFile{"/run/containerd/containerd.sock", 30000} ],
    Plan.imports.v2()))

# The platform of `ctr images import` on a guest of this arch (Go's
# GOARCH: linux/amd64 on amd64; linux/arm64 otherwise, also when the host
# names no arch, as arm64 hosts do not).
def Plan.platform.go(amd64: Bool) -> String:
  match amd64:
    case True{}:
      "linux/amd64"
    case False{}:
      "linux/arm64"

def Plan.platform(+arch: String) -> String:
  Plan.platform.go(String.eq(arch, "amd64"))

def Plan.arch_word.go(hit: Bool, +w: String) -> String:
  match hit:
    case True{}:
      "linux/amd64"
    case False{}:
      w

def Plan.arch_word(+w: String) -> String:
  Plan.arch_word.go(String.eq(w, "linux/arm64"), w)

def Plan.arch_words(ws: +List<String>) -> +List<String>:
  match ws:
    case Nil{}:
      Nil{}
    case Con{+w, rest}:
      Con{Plan.arch_word(w), Plan.arch_words(rest)}

# One argument on amd64: each space-separated word linux/arm64 (the
# import steps' --platform, Plan.runtime and Plan.image_load) becomes
# linux/amd64; the spaces stay as they were.
def Plan.arch_arg(+a: String) -> String:
  String.join(Plan.arch_words(String.split(a, ' ')), " ")

def Plan.arch_list(xs: +List<String>) -> +List<String>:
  match xs:
    case Nil{}:
      Nil{}
    case Con{+x, rest}:
      Con{Plan.arch_arg(x), Plan.arch_list(rest)}

def Plan.arch_args.go(amd64: Bool, args: +List<String>) -> +List<String>:
  match amd64:
    case True{}:
      Plan.arch_list(args)
    case False{}:
      args

# A Run's arguments as PID 1 runs them on a guest of this arch (VK8S_ARCH
# from the kernel command line, src/cli/cli.bend Cli.arch_flags): the
# image import platform becomes Plan.platform(arch). Unchanged on arm64.
def Plan.arch_args(+arch: String, args: +List<String>) -> +List<String>:
  Plan.arch_args.go(String.eq(arch, "amd64"), args)

def Plan.kubectl(args: +List<String>) -> Step:
  Run{Plan.bin() ++ "/kubectl", List.append(&2, String, ["--kubeconfig", Plan.p("super-admin.conf")], args)}

def Plan.sh_words(xs: +List<String>) -> String:
  match xs:
    case Nil{}:
      ""
    case Con{x, t}:
      " " ++ Plan.sh_quote(x) ++ Plan.sh_words(t)

# An idempotent `kubectl create`: rendered client-side and applied, so a
# reboot or a restore on an existing data disk finds it already there.
def Plan.kubectl_ensure(args: +List<String>) -> Step:
  +k = Plan.sh_quote(Plan.bin() ++ "/kubectl") ++ " --kubeconfig " ++ Plan.sh_quote(Plan.p("super-admin.conf"))
  Plan.bb(["sh", "-c", "set -o pipefail; " ++ k ++ Plan.sh_words(args) ++ " --dry-run=client -o yaml | " ++ k ++ " apply -f -"])

# What the join server may read: Secrets in kube-system, by name (a
# token's Secret name is known only per request, so no resourceNames).
def Plan.join_server_role() -> Step:
  Plan.kubectl_ensure(["create", "role", "vk8s:join-server", "--namespace=kube-system", "--verb=get", "--resource=secrets"])

def Plan.join_server_binding() -> Step:
  Plan.kubectl_ensure(["create", "rolebinding", "vk8s:join-server", "--namespace=kube-system", "--role=vk8s:join-server",
    "--user=" ++ Plan.join_server_user()])

def Plan.node(+c: Cfg) -> +List<Step>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      +kubeadm = Plan.bin() ++ "/kubeadm"
      +conf = Plan.data() ++ "/kubeadm.yaml"
      +admin = Plan.p("super-admin.conf")
      List.append(&2, Step, Plan.runtime.v2(),
      [ Write{Plan.data() ++ "/kubelet-config.yaml", Plan.kubelet_config(dom)},
        Run{kubeadm, ["init", "phase", "kubeconfig", "kubelet", "--config", conf, "--kubeconfig-dir", Plan.pki()]},
        # containerd keeps its state in memory; after a reboot or a restore the
        # kubelet starts afresh too, and re-creates the node's pods
        Plan.bb(["sh", "-c", "rm -rf " ++ Plan.data() ++ "/kubelet/*"]),
        Daemon{"kubelet", Plan.bin() ++ "/kubelet", Plan.kubelet_args.v2(Cfg{name, ip, svc, pod, dom, port, etcd})},
        # what joining nodes read (kubeadm-config, kubelet-config, cluster-info)
        # and the bootstrap-token RBAC, as vcluster private nodes expect
        Run{kubeadm, ["init", "phase", "upload-config", "all", "--config", conf, "--kubeconfig", admin]},
        Run{kubeadm, ["init", "phase", "bootstrap-token", "--config", conf, "--kubeconfig", admin]},
        Run{kubeadm, ["init", "phase", "addon", "kube-proxy", "--config", conf, "--kubeconfig", admin]},
        Plan.kubectl_ensure(["create", "clusterrolebinding", "kube-apiserver-kubelet-client",
          "--clusterrole=system:kubelet-api-admin", "--user=kube-apiserver-kubelet-client"]),
        Plan.kubectl_ensure(["create", "clusterrolebinding", "kubeadm:cluster-admins", "--clusterrole=cluster-admin",
          "--group=kubeadm:cluster-admins"]),
        Plan.kubectl_ensure(["create", "clusterrole", "vk8s:kube-proxy-nodes", "--verb=get,list,watch", "--resource=nodes"]),
        Plan.kubectl_ensure(["create", "clusterrolebinding", "vk8s:kube-proxy-nodes", "--clusterrole=vk8s:kube-proxy-nodes",
          "--serviceaccount=kube-system:kube-proxy"]),
        # the join server reads bootstrap token Secrets as its own user
        Plan.join_server_role(),
        Plan.join_server_binding(),
        Plan.kubectl(["apply", "-f", "/etc/vk8s/flannel.yaml"]),
        # vcluster's CoreDNS manifests, generated in Bend (src/guest/coredns.bend)
        Write{"/etc/vk8s/coredns.yaml", CD.Coredns.default_manifest()},
        Plan.kubectl(["apply", "-f", "/etc/vk8s/coredns.yaml"]),
        # the opt-in gVisor RuntimeClass (Plan.containerd_runsc)
        Write{Plan.runtimeclass_path(), Plan.runtimeclass_gvisor()},
        Plan.kubectl(["apply", "-f", Plan.runtimeclass_path()]),
        # the join material for worker VMs, on the host share
        Plan.bb(["sh", "-c", Plan.sh_quote(kubeadm) ++ " token create --ttl 1h --kubeconfig " ++ admin
          ++ " > " ++ Plan.host_dir() ++ "/join-token"]),
        Plan.bb(["sh", "-c", "K=" ++ Plan.host_dir() ++ "/discovery.conf; " ++ Plan.sh_quote(Plan.bin() ++ "/kubectl")
          ++ " config set-cluster kubernetes --server=https://" ++ ip ++ ":6443 --certificate-authority=" ++ Plan.p("ca.crt")
          ++ " --embed-certs --kubeconfig=$K >/dev/null && " ++ Plan.sh_quote(Plan.bin() ++ "/kubectl")
          ++ " config set-credentials default --kubeconfig=$K >/dev/null && " ++ Plan.sh_quote(Plan.bin() ++ "/kubectl")
          ++ " config set-context default --cluster=kubernetes --user=default --kubeconfig=$K >/dev/null && "
          ++ Plan.sh_quote(Plan.bin() ++ "/kubectl") ++ " config use-context default --kubeconfig=$K >/dev/null"]),
        Log{"vk8s: node started"} ])

def Plan.boot(+c: Cfg) -> +List<Step>:
  List.append(&2, Step, Plan.system(),
  List.append(&2, Step, [Modules{"/etc/vk8s/modules"}],
  List.append(&2, Step, Plan.sysctls(),
  List.append(&2, Step, Plan.network(c),
  List.append(&2, Step, Plan.disks.v2(),
  List.append(&2, Step, [Mount{"9p", "share", Plan.host_dir(), "trans=virtio,version=9p2000.L"}],
  List.append(&2, Step, Plan.pki_steps(c),
  List.append(&2, Step, Plan.control_plane(c),
  List.append(&2, Step, Plan.node(c), Plan.publish(c))))))))))

# --- The opt-in open-format snapshot (docs/ref/snapshot-decisions.md;
# command lines proven by tests/snapshot_store_spike.sh). Standalone only:
# classic mode has no open-format snapshot (Plan.request_mode; D4), and
# the restore boot exists for Plan.boot only.

# Files the host and the guest exchange on the share.
def Plan.snapshot_dir() -> String:
  Plan.host_dir() ++ "/snapshot"

def Plan.snapshot_export_dir() -> String:
  Plan.snapshot_dir() ++ "/export"

def Plan.snapshot_export_tmp() -> String:
  Plan.snapshot_dir() ++ "/export.tmp"

# The marker: when it exists at boot, the boot restores the store first.
def Plan.restore_marker() -> String:
  Plan.snapshot_dir() ++ "/restore"

# The etcd database to restore (an etcd archive's /vcluster/snapshot/db).
def Plan.restore_db() -> String:
  Plan.snapshot_dir() ++ "/db"

# The puts to apply to kine: two lines each, the key, then the value as a
# Go double-quoted string (strconv.Quote), which etcdctl txn unquotes.
def Plan.restore_puts() -> String:
  Plan.snapshot_dir() ++ "/puts"

def Plan.etcdctl() -> String:
  Plan.bin() ++ "/etcdctl"

# A shell function c: etcdctl on kine's unix socket (no TLS).
def Plan.kine_ctl() -> String:
  "c() { " ++ Plan.etcdctl() ++ " --endpoints " ++ Plan.kine_sock() ++ " \"$@\"; }; "

# The header revision of one line of etcdctl -w json output.
def Plan.json_revision() -> String:
  "sed -n 's/.*\"revision\":\\([0-9]*\\).*/\\1/p'"

# Embedded etcd: etcdctl snapshot save, with the etcd client pair the API
# server uses (Plan.etcd_client), into the export dir.
def Plan.etcd_snapshot_save() -> Step:
  Run{Plan.etcdctl(), [ "--endpoints", "https://127.0.0.1:2379",
    "--cacert", Plan.p("etcd/ca.crt"),
    "--cert", Plan.p("apiserver-etcd-client.crt"),
    "--key", Plan.p("apiserver-etcd-client.key"),
    "snapshot", "save", Plan.snapshot_export_tmp() ++ "/db" ]}

# kine: vcluster's writeKeyValueSnapshot. A count-only get pins the
# archive's revision (file revision); then listStream's pages of 1000:
# page 1 from "/" at the current revision, the next ones from the last
# key at page 1's revision (files page-N.json, raw -w json; the host
# drops the first key of every page after the first, since argv cannot
# carry vcluster's last-key-plus-NUL start). File pages: the page count.
def Plan.kine_dump_script() -> String:
  "set -e; d=" ++ Plan.snapshot_export_tmp() ++ "; " ++ Plan.kine_ctl()
  ++ "rv() { " ++ Plan.json_revision() ++ " \"$1\"; }; "
  ++ "c get / --prefix --count-only -w json > $d/count.json; rv $d/count.json > $d/revision; [ -s $d/revision ]; "
  ++ "n=1; c get / 0 --limit 1000 -w json > $d/page-1.json; r=$(rv $d/page-1.json); [ -n \"$r\" ]; "
  ++ "while grep -q '\"more\":true' $d/page-$n.json; do "
  ++ "k=$(grep -o '\"key\":\"[^\"]*\"' $d/page-$n.json | tail -n 1 | cut -d '\"' -f 4 | base64 -d); n=$((n+1)); "
  ++ "c get \"$k\" 0 --limit 1000 --rev \"$r\" -w json > $d/page-$n.json; done; echo $n > $d/pages"

def Plan.snapshot_dump(etcd: Bool) -> Step:
  match etcd:
    case True{}:
      Plan.etcd_snapshot_save()
    case False{}:
      Plan.bb(["sh", "-c", Plan.kine_dump_script()])

# The request snapshot-export: the store's dump in share/snapshot/export,
# written aside and renamed, so the host never reads half a dump. The
# cluster keeps running (D6).
# Superseded by snapshot-dump (D16): its kine script fails against
# etcdctl 3.5. It stays defined so its laws keep proving; the host
# sends snapshot-dump.
def Plan.snapshot_export(+c: Cfg) -> +List<Step>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      [ Plan.bb(["rm", "-rf", Plan.snapshot_export_dir(), Plan.snapshot_export_tmp()]),
        Plan.bb(["mkdir", "-p", Plan.snapshot_export_tmp()]),
        Plan.snapshot_dump(etcd),
        Plan.bb(["mv", Plan.snapshot_export_tmp(), Plan.snapshot_export_dir()]) ]

# The header revision of etcdctl -w fields output: the line
# "Revision" : N.
def Plan.fields_revision() -> String:
  "sed -n 's/^\"Revision\" : \\([0-9]*\\).*/\\1/p'"

# kine, v2 (D16): vcluster's currentRevision is a count-only get of "/"
# (the header's revision, no key data), and etcdctl 3.5 prints a
# count-only get only with -w fields. The pages are kine_dump_script's.
def Plan.kine_dump_script.v2() -> String:
  "set -e; d=" ++ Plan.snapshot_export_tmp() ++ "; " ++ Plan.kine_ctl()
  ++ "rv() { " ++ Plan.json_revision() ++ " \"$1\"; }; "
  ++ "c get / --prefix --count-only -w fields > $d/count.txt; " ++ Plan.fields_revision() ++ " $d/count.txt > $d/revision; [ -s $d/revision ]; "
  ++ "n=1; c get / 0 --limit 1000 -w json > $d/page-1.json; r=$(rv $d/page-1.json); [ -n \"$r\" ]; "
  ++ "while grep -q '\"more\":true' $d/page-$n.json; do "
  ++ "k=$(grep -o '\"key\":\"[^\"]*\"' $d/page-$n.json | tail -n 1 | cut -d '\"' -f 4 | base64 -d); n=$((n+1)); "
  ++ "c get \"$k\" 0 --limit 1000 --rev \"$r\" -w json > $d/page-$n.json; done; echo $n > $d/pages"

def Plan.snapshot_dump.v2(etcd: Bool) -> Step:
  match etcd:
    case True{}:
      Plan.etcd_snapshot_save()
    case False{}:
      Plan.bb(["sh", "-c", Plan.kine_dump_script.v2()])

# The request snapshot-dump: snapshot-export's steps with the v2 kine
# script (D16).
def Plan.snapshot_dump_steps(+c: Cfg) -> +List<Step>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      [ Plan.bb(["rm", "-rf", Plan.snapshot_export_dir(), Plan.snapshot_export_tmp()]),
        Plan.bb(["mkdir", "-p", Plan.snapshot_export_tmp()]),
        Plan.snapshot_dump.v2(etcd),
        Plan.bb(["mv", Plan.snapshot_export_tmp(), Plan.snapshot_export_dir()]) ]

# Embedded etcd restore (vcluster restoreclient.go: etcdutl's Restore with
# InitialClusterToken vcluster, RevisionBump 1000 for a new data dir,
# MarkCompacted), as the member that Plan.etcd_args starts. etcdutl makes
# the data dir and refuses one that exists.
def Plan.etcd_restore(+name: String) -> Step:
  Run{Plan.bin() ++ "/etcdutl", [ "snapshot", "restore", Plan.restore_db(),
    "--name", name, "--data-dir", Plan.data() ++ "/etcd",
    "--initial-cluster", name ++ "=https://127.0.0.1:2380",
    "--initial-cluster-token", "vcluster",
    "--initial-advertise-peer-urls", "https://127.0.0.1:2380",
    "--bump-revision", "1000", "--mark-compacted" ]}

# kine restore: vcluster's restoreKeyValueSnapshot into a new database.
# Each put is client.Create's txn (mod = 0, then put; kine accepts no
# other create shape) and must succeed; then a compaction at the last
# put's revision, when there was a put. A refused compaction does not
# stop the boot (the spike did not run it on kine).
def Plan.kine_puts_script() -> String:
  "set -e; " ++ Plan.kine_ctl() ++ "r=; while IFS= read -r k && IFS= read -r v; do "
  ++ "printf 'mod(\"%s\") = \"0\"\\n\\nput %s %s\\n\\n\\n' \"$k\" \"$k\" \"$v\" | c txn -w json > /tmp/vk8s-put.json; "
  ++ "grep -q '\"succeeded\":true' /tmp/vk8s-put.json || { echo \"vk8s: restore: create of $k failed\" >&2; cat /tmp/vk8s-put.json >&2; exit 1; }; "
  ++ "r=$(" ++ Plan.json_revision() ++ " /tmp/vk8s-put.json); done < " ++ Plan.restore_puts()
  ++ "; [ -z \"$r\" ] || c compaction \"$r\" || echo \"vk8s: restore: the store refused compaction at revision $r\""

# The store of a restore boot, then k8s (the API server on): etcd restores
# before etcd starts; kine takes the puts once it listens, before the API
# server starts. The marker and the input then leave the share, so a
# reboot boots normally.
def Plan.restore_store(etcd: Bool, +name: String, +k8s: +List<Step>) -> +List<Step>:
  match etcd:
    case True{}:
      List.append(&2, Step,
        [ Log{"vk8s: restoring etcd from the snapshot"},
          Plan.etcd_restore(name),
          Plan.bb(["rm", "-f", Plan.restore_marker(), Plan.restore_db()]) ],
        List.append(&2, Step, Plan.store(True{}, name), k8s))
    case False{}:
      List.append(&2, Step, Plan.store(False{}, name),
        List.append(&2, Step,
          [ Log{"vk8s: restoring kine from the snapshot"},
            Plan.bb(["sh", "-c", Plan.kine_puts_script()]),
            Plan.bb(["rm", "-f", Plan.restore_marker(), Plan.restore_puts()]) ],
          k8s))

def Plan.control_plane_restore(+c: Cfg) -> +List<Step>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      Plan.restore_store(etcd, name, Plan.control_plane.k8s(Cfg{name, ip, svc, pod, dom, port, etcd}))

# The boot; with restore (PID 1 found Plan.restore_marker), the store is
# restored from the share first (vcluster's --new-vcluster restore, D5).
def Plan.boot_restore(+c: Cfg, restore: Bool) -> +List<Step>:
  match restore:
    case False{}:
      Plan.boot(c)
    case True{}:
      List.append(&2, Step, Plan.system(),
      List.append(&2, Step, [Modules{"/etc/vk8s/modules"}],
      List.append(&2, Step, Plan.sysctls(),
      List.append(&2, Step, Plan.network(c),
      List.append(&2, Step, Plan.disks.v2(),
      List.append(&2, Step, [Mount{"9p", "share", Plan.host_dir(), "trans=virtio,version=9p2000.L"}],
      List.append(&2, Step, Plan.pki_steps(c),
      List.append(&2, Step, Plan.control_plane_restore(c),
      List.append(&2, Step, Plan.node(c), Plan.publish(c))))))))))

# etcd: vcluster's embedded etcd instead of kine on SQLite (the standalone
# default; vcluster's conformance configuration uses etcd).
# A classic-mode control plane: the host cluster's service CIDR, as
# vcluster gives its virtual API server (pkg/util/servicecidr).
def Plan.classic_cfg(+name: String, +port: U32, +etcd: Bool, +svc: String) -> Cfg:
  Cfg{name, "10.10.0.2", svc, "10.244.0.0/16", "cluster.local", port, etcd}

def Plan.default_cfg(+name: String, +port: U32, +etcd: Bool) -> Cfg:
  Cfg{name, "10.10.0.2", "10.96.0.0/12", "10.244.0.0/16", "cluster.local", port, etcd}

# The shell command that starts a daemon in its own session, its output
# appended to /var/log/<name>.log.
def Plan.path() -> String:
  "/var/lib/vcluster/bin:/var/lib/vcluster/bin/cni/bin:/usr/sbin:/usr/bin:/sbin:/bin"

def Plan.daemon_cmd(+name: String, prog: String, args: +List<String>) -> String:
  "PATH=" ++ Plan.path() ++ " setsid " ++ Plan.sh_quote(prog) ++ Plan.sh_words(args) ++ " >>" ++ Plan.host_dir() ++ "/logs/" ++ name ++ ".log 2>&1 </dev/null &"

# --- A worker VM (vcluster private node): the same image, joined with a
# kubeadm bootstrap token and the control plane's discovery kubeconfig,
# both from its host share.

type WCfg is Data:
  WCfg{name: String, ip: String, token: String}

def Plan.worker(+w: WCfg) -> +List<Step>:
  match w:
    case WCfg{+name, +ip, +token}:
      +kubeadm = Plan.bin() ++ "/kubeadm"
      List.append(&2, Step, Plan.system(),
      List.append(&2, Step, [Modules{"/etc/vk8s/modules"}],
      List.append(&2, Step, Plan.sysctls(),
      List.append(&2, Step, Plan.net(name, ip),
      List.append(&2, Step, Plan.disks.v2(),
      List.append(&2, Step, [Mount{"9p", "share", Plan.host_dir(), "trans=virtio,version=9p2000.L"},
        Plan.bb(["sh", "-c", "mkdir -p " ++ Plan.data() ++ "/kubelet /var/lib && ln -sfn " ++ Plan.data() ++ "/kubelet /var/lib/kubelet"])],
      List.append(&2, Step, Plan.runtime.v2(),
      # A worker always joins afresh (its kubelet state is wiped), and retries:
      # after a restart or a restore, kubeadm refuses while the old Node
      # object still reads Ready, until the node lifecycle controller's grace.
      [ Spawn{"kubeadm-join", "/bin/sh", ["-c", "rm -rf " ++ Plan.data() ++ "/kubelet/*; until " ++ Plan.sh_quote(kubeadm)
          ++ Plan.sh_words(["join", "--discovery-file", Plan.host_dir() ++ "/discovery.conf",
          "--tls-bootstrap-token", token, "--node-name", name,
          "--cri-socket", "unix:///run/containerd/containerd.sock", "--ignore-preflight-errors=all"])
          ++ "; do echo 'vk8s: join failed, retrying in 10s'; sleep 10; done"]},
        WaitFile{"/var/lib/kubelet/config.yaml", 120000},
        # the cluster CA where the cluster's kubelet-config names it
        Plan.bb(["sh", "-c", "mkdir -p " ++ Plan.pki() ++ " && sed -n 's/^ *certificate-authority-data: *//p' "
          ++ Plan.host_dir() ++ "/discovery.conf | base64 -d > " ++ Plan.p("ca.crt")]),
        Daemon{"kubelet", Plan.bin() ++ "/kubelet", List.append(&2, String, [
          Plan.flag("config", "/var/lib/kubelet/config.yaml"),
          Plan.flag("bootstrap-kubeconfig", "/etc/kubernetes/bootstrap-kubelet.conf"),
          Plan.flag("kubeconfig", "/etc/kubernetes/kubelet.conf"),
          Plan.flag("container-runtime-endpoint", "unix:///run/containerd/containerd.sock"),
          Plan.flag("hostname-override", name),
          Plan.flag("node-ip", ip) ], Plan.kubelet_idle())},
        WaitFile{"/etc/kubernetes/kubelet.conf", 180000},
        Plan.bb(["sh", "-c", "echo ok > " ++ Plan.host_dir() ++ "/joined"]),
        Log{"vk8s: node joined"} ])))))))

# Classic mode is a separate plan so the standalone contract stays fixed.
# The syncer needs TLS, so it runs Plan.guest_bin().

def Plan.syncer(c: Cfg, host_kubeconfig: String, host_namespace: String) -> Step:
  match c:
    case Cfg{name, ip, svc, pod, dom, port, etcd}:
      Daemon{"syncer", Plan.guest_bin(), ["syncer", "--host-kubeconfig", host_kubeconfig,
        "--host-namespace", host_namespace, "--name", name, "--service-cidr", svc]}

# Classic vcluster uses the host scheduler by default. It has no local
# kubelet, containerd, flannel, kube-proxy, or kube-scheduler.
def Plan.classic_control_plane.k8s(+c: Cfg) -> +List<Step>:
  [ Daemon{"kube-apiserver", Plan.bin() ++ "/kube-apiserver", Plan.apiserver_args(c)},
    WaitTcp{"127.0.0.1", 6443, 120000},
    Daemon{"kube-controller-manager", Plan.bin() ++ "/kube-controller-manager", Plan.controller_manager_args_classic(c)},
    Log{"vk8s: classic control plane up"} ]

def Plan.classic_control_plane(+c: Cfg) -> +List<Step>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      List.append(&2, Step, Plan.store(etcd, name), Plan.classic_control_plane.k8s(Cfg{name, ip, svc, pod, dom, port, etcd}))

# The kubeadm config with extra API server SANs after "certSANs:" (classic
# mode: the IP of the virtual cluster's host Service, as vcluster adds it).
def Plan.add_sans.lines(ss: +List<String>) -> String:
  match ss:
    case Nil{}:
      ""
    case Con{x, t}:
      "  - " ++ x ++ "\n" ++ Plan.add_sans.lines(t)

def Plan.add_sans.at(hit: Bool, +c: Char, +t: String, +ins: String, rest: String) -> String:
  match hit:
    case True{}:
      "certSANs:\n" ++ ins ++ String.drop(t, 9n)
    case False{}:
      SCon{c, rest}

def Plan.add_sans.in(text: String, +ins: String) -> String:
  match text:
    case SNil{}:
      SNil{}
    case SCon{+c, +t}:
      Plan.add_sans.at(String.starts_with(SCon{c, t}, "certSANs:\n"), c, t, ins, Plan.add_sans.in(t, ins))

def Plan.add_sans(+text: String, +sans: +List<String>) -> String:
  Plan.add_sans.in(text, Plan.add_sans.lines(sans))

def Plan.pki_steps_sans.go(ss: +List<Step>, +sans: +List<String>) -> +List<Step>:
  match ss:
    case Con{Write{+p, +t}, rest}:
      Con{Write{p, Plan.add_sans(t, sans)}, rest}
    case other:
      other

def Plan.pki_steps_sans(+c: Cfg, +sans: +List<String>) -> +List<Step>:
  Plan.pki_steps_sans.go(Plan.pki_steps(c), sans)

# --- Konnectivity (classic mode). The virtual API server runs in a VM, not
# in the host cluster, so its "cluster" egress (admission and conversion
# webhooks, aggregated APIs, the service and pod proxy, kubelets) cannot
# reach host Service and pod IPs. It goes through konnectivity instead (the
# upstream EgressSelectorConfiguration): konnectivity-server runs in the VM
# behind a socket, and its agent, a Deployment of the virtual kube-system
# that the syncer places on the host like any pod, dials it through the
# vcluster's host Service (port 8132) and makes the connections from inside
# the host network. Agents authenticate with a virtual service account
# token (audience system:konnectivity-server) that the server reviews; they
# trust the API server's serving certificate, which holds the host
# Service's IP.
def Plan.konnectivity_uds() -> String:
  "/run/konnectivity/server.sock"

def Plan.egress_config_path() -> String:
  Plan.data() ++ "/egress-selector.yaml"

def Plan.egress_config() -> String:
  "apiVersion: apiserver.k8s.io/v1beta1\nkind: EgressSelectorConfiguration\negressSelections:\n- name: cluster\n"
  ++ "  connection:\n    proxyProtocol: GRPC\n    transport:\n      uds:\n        udsName: " ++ Plan.konnectivity_uds() ++ "\n"

def Plan.konnectivity_args() -> +List<String>:
  [ "--uds-name=" ++ Plan.konnectivity_uds(), "--delete-existing-uds-file", "--mode=grpc", "--server-port=0",
    "--agent-port=8132", "--admin-bind-address=127.0.0.1", "--admin-port=8133",
    "--health-bind-address=127.0.0.1", "--health-port=8134",
    "--agent-namespace=kube-system", "--agent-service-account=konnectivity-agent",
    "--authentication-audience=system:konnectivity-server",
    "--kubeconfig=" ++ Plan.p("admin.conf"),
    "--cluster-cert=" ++ Plan.p("apiserver.crt"), "--cluster-key=" ++ Plan.p("apiserver.key"),
    "--server-count=1", "--keepalive-time=30s" ]

# kas-network-proxy v0.34.0, the release of the bundled konnectivity-server.
def Plan.konnectivity_agent_image() -> String:
  "registry.k8s.io/kas-network-proxy/proxy-agent:v0.34.0@sha256:8cc86d24691c4145d1c364eb0846e8865f98b5beab1e6e21b96ceb4dff6fce54"

# The agent's objects in the virtual cluster; host is the virtual cluster's host
# Service IP.
def Plan.konnectivity_agent_manifest(+host: String) -> String:
  "apiVersion: v1\nkind: ServiceAccount\nmetadata:\n  name: konnectivity-agent\n  namespace: kube-system\n---\n"
  ++ "apiVersion: apps/v1\nkind: Deployment\nmetadata:\n  name: konnectivity-agent\n  namespace: kube-system\n"
  ++ "  labels:\n    k8s-app: konnectivity-agent\nspec:\n  replicas: 1\n  selector:\n    matchLabels:\n      k8s-app: konnectivity-agent\n"
  ++ "  template:\n    metadata:\n      labels:\n        k8s-app: konnectivity-agent\n    spec:\n"
  ++ "      serviceAccountName: konnectivity-agent\n      tolerations:\n      - operator: Exists\n"
  ++ "      containers:\n      - name: konnectivity-agent\n        image: " ++ Plan.konnectivity_agent_image() ++ "\n"
  ++ "        command: [\"/proxy-agent\"]\n        args:\n        - --logtostderr=true\n"
  ++ "        - --ca-cert=/var/run/secrets/kubernetes.io/serviceaccount/ca.crt\n"
  ++ "        - --proxy-server-host=" ++ host ++ "\n        - --proxy-server-port=8132\n"
  ++ "        - --admin-server-port=8133\n        - --health-server-port=8134\n"
  ++ "        - --service-account-token-path=/var/run/secrets/tokens/konnectivity-agent-token\n"
  ++ "        livenessProbe:\n          httpGet:\n            port: 8134\n            path: /healthz\n          initialDelaySeconds: 15\n          timeoutSeconds: 15\n"
  ++ "        volumeMounts:\n        - name: konnectivity-agent-token\n          mountPath: /var/run/secrets/tokens\n"
  ++ "      volumes:\n      - name: konnectivity-agent-token\n        projected:\n          sources:\n"
  ++ "          - serviceAccountToken:\n              path: konnectivity-agent-token\n              audience: system:konnectivity-server\n"

# The classic control plane with konnectivity: the API server's egress goes
# through the server's socket.
def Plan.classic_control_plane_konn.k8s(+c: Cfg) -> +List<Step>:
  [ Write{Plan.egress_config_path(), Plan.egress_config()},
    Plan.bb(["mkdir", "-p", "/run/konnectivity"]),
    Daemon{"konnectivity-server", Plan.bin() ++ "/konnectivity-server", Plan.konnectivity_args()},
    Daemon{"kube-apiserver", Plan.bin() ++ "/kube-apiserver",
      List.append(&2, String, Plan.apiserver_args(c), [Plan.flag("egress-selector-config-file", Plan.egress_config_path())])},
    WaitTcp{"127.0.0.1", 6443, 120000},
    Daemon{"kube-controller-manager", Plan.bin() ++ "/kube-controller-manager", Plan.controller_manager_args_classic(c)},
    Log{"vk8s: classic control plane up"} ]

def Plan.classic_control_plane_konn(+c: Cfg) -> +List<Step>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      List.append(&2, Step, Plan.store(etcd, name), Plan.classic_control_plane_konn.k8s(Cfg{name, ip, svc, pod, dom, port, etcd}))

# The syncer with the fake kubelet's address for nodes: the host Service IP,
# which the agents reach (its kubelet port leads to the VM's :10250).
def Plan.syncer_kip(c: Cfg, host_kubeconfig: String, host_namespace: String, kip: String) -> Step:
  match c:
    case Cfg{name, ip, svc, pod, dom, port, etcd}:
      Daemon{"syncer", Plan.guest_bin(), ["syncer", "--host-kubeconfig", host_kubeconfig,
        "--host-namespace", host_namespace, "--name", name, "--service-cidr", svc, "--kubelet-ip", kip]}

def Plan.classic_x.body(+c: Cfg, +sans: +List<String>, +cp: +List<Step>, +tail: +List<Step>) -> +List<Step>:
  List.append(&2, Step, Plan.system(),
  List.append(&2, Step, [Modules{"/etc/vk8s/modules"}],
  List.append(&2, Step, Plan.sysctls(),
  List.append(&2, Step, Plan.network(c),
  List.append(&2, Step, Plan.disks.v2(),
  List.append(&2, Step, [Mount{"9p", "share", Plan.host_dir(), "trans=virtio,version=9p2000.L"}],
  List.append(&2, Step, Plan.pki_steps_sans(c, sans),
  List.append(&2, Step, cp,
  # admin.conf's user is in kubeadm:cluster-admins (kubeadm >= 1.29): the
  # syncer runs with it, so the group must be bound as the node plan binds it
  # vcluster's CoreDNS in the virtual cluster (src/guest/coredns.bend,
  # classic: no pinned clusterIP); the syncer copies it to the host
  List.append(&2, Step, [Plan.kubectl_ensure(["create", "clusterrolebinding", "kubeadm:cluster-admins", "--clusterrole=cluster-admin",
      "--group=kubeadm:cluster-admins"]),
    Write{"/etc/vk8s/coredns.yaml", CD.Coredns.classic_manifest()},
    Plan.kubectl(["apply", "-f", "/etc/vk8s/coredns.yaml"])],
  List.append(&2, Step, Plan.publish(c), tail))))))))))

# Classic mode. With the host Service's IP (the first SAN, from the host
# CLI): konnectivity, its agent and the syncer's kubelet address; without
# one (Plan.classic), none of them.
def Plan.first_or(+xs: +List<String>, +d: String) -> String:
  match xs:
    case Nil{}:
      d
    case Con{x, t}:
      x

def Plan.classic_x(+c: Cfg, host_kubeconfig: String, host_namespace: String, +sans: +List<String>) -> +List<Step>:
  match sans:
    case Nil{}:
      Plan.classic_x.body(c, [], Plan.classic_control_plane(c), [Plan.syncer(c, host_kubeconfig, host_namespace)])
    case Con{+ip, +rest}:
      Plan.classic_x.body(c, Con{ip, rest}, Plan.classic_control_plane_konn(c),
        [ Plan.syncer_kip(c, host_kubeconfig, host_namespace, ip),
          Write{"/etc/vk8s/konnectivity-agent.yaml", Plan.konnectivity_agent_manifest(Plan.first_or(rest, ip))},
          Plan.kubectl(["apply", "-f", "/etc/vk8s/konnectivity-agent.yaml"]) ])

def Plan.classic(+c: Cfg, host_kubeconfig: String, host_namespace: String) -> +List<Step>:
  Plan.classic_x(c, host_kubeconfig, host_namespace, [])

# --- Requests from the host (vk8s certs rotate|check): the host writes
# "ID ACTION" to share/requests/request; PID 1 runs the action's steps and
# answers "ID done" or "ID failed" in share/requests/response. Unknown
# actions have no steps (and fail).

def Plan.requests_dir() -> String:
  Plan.host_dir() ++ "/requests"

# kubeadm's certs commands look for kubeconfigs in /etc/kubernetes (they
# take no --kubeconfig-dir); vk8s keeps them with the PKI, as vcluster
# does. Links let kubeadm read and renew them in place.
def Plan.link_kubeconfigs() -> Step:
  Plan.bb(["sh", "-c", "mkdir -p /etc/kubernetes && for f in " ++ Plan.pki() ++ "/*.conf; do ln -sf \"$f\" /etc/kubernetes/; done"])

# The daemons that load the PKI at start (kube-apiserver reloads its
# serving and client CA files by itself, but restarts too).
def Plan.cp_daemons() -> +List<String>:
  ["kubelet", "kube-scheduler", "kube-controller-manager", "kube-apiserver", "etcd"]

# kubeadm certs renew all renews every certificate kubeadm made (and the
# client certificates in its kubeconfigs) with the CA kept; the supervisor
# restarts the control plane daemons it is told to stop, which then load
# them; the kubeconfig is published again for the host.
def Plan.certs_rotate(+c: Cfg) -> +List<Step>:
  List.append(&2, Step,
    [ Log{"vk8s: rotating certificates"},
      Plan.link_kubeconfigs(),
      Run{Plan.bin() ++ "/kubeadm", ["certs", "renew", "all", "--config", Plan.data() ++ "/kubeadm.yaml"]},
      Stop{Plan.cp_daemons()} ],
    Plan.publish(c))

def Plan.certs_check(+out: String) -> +List<Step>:
  [ Plan.link_kubeconfigs(),
    Plan.bb(["sh", "-c", Plan.sh_quote(Plan.bin() ++ "/kubeadm") ++ " certs check-expiration --config " ++ Plan.data() ++ "/kubeadm.yaml > " ++ Plan.sh_quote(out) ++ " 2>&1"]) ]

# vcluster certs rotate-ca (pkg/certs/rotate.go, withCA): back up the PKI
# to pki.bak/<time>, remove every file but the service account keys
# (sa.key, sa.pub: tokens stay valid), make the whole PKI anew, and restart
# the control plane on it. The steps that need the API run afterwards
# (Plan.certs_ca_finish), once the supervisor has restarted it. Publish
# the new CA first so the host can authenticate the restarted API.
def Plan.certs_rotate_ca(+c: Cfg) -> +List<Step>:
  +conf = Plan.data() ++ "/kubeadm.yaml"
  List.append(&2, Step,
    [ Log{"vk8s: rotating the certificate authority"},
      Plan.bb(["sh", "-c", "set -e; b=" ++ Plan.data() ++ "/pki.bak/$(date +%Y%m%d-%H%M%S); mkdir -p \"$b\"; cp -a " ++ Plan.pki() ++ "/. \"$b/\"; "
        ++ "find " ++ Plan.pki() ++ " -type f ! -name sa.key ! -name sa.pub -delete"]) ],
  List.append(&2, Step, Plan.pki_steps(c),
    List.append(&2, Step,
      [ Run{Plan.bin() ++ "/kubeadm", ["init", "phase", "kubeconfig", "kubelet", "--config", conf, "--kubeconfig-dir", Plan.pki()]},
        Stop{Plan.cp_daemons()} ],
      Plan.publish(c))))

# After rotate-ca, with the API back: the cluster-info CA joining nodes
# read, a fresh join token and discovery file, and the kubeconfig.
def Plan.certs_ca_finish(+c: Cfg) -> +List<Step>:
  match c:
    case Cfg{+name, +ip, +svc, +pod, +dom, +port, +etcd}:
      +kubeadm = Plan.bin() ++ "/kubeadm"
      +conf = Plan.data() ++ "/kubeadm.yaml"
      +admin = Plan.p("super-admin.conf")
      List.append(&2, Step,
        [ Run{kubeadm, ["init", "phase", "upload-config", "all", "--config", conf, "--kubeconfig", admin]},
          Run{kubeadm, ["init", "phase", "bootstrap-token", "--config", conf, "--kubeconfig", admin]},
          Plan.bb(["sh", "-c", Plan.sh_quote(kubeadm) ++ " token create --ttl 1h --kubeconfig " ++ admin ++ " > " ++ Plan.host_dir() ++ "/join-token"]),
          # in-cluster clients keep the CA they started with: restart the
          # add-ons (workloads that call the API need the same)
          Plan.kubectl(["-n", "kube-system", "rollout", "restart", "deployment/coredns", "daemonset/kube-proxy"]),
          Plan.kubectl(["-n", "kube-flannel", "rollout", "restart", "daemonset/kube-flannel-ds"]) ],
        Plan.publish(Cfg{name, ip, svc, pod, dom, port, etcd}))

def Plan.request.ca(rot: Bool, fin: Bool, +c: Cfg) -> +List<Step>:
  match rot fin:
    case True{} _:
      Plan.certs_rotate_ca(c)
    case False{} True{}:
      Plan.certs_ca_finish(c)
    case False{} False{}:
      Nil{}

def Plan.request.dump(dump: Bool, +action: String, +c: Cfg) -> +List<Step>:
  match dump:
    case True{}:
      Plan.snapshot_dump_steps(c)
    case False{}:
      Plan.request.ca(String.eq(action, "certs-rotate-ca"), String.eq(action, "certs-ca-finish"), c)

def Plan.request.snap(exp: Bool, +action: String, +c: Cfg) -> +List<Step>:
  match exp:
    case True{}:
      Plan.snapshot_export(c)
    case False{}:
      Plan.request.dump(String.eq(action, "snapshot-dump"), action, c)

def Plan.request.go(rot: Bool, chk: Bool, +action: String, +c: Cfg, +out: String) -> +List<Step>:
  match rot chk:
    case True{} _:
      Plan.certs_rotate(c)
    case False{} True{}:
      Plan.certs_check(out)
    case False{} False{}:
      Plan.request.snap(String.eq(action, "snapshot-export"), action, c)

def Plan.safe_chr(c: Char) -> Bool:
  match c:
    case Chr{+u}:
      (U32.is_ge(u, 97) && U32.is_le(u, 122)) || (U32.is_ge(u, 48) && U32.is_le(u, 57)) || U32.is_eq(u, 46) || U32.is_eq(u, 45)

def Plan.safe_all(s: String) -> Bool:
  match s:
    case SNil{}:
      True{}
    case SCon{c, t}:
      Bool.and(Plan.safe_chr(c), Plan.safe_all(t))

# A file name the host chose under share/images: [a-z0-9.-]+, not "." or "..".
def Plan.safe_name(+f: String) -> Bool:
  Bool.not(String.is_empty(f)) && Plan.safe_all(f) && Bool.not(String.starts_with(f, "."))

# vcluster node load-image --archive: import an image archive the host put
# on this VM's share (tar, or tar.gz), then remove it.
def Plan.image_load.go(ok: Bool, +f: String) -> +List<Step>:
  match ok:
    case True{}:
      +path = Plan.host_dir() ++ "/images/" ++ f
      [ Plan.bb(["sh", "-c", "set -o pipefail; case " ++ Plan.sh_quote(path) ++ " in *.gz) gunzip -c ;; *) cat ;; esac < " ++ Plan.sh_quote(path)
          ++ " | " ++ Plan.sh_quote(Plan.bin() ++ "/ctr") ++ " --address /run/containerd/containerd.sock -n k8s.io images import --platform linux/arm64 -; r=$?; rm -f "
          ++ Plan.sh_quote(path) ++ "; exit $r"]) ]
    case False{}:
      Nil{}

# Plan.image_load.go, layer blobs discarded once unpacked.
def Plan.image_load.go.v2(ok: Bool, +f: String) -> +List<Step>:
  match ok:
    case True{}:
      +path = Plan.host_dir() ++ "/images/" ++ f
      [ Plan.bb(["sh", "-c", "set -o pipefail; case " ++ Plan.sh_quote(path) ++ " in *.gz) gunzip -c ;; *) cat ;; esac < " ++ Plan.sh_quote(path)
          ++ " | " ++ Plan.sh_quote(Plan.bin() ++ "/ctr") ++ " --address /run/containerd/containerd.sock -n k8s.io " ++ Plan.ctr_import.v2()
          ++ " --platform linux/arm64 -; r=$?; rm -f " ++ Plan.sh_quote(path) ++ "; exit $r"]) ]
    case False{}:
      Nil{}

def Plan.request.more(load: Bool, +action: String, +c: Cfg, +out: String) -> +List<Step>:
  match load:
    case True{}:
      +f = String.drop(action, 11n)
      Plan.image_load.go.v2(Plan.safe_name(f), f)
    case False{}:
      Plan.request.go(String.eq(action, "certs-rotate"), String.eq(action, "certs-check"), action, c, out)

# sync: flush the page cache to the disks (vk8s snapshot sends it before
# it pauses the VMs and copies the data disk).
def Plan.request.sync(sync: Bool, +action: String, +c: Cfg, +out: String) -> +List<Step>:
  match sync:
    case True{}:
      [Plan.bb(["sync"])]
    case False{}:
      Plan.request.more(String.starts_with(action, "image-load:"), action, c, out)

# --- The image cache's upkeep (vk8s cache status|prune), served by the
# cache VM's PID 1 as host requests. There is no size cap (user decision
# 2026-11-17): the user prunes. distribution v3.1.2's proxy ttl (168h in
# Plan.registry_config) counts from when a blob or manifest was cached:
# registry/proxy/proxyblobstore.go ServeBlob and proxymanifeststore.go Get
# call scheduler.AddBlob/AddManifest only after a fetch from the upstream,
# and a pull served from the cache does not extend it.
def Plan.cache_root() -> String:
  Plan.data() ++ "/cache"

def Plan.mirror_known(ms: +List<Mirror>, +r: String) -> Bool:
  match ms:
    case Nil{}:
      False{}
    case Con{+m, rest}:
      String.eq(Plan.mirror_name(m), r) || Plan.mirror_known(rest, r)

def Plan.cache_names(ms: +List<Mirror>) -> +List<String>:
  match ms:
    case Nil{}:
      Nil{}
    case Con{+m, rest}:
      Con{Plan.mirror_name(m), Plan.cache_names(rest)}

# The registries the cache serves, by name, in port order.
def Plan.cache_registries() -> +List<String>:
  Plan.cache_names(Plan.mirrors())

def Plan.cache_dirs(rs: +List<String>) -> +List<String>:
  match rs:
    case Nil{}:
      Nil{}
    case Con{+r, t}:
      Con{Plan.cache_root() ++ "/" ++ r, Plan.cache_dirs(t)}

def Plan.cache_daemons(rs: +List<String>) -> +List<String>:
  match rs:
    case Nil{}:
      Nil{}
    case Con{+r, t}:
      Con{"registry-" ++ r, Plan.cache_daemons(t)}

# Where the cache VM writes each registry's size: on its share, so the
# host can still show the last sizes while the cache is stopped.
def Plan.cache_usage_file() -> String:
  Plan.host_dir() ++ "/usage"

# The request cache-usage: `du -sk` of each registry's storage, one
# "KiB<TAB>registry" line each (a shell only for the redirect).
def Plan.cache_usage() -> +List<Step>:
  [ Plan.bb(List.append(&2, String, ["mkdir", "-p"], Plan.cache_dirs(Plan.cache_registries()))),
    Plan.bb(["sh", "-c", "cd " ++ Plan.sh_quote(Plan.cache_root()) ++ " && du -sk" ++ Plan.sh_words(Plan.cache_registries())
      ++ " > " ++ Plan.sh_quote(Plan.cache_usage_file())]) ]

# Each registry's storage is renamed aside, then removed: a write of the
# stopping daemon lands in the renamed tree, not in the fresh one.
def Plan.cache_remove(rs: +List<String>) -> +List<Step>:
  match rs:
    case Nil{}:
      Nil{}
    case Con{+r, t}:
      +d = Plan.cache_root() ++ "/" ++ r
      +aside = d ++ ".pruning"
      Con{Plan.bb(["mkdir", "-p", d]),
        Con{Plan.bb(["rm", "-rf", aside]),
          Con{Plan.bb(["mv", d, aside]),
            Con{Plan.bb(["rm", "-rf", aside]), Plan.cache_remove(t)}}}}

# The request cache-prune:R1,R2: stop those registries (the supervisor
# starts them again 5 s after the request, with empty storage; meanwhile
# containerd falls back to the upstream), remove their storage, give the
# freed blocks back to the host now (fstrim, not the 10 min timer), and
# measure again.
def Plan.cache_prune.steps(+rs: +List<String>) -> +List<Step>:
  List.append(&2, Step, [Stop{Plan.cache_daemons(rs)}, Plan.bb(["sleep", "2"])],
  List.append(&2, Step, Plan.cache_remove(rs),
  List.append(&2, Step, [Plan.bb(["sync"]), Plan.bb(["fstrim", "-v", Plan.data()])], Plan.cache_usage())))

def Plan.cache_prune.known(rs: +List<String>) -> Bool:
  match rs:
    case Nil{}:
      True{}
    case Con{+r, t}:
      Plan.mirror_known(Plan.mirrors(), r) && Plan.cache_prune.known(t)

def Plan.cache_prune.of(ok: Bool, +rs: +List<String>) -> +List<Step>:
  match ok:
    case True{}:
      Plan.cache_prune.steps(rs)
    case False{}:
      Nil{}

# Only registries the cache serves; an unknown one has no steps (fails).
def Plan.cache_prune(+rs: +List<String>) -> +List<Step>:
  Plan.cache_prune.of(Bool.not(List.is_empty(&2, String, rs)) && Plan.cache_prune.known(rs), rs)

def Plan.request.cache(usage: Bool, prune: Bool, +action: String, +c: Cfg, +out: String) -> +List<Step>:
  match usage prune:
    case True{} _:
      Plan.cache_usage()
    case False{} True{}:
      Plan.cache_prune(String.split(String.drop(action, 12n), ','))
    case False{} False{}:
      Plan.request.sync(String.eq(action, "sync"), action, c, out)

# --- Sleep when idle (src/cli/idle.bend; docs/GOAL.md section 10). The
# host's idle proxy asks idle-sleep just before it pauses the nodes, and
# idle-wake (a container node, on the host's clock) or idle-wake-clock (a
# VM, whose clock may have stopped while paused) just after it resumes
# them. Asleep, the controllers are stopped (SIGSTOP), so kube-controller-
# manager never acts on a lease that went stale while the nodes were
# paused. On wake, a VM sets its clock from the RTC first (as
# Plan.clock_sync), then kube-controller-manager is killed; the supervisor
# starts it again 5 s later (Sup.restart_ms), and the new node lifecycle
# controller starts each node's grace period from the time it first sees
# it (vk8s design; upstream nodelifecycle "observed a new Node"), by
# which time the kubelet has renewed its lease. No pod is evicted for the
# time asleep.
def Plan.idle_daemon() -> String:
  "kube-controller-manager"

def Plan.idle_sleep() -> +List<Step>:
  [ Log{"vk8s: idle; the controllers stop until the cluster wakes"},
    Plan.bb(["killall", "-STOP", Plan.idle_daemon()]) ]

def Plan.idle_wake(clock: Bool) -> +List<Step>:
  match clock:
    case True{}:
      [ Log{"vk8s: awake; the clock is set and the controllers start again"},
        Plan.bb(["hwclock", "-s", "-u"]),
        Plan.bb(["killall", "-KILL", Plan.idle_daemon()]) ]
    case False{}:
      [ Log{"vk8s: awake; the controllers start again"},
        Plan.bb(["killall", "-KILL", Plan.idle_daemon()]) ]

def Plan.request.idle(sleep: Bool, wake: Bool, clock: Bool, +action: String, +c: Cfg, +out: String) -> +List<Step>:
  match sleep wake clock:
    case True{} _ _:
      Plan.idle_sleep()
    case False{} True{} _:
      Plan.idle_wake(False{})
    case False{} False{} True{}:
      Plan.idle_wake(True{})
    case False{} False{} False{}:
      Plan.request.cache(String.eq(action, "cache-usage"), String.starts_with(action, "cache-prune:"), action, c, out)

def Plan.request(+action: String, +c: Cfg, +out: String) -> +List<Step>:
  Plan.request.idle(String.eq(action, "idle-sleep"), String.eq(action, "idle-wake"), String.eq(action, "idle-wake-clock"), action, c, out)

def Plan.request_mode.go(snap: Bool, +action: String, +c: Cfg, +out: String) -> +List<Step>:
  match snap:
    case True{}:
      Nil{}
    case False{}:
      Plan.request(action, c, out)

# A request in either mode: classic mode refuses the open-format snapshot
# (docs/ref/snapshot-decisions.md D4), so its snapshot actions have no
# steps (and fail); standalone requests are Plan.request's.
def Plan.request_mode(classic: Bool, +action: String, +c: Cfg, +out: String) -> +List<Step>:
  match classic:
    case True{}:
      Plan.request_mode.go(String.starts_with(action, "snapshot-"), action, c, out)
    case False{}:
      Plan.request(action, c, out)

# --- The wake, v2 (docs/GOAL.md section 10: "Resume refreshes the node
# lease and status before controllers act"). Plan.idle_wake killed the
# stopped kube-controller-manager at once, so its successor could start
# (Sup.restart_ms) before every kubelet had renewed its lease after the
# pause. Now PID 1 first waits until every Lease in kube-node-lease has a
# renewTime at or after the wake (a VM sets its clock first, so the wake
# time and the kubelets' clocks agree), then kills it: the supervisor
# starts the new one only after this request, against fresh leases. The
# kubelet renews its lease every 10 s (a quarter of its 40 s
# nodeLeaseDurationSeconds, pkg/kubelet/apis/config/v1beta1/defaults.go),
# and a timer that fell due while the node was paused fires as soon as it
# resumes. The node status needs no wait: kube-controller-manager was
# stopped for the whole pause, so nothing changed the nodes' conditions,
# and its node lifecycle controller reads the lease as the heartbeat. The
# wait is up to 20 s times VK8S_WAIT_SCALE (the host waits 30 s for the
# answer) and never fails the request.
def Plan.node_leases_renewed.script() -> String:
  "k=" ++ Plan.sh_quote(Plan.bin() ++ "/kubectl") ++ "; a=" ++ Plan.sh_quote(Plan.p("super-admin.conf"))
    ++ "; w=${VK8S_WAIT_SCALE:-1}; case $w in *[!0-9]*) w=1;; esac; n=$((20 * w)); i=0; t=$(date -u +%Y-%m-%dT%H:%M:%S);"
    ++ " until $k --kubeconfig $a get leases -n kube-node-lease -o 'jsonpath={range .items[*]}{.spec.renewTime}{\"\\n\"}{end}' 2>/dev/null"
    ++ " | awk -v t=\"$t\" 'NF { n++; if ($1 < t) old = 1 } END { exit !(n > 0 && !old) }'; do"
    ++ " [ $i -ge $n ] && break; sleep 1; i=$((i + 1)); done; true"

def Plan.node_leases_renewed() -> Step:
  Plan.bb(["sh", "-c", Plan.node_leases_renewed.script()])

def Plan.idle_wake.v2(clock: Bool) -> +List<Step>:
  match clock:
    case True{}:
      [ Log{"vk8s: awake; the clock is set, and the controllers start again once the node leases are renewed"},
        Plan.bb(["hwclock", "-s", "-u"]),
        Plan.node_leases_renewed(),
        Plan.bb(["killall", "-KILL", Plan.idle_daemon()]) ]
    case False{}:
      [ Log{"vk8s: awake; the controllers start again once the node leases are renewed"},
        Plan.node_leases_renewed(),
        Plan.bb(["killall", "-KILL", Plan.idle_daemon()]) ]

def Plan.request.v2.go(wake: Bool, clock: Bool, +action: String, +c: Cfg, +out: String) -> +List<Step>:
  match wake clock:
    case True{} _:
      Plan.idle_wake.v2(False{})
    case False{} True{}:
      Plan.idle_wake.v2(True{})
    case False{} False{}:
      Plan.request(action, c, out)

# Plan.request with the v2 wake; every other request is Plan.request's.
def Plan.request.v2(+action: String, +c: Cfg, +out: String) -> +List<Step>:
  Plan.request.v2.go(String.eq(action, "idle-wake"), String.eq(action, "idle-wake-clock"), action, c, out)

def Plan.request_mode.v2.go(snap: Bool, +action: String, +c: Cfg, +out: String) -> +List<Step>:
  match snap:
    case True{}:
      Nil{}
    case False{}:
      Plan.request.v2(action, c, out)

# Plan.request_mode with Plan.request.v2: what PID 1 runs for a request.
def Plan.request_mode.v2(classic: Bool, +action: String, +c: Cfg, +out: String) -> +List<Step>:
  match classic:
    case True{}:
      Plan.request_mode.v2.go(String.starts_with(action, "snapshot-"), action, c, out)
    case False{}:
      Plan.request.v2(action, c, out)

# --- Automatic renewal (vcluster pkg/certs watcher.go): every 24 h, when a
# leaf certificate is within 90 days of expiry, rotate them all.

def Plan.cert_check_ms() -> Nat:
  86400000n

def Plan.cert_renew_days() -> U32:
  90

# The residual times of kubeadm's leaf certificate table, one per line
# (kubeadm certs check-expiration: "364d", "89d", "23h", "<invalid>").
def Plan.residuals_file() -> String:
  "/run/vk8s-cert-residuals"

def Plan.certs_residuals() -> Step:
  Plan.bb(["sh", "-c", Plan.sh_quote(Plan.bin() ++ "/kubeadm") ++ " certs check-expiration --config " ++ Plan.data()
    ++ "/kubeadm.yaml 2>/dev/null | awk 'NR == 1 { next } /^$/ { exit } /^CERTIFICATE AUTHORITY/ { exit } { for (i = 2; i <= NF; i++) if ($i ~ /^([0-9]+[ydhms]|<invalid>)$/) { print $i; break } }' > "
    ++ Plan.residuals_file()])

def Plan.residual_days.go(m: Maybe<&2, U32>) -> Bool:
  match m:
    case Some{+d}:
      U32.is_lt(d, Plan.cert_renew_days())
    case None{}:
      True{}

def Plan.residual_expiring.go(years: Bool, days: Bool, +r: String) -> Bool:
  match years days:
    case True{} _:
      False{}
    case False{} True{}:
      Plan.residual_days.go(U32.read(String.take(r, Nat.sub(String.length(r), 1n))))
    case False{} False{}:
      True{}

# One residual time: expiring when it is under 90 days (hours, minutes,
# seconds, or "<invalid>" for an expired certificate). Years never are.
def Plan.residual_expiring(+r: String) -> Bool:
  Plan.residual_expiring.go(String.ends_with(r, "y"), String.ends_with(r, "d"), r)

def Plan.certs_expiring(rs: List<&2, String>) -> Bool:
  match rs:
    case Nil{}:
      False{}
    case Con{+r, t}:
      Bool.or(Bool.and(Bool.not(String.is_empty(String.trim(r))), Plan.residual_expiring(String.trim(r))), Plan.certs_expiring(t))

# The daemons' logs live on the share, which has a quota (bend-vmm). PID 1
# trims them about once a minute: a log past 32 MiB keeps its last 8 MiB
# as NAME.log.1 and is truncated in place (daemons append with O_APPEND,
# so they keep writing at the new end).
def Plan.trim_logs() -> Step:
  Plan.bb(["sh", "-c", "for f in " ++ Plan.host_dir() ++ "/logs/*.log; do [ -f \"$f\" ] || continue; "
    ++ "[ $(wc -c < \"$f\") -gt 33554432 ] || continue; tail -c 8388608 \"$f\" > \"$f.1\" && : > \"$f\"; done; true"])

# The guest's clock stops while the Mac sleeps (the virtual timer does not
# count then), so a guest falls behind the host and TLS between clusters
# fails ("certificate is not yet valid"). bend-vmm's PL031 RTC reads the
# host's clock: PID 1 sets the system time from it every 10 ticks (10 s).
def Plan.clock_sync() -> Step:
  Plan.bb(["hwclock", "-s", "-u"])

def Plan.clock_every_ticks() -> U32:
  10

def Plan.trim_every_ticks() -> U32:
  60

# Disk give-back (docs/GOAL.md section 7). bend-vmm offers virtio-blk
# DISCARD on writable disks and punches holes in the raw image for every
# range the guest discards. The data disk (/dev/vdb at the data dir: etcd
# or kine, containerd's images and snapshots, the cache VM's registry
# blobs) is trimmed by a periodic fstrim from PID 1, not mounted with
# -o discard: online discard sends a discard with every delete, and
# containerd removes many small files while etcd and kine compact often,
# so each delete would wait on the host's hole punch. fstrim batches what
# was freed since the last run (ext4 skips block groups it trimmed and
# that freed nothing since), every 10 min; kubelet's image GC runs every
# 5 min, so a removed image goes back to the host within about 15 min.
# busybox has fstrim (Alpine busybox-static, CONFIG_FSTRIM=y). It runs in
# the background, so PID 1 keeps reaping and serving requests; -v writes
# what each run gave back to share/logs/fstrim.log. Every VM runs it: the
# control plane, workers and the image cache share PID 1's loop.
def Plan.fstrim() -> Step:
  Spawn{"fstrim", Plan.busybox(), ["fstrim", "-v", Plan.data()]}

# 600 ticks of 1 s: 10 min.
def Plan.fstrim_every_ticks() -> U32:
  600

# Give back startup writes and the ext4 journal once before the first
# ten-minute pass. Offset from the 30 s reclaim and 60 s log trim.
def Plan.fstrim_due(+tick: U32) -> Bool:
  U32.is_eq(tick, 95) || U32.is_eq((tick % Plan.fstrim_every_ticks() : U32), 0)
# --- Memory give-back (GOAL section 7; docs/ref/footprint-decisions.md M2).
# bend-vmm's virtio-balloon returns the pages the guest reports free
# (virtio_balloon is in the modules list), but the page cache counts as in
# use: after an image pull or a pod burst it holds hundreds of MiB that the
# host never gets back. So PID 1 reclaims page cache, only when the node
# is idle.
#
# Why memory.reclaim on the root cgroup: it reclaims a given amount the way
# kswapd does (coldest pages first), stops at it, and never OOM-kills;
# swappiness=0 limits it to page cache and slab. drop_caches cannot keep a
# floor of hot pages (the text of kubelet and containerd); vfs_cache_pressure
# acts only under memory pressure, which an idle guest does not have;
# memory.high is a limit that would throttle kubelet and containerd under
# load; page_reporting_order (default 2 MiB) chooses which free blocks are
# reported, not how much memory is free, so it stays at the default.
#
# Idle: less than 10% of all vCPU time busy since the last run, 30 s ago
# (/proc/stat; iowait counts as busy, so a pull blocked on disk is not
# idle) and not backing off after refaults (Plan.reclaim_state). Amount:
# Active(file) + Inactive(file) above a 64 MiB floor (the refault guard
# keeps a hot working set from being reclaimed again and again), and
# nothing when that is under 16 MiB. Errors (EAGAIN when less could be
# reclaimed) are ignored: the step always succeeds.
def Plan.reclaim_every_ticks() -> U32:
  30

def Plan.idle_busy_percent() -> U32:
  10

def Plan.cache_keep_kib() -> U32:
  65536

def Plan.reclaim_min_kib() -> U32:
  16384

# The last total and idle CPU counters, from one run to the next.
def Plan.cpu_state() -> String:
  "/run/vk8s-cpu"

# Refault guard: when the node re-read more than 2560 file pages (10 MiB)
# since the last run (workingset_refault_file), the cache it holds is in
# use, so reclaim backs off for 120 runs (1 h).
def Plan.reclaim_state() -> String:
  "/run/vk8s-reclaim"

def Plan.refault_max_pages() -> U32:
  2560

def Plan.reclaim_backoff_runs() -> U32:
  120

def Plan.idle_reclaim_script() -> String:
  +s = Plan.cpu_state()
  "set -- $(head -n 1 /proc/stat); t=$(($2+$3+$4+$5+$6+$7+$8+$9)); i=$5; { read pt pi < " ++ s
    ++ "; } 2>/dev/null || { pt=0; pi=0; }; echo \"$t $i\" > " ++ s
    ++ "; dt=$((t-pt)); b=$((dt-i+pi)); [ $pt -gt 0 ] && [ $dt -gt 0 ] && [ $((b*100)) -lt $((dt*" ++ U32.show(Plan.idle_busy_percent())
    ++ ")) ] || exit 0; r=$(awk '/^workingset_refault_file / { print $2 }' /proc/vmstat); { read pr pc < " ++ Plan.reclaim_state()
    ++ "; } 2>/dev/null || { pr=$r; pc=0; }; [ $((r-pr)) -gt " ++ U32.show(Plan.refault_max_pages())
    ++ " ] && pc=" ++ U32.show(Plan.reclaim_backoff_runs())
    ++ "; if [ $pc -gt 0 ]; then echo \"$r $((pc-1))\" > " ++ Plan.reclaim_state() ++ "; exit 0; fi; echo \"$r 0\" > " ++ Plan.reclaim_state()
    ++ "; k=$(awk '/^(Active|Inactive)\\(file\\):/ { s += $2 } END { print s - " ++ U32.show(Plan.cache_keep_kib())
    ++ " }' /proc/meminfo); [ \"$k\" -ge " ++ U32.show(Plan.reclaim_min_kib())
    ++ " ] || exit 0; { echo \"${k}K swappiness=0\" > /sys/fs/cgroup/memory.reclaim; } 2>/dev/null; true"

def Plan.idle_reclaim() -> Step:
  Plan.bb(["sh", "-c", Plan.idle_reclaim_script()])

# bend-vmm returns a ballooned or reported range only in whole 64 KiB
# blocks (16 guest pages), so on fragmented guest memory most freed pages
# stay charged to the host. Every 600 ticks (10 min), when the node was
# idle over that window (its own /proc/stat state, so the 30 s reclaim
# window is untouched), PID 1 compacts memory: free pages gather into
# whole blocks that free page reporting and the balloon can return.
def Plan.compact_every_ticks() -> U32:
  600

def Plan.compact_state() -> String:
  "/run/vk8s-cpu-compact"

def Plan.idle_compact_script() -> String:
  +s = Plan.compact_state()
  "set -- $(head -n 1 /proc/stat); t=$(($2+$3+$4+$5+$6+$7+$8+$9)); i=$5; { read pt pi < " ++ s
    ++ "; } 2>/dev/null || { pt=0; pi=0; }; echo \"$t $i\" > " ++ s
    ++ "; dt=$((t-pt)); b=$((dt-i+pi)); [ $pt -gt 0 ] && [ $dt -gt 0 ] && [ $((b*100)) -lt $((dt*" ++ U32.show(Plan.idle_busy_percent())
    ++ ")) ] || exit 0; { echo 1 > /proc/sys/vm/compact_memory; } 2>/dev/null; true"

def Plan.idle_compact() -> Step:
  Plan.bb(["sh", "-c", Plan.idle_compact_script()])

# --- PID 1's chores, v2 (docs/ref/review-direct-commits-main.md F1-F3,
# F9, F11). The decisions of Plan.idle_reclaim and Plan.idle_compact move
# out of their sh -c scripts into the pure defs below. PID 1 reads
# /proc/stat, /proc/vmstat and /proc/meminfo through Bend's file effects
# and keeps the state from one run to the next in its own memory (no
# /run files that a pod with a hostPath mount could corrupt). The kernel
# writes (memory.reclaim, compact_memory) go to PID 1's background chore
# worker, one at a time, so the supervise loop never waits on them. The
# two scripts and their laws stay as written; PID 1 no longer runs them.

# PID 1's tick: each supervise round sleeps this long (ms). Every
# *_every_ticks count is in these ticks (law plan.tick_periods).
def Plan.tick_ms() -> U32:
  1000

# The tick inside its period at which each memory chore is due. fstrim,
# log trim and the clock fall on tick 0 of their periods; reclaim falls
# on tick 15 of every 30 and compaction on tick 300 of every 600, so
# neither shares a tick with fstrim or with the other. PID 1 counts
# ticks from 1, so the first compaction comes 5 min after boot (was 20).
def Plan.reclaim_offset() -> U32:
  15

def Plan.compact_offset() -> U32:
  300

def Plan.reclaim_due(+tick: U32) -> Bool:
  U32.is_eq((tick % Plan.reclaim_every_ticks() : U32), Plan.reclaim_offset())

def Plan.compact_due(+tick: U32) -> Bool:
  U32.is_eq((tick % Plan.compact_every_ticks() : U32), Plan.compact_offset())

# A line's words: split on spaces, empty ones dropped.
def Plan.words.keep(empty: Bool, +w: String, rest: List<&2, String>) -> List<&2, String>:
  match empty:
    case True{}:
      rest
    case False{}:
      Con{w, rest}

def Plan.words.go(ws: List<&2, String>) -> List<&2, String>:
  match ws:
    case Nil{}:
      Nil{}
    case Con{+w, t}:
      Plan.words.keep(String.is_empty(w), w, Plan.words.go(t))

def Plan.words(s: String) -> List<&2, String>:
  Plan.words.go(String.split(s, ' '))

# The word at index n ("" past the end).
def Plan.nth(ws: List<&2, String>, n: Nat) -> String:
  match ws n:
    case Nil{} 0n:
      ""
    case Nil{} 1n+p:
      ""
    case Con{w, t} 0n:
      w
    case Con{w, t} 1n+p:
      Plan.nth(t, p)

def Plan.madd(a: Maybe<&2, U32>, b: Maybe<&2, U32>) -> Maybe<&2, U32>:
  match a b:
    case Some{x} Some{y}:
      Some{U32.add(x, y)}
    case _ _:
      None{}

# The sum of the first n words as numbers; None when one is missing or
# is not a number.
def Plan.sum_words(ws: List<&2, String>, n: Nat) -> Maybe<&2, U32>:
  match ws n:
    case Nil{} 0n:
      Some{0}
    case Nil{} 1n+p:
      None{}
    case Con{w, t} 0n:
      Some{0}
    case Con{w, t} 1n+p:
      Plan.madd(U32.read(w), Plan.sum_words(t, p))

# CPU time from /proc/stat's first line, in USER_HZ over every vCPU: the
# total of its first 8 fields (user, nice, system, idle, iowait, irq,
# softirq, steal; the scripts' $2..$9) and idle (the 4th). iowait counts
# as busy, so a pull blocked on disk is not idle. `seen` is False when
# the line does not parse.
type Gauge is Data:
  Gauge{seen: Bool, total: U32, idle: U32}

def Plan.gauge.none() -> Gauge:
  Gauge{False{}, 0, 0}

def Plan.gauge.of(total: Maybe<&2, U32>, idle: Maybe<&2, U32>) -> Gauge:
  match total idle:
    case Some{t} Some{i}:
      Gauge{True{}, t, i}
    case _ _:
      Plan.gauge.none()

def Plan.gauge.cpu(cpu: Bool, +fs: List<&2, String>) -> Gauge:
  match cpu:
    case True{}:
      Plan.gauge.of(Plan.sum_words(fs, 8n), U32.read(Plan.nth(fs, 3n)))
    case False{}:
      Plan.gauge.none()

def Plan.gauge.line(ws: List<&2, String>) -> Gauge:
  match ws:
    case Nil{}:
      Plan.gauge.none()
    case Con{+w, t}:
      Plan.gauge.cpu(String.eq(w, "cpu"), t)

def Plan.first_line(ls: List<&2, String>) -> String:
  match ls:
    case Nil{}:
      ""
    case Con{l, t}:
      l

def Plan.gauge(stat: String) -> Gauge:
  Plan.gauge.line(Plan.words(Plan.first_line(String.lines(stat))))

# Idle between two samples: both seen, time passed, and less than
# Plan.idle_busy_percent of it busy. The counters are U32 and the
# differences wrap, so a counter past 2^32 still gives the right window.
def Plan.idle.calc(seen: Bool, +dt: U32, +di: U32) -> Bool:
  seen && U32.is_gt(dt, 0) && U32.is_lt(U32.mul(U32.sub(dt, di), 100), U32.mul(dt, Plan.idle_busy_percent()))

def Plan.idle_between(prev: Gauge, now: Gauge) -> Bool:
  match prev now:
    case Gauge{ps, pt, pi} Gauge{ns, nt, ni}:
      Plan.idle.calc(ps && ns, U32.sub(nt, pt), U32.sub(ni, pi))

# The number after `key` on the first line whose first word is key
# (/proc/vmstat "workingset_refault_file 123", /proc/meminfo
# "Active(file):   456 kB"); None when no line has it or it is not a
# number.
# Stop at the first matching key even if its value is malformed.
# Passing the rest of the scan as an argument would evaluate it eagerly.
def Plan.stat_value.scan(ls: List<&2, String>, +key: String, hit: Bool, ws: List<&2, String>) -> Maybe<&2, U32>:
  match ls hit:
    case _ True{}:
      U32.read(Plan.nth(ws, 1n))
    case Nil{} False{}:
      None{}
    case Con{l, t} False{}:
      +next = Plan.words(l)
      Plan.stat_value.scan(t, key, String.eq(Plan.nth(next, 0n), key), next)

def Plan.stat_value.go(ls: List<&2, String>, +key: String) -> Maybe<&2, U32>:
  Plan.stat_value.scan(ls, key, False{}, [])

def Plan.stat_value(text: String, +key: String) -> Maybe<&2, U32>:
  Plan.stat_value.go(String.lines(text), key)

# File pages re-read after eviction (/proc/vmstat).
def Plan.refaults(vmstat: String) -> Maybe<&2, U32>:
  Plan.stat_value(vmstat, "workingset_refault_file")

# The page cache, Active(file) + Inactive(file), in KiB (/proc/meminfo).
def Plan.file_kib(+meminfo: String) -> Maybe<&2, U32>:
  +ls = String.lines(meminfo)
  Plan.madd(Plan.stat_value.go(ls, "Active(file):"), Plan.stat_value.go(ls, "Inactive(file):"))

# What a chore asks PID 1 to do: nothing, print a note on the console,
# or write text to a kernel file in the background (the chore worker).
type Chore is Data:
  Rest{}
  Note{text: String}
  Poke{path: String, text: String}

# The refault guard between reclaim runs: the CPU counters of the last
# run, the refault counter of the last run (seen: one was read), the
# runs of back-off left, and whether the note about a missing counter
# was given.
type Guard is Data:
  Guard{cpu: Gauge, seen: Bool, refaults: U32, backoff: U32, blind: Bool}

def Plan.guard.init() -> Guard:
  Guard{Plan.gauge.none(), False{}, 0, 0, False{}}

# One reclaim run: the guard for the next run, and the chore.
type Turn is Data:
  Turn{guard: Guard, chore: Chore}

def Plan.reclaim_path() -> String:
  "/sys/fs/cgroup/memory.reclaim"

def Plan.reclaim.amount.go(enough: Bool, +k: U32) -> Chore:
  match enough:
    case True{}:
      Poke{Plan.reclaim_path(), U32.show(U32.sub(k, Plan.cache_keep_kib())) ++ "K swappiness=0"}
    case False{}:
      Rest{}

# Active(file) + Inactive(file) above the 64 MiB floor, when that is at
# least 16 MiB; nothing when /proc/meminfo did not say.
def Plan.reclaim.amount(file: Maybe<&2, U32>) -> Chore:
  match file:
    case None{}:
      Rest{}
    case Some{+k}:
      Plan.reclaim.amount.go(U32.is_ge(k, U32.add(Plan.cache_keep_kib(), Plan.reclaim_min_kib())), k)

def Plan.backoff.dec(zero: Bool, +b: U32) -> U32:
  match zero:
    case True{}:
      0
    case False{}:
      U32.sub(b, 1)

# A run that saw more than Plan.refault_max_pages since the last run
# starts Plan.reclaim_backoff_runs runs of back-off; every other run,
# idle or busy, takes one off.
def Plan.backoff.next(spike: Bool, +b: U32) -> U32:
  match spike:
    case True{}:
      Plan.reclaim_backoff_runs()
    case False{}:
      Plan.backoff.dec(U32.is_zero(b), b)

def Plan.reclaim.spike(seen: Bool, +prev: U32, +r: U32) -> Bool:
  seen && U32.is_gt(U32.sub(r, prev), Plan.refault_max_pages())

def Plan.reclaim_blind_note() -> String:
  "idle reclaim is off: /proc/vmstat has no workingset_refault_file, so the refault guard cannot work"

def Plan.reclaim.blind(warned: Bool) -> Chore:
  match warned:
    case True{}:
      Rest{}
    case False{}:
      Note{Plan.reclaim_blind_note()}

# The cache size affects only an eligible turn. Advance the guard
# first so PID 1 can omit /proc/meminfo during busy windows and backoff.
type Reclaim is Data:
  Decided{turn: Turn}
  MeasureCache{next: Guard}

def Plan.reclaim.need(go: Bool, next: Guard) -> Reclaim:
  match go:
    case True{}:
      MeasureCache{next}
    case False{}:
      Decided{Turn{next, Rest{}}}

def Plan.reclaim.with(rf: Maybe<&2, U32>, +idle: Bool, +now: Gauge, +seen: Bool, +prev: U32, +b: U32, +blind: Bool) -> Reclaim:
  match rf:
    case None{}:
      Decided{Turn{Guard{now, False{}, 0, b, True{}}, Plan.reclaim.blind(blind)}}
    case Some{+r}:
      +b2 = Plan.backoff.next(Plan.reclaim.spike(seen, prev, r), b)
      Plan.reclaim.need(idle && seen && U32.is_zero(b2), Guard{now, True{}, r, b2, False{}})

def Plan.reclaim.prepare(g: Guard, +now: Gauge, rf: Maybe<&2, U32>) -> Reclaim:
  match g:
    case Guard{cpu, seen, prev, b, blind}:
      Plan.reclaim.with(rf, Plan.idle_between(cpu, now), now, seen, prev, b, blind)

def Plan.reclaim.finish(r: Reclaim, file: Maybe<&2, U32>) -> Turn:
  match r:
    case Decided{turn}:
      turn
    case MeasureCache{next}:
      Turn{next, Plan.reclaim.amount(file)}

# One reclaim run (every Plan.reclaim_every_ticks ticks, idle or not).
# The refault baseline moves and the back-off counts down on every run,
# so refaults of a busy window are not charged to the next idle run
# (review F1). Reclaim only when the window was idle, a refault baseline
# exists, and no back-off is left. Without the refault counter (an
# older kernel, or a garbled /proc/vmstat) nothing is reclaimed and PID 1
# says so once (review F2).
def Plan.reclaim_turn(g: Guard, +now: Gauge, rf: Maybe<&2, U32>, file: Maybe<&2, U32>) -> Turn:
  Plan.reclaim.finish(Plan.reclaim.prepare(g, now, rf), file)

def Plan.reclaim.sample(g: Guard, stat: String, vmstat: String) -> Reclaim:
  Plan.reclaim.prepare(g, Plan.gauge(stat), Plan.refaults(vmstat))

def Plan.reclaim.measured(r: Reclaim, meminfo: String) -> Turn:
  match r:
    case Decided{turn}:
      turn
    case MeasureCache{next}:
      Plan.reclaim.finish(MeasureCache{next}, Plan.file_kib(meminfo))

# The same, from the texts of /proc/stat, /proc/vmstat and /proc/meminfo.
def Plan.reclaim_step(g: Guard, stat: String, vmstat: String, meminfo: String) -> Turn:
  Plan.reclaim.measured(Plan.reclaim.sample(g, stat, vmstat), meminfo)

def Plan.compact_path() -> String:
  "/proc/sys/vm/compact_memory"

def Plan.compact.act(idle: Bool) -> Chore:
  match idle:
    case True{}:
      Poke{Plan.compact_path(), "1"}
    case False{}:
      Rest{}

# One compaction run: compact when the window since the last run (or
# since boot, for the first) was idle. PID 1 keeps `now` for the next.
def Plan.compact_turn(prev: Gauge, now: Gauge) -> Chore:
  Plan.compact.act(Plan.idle_between(prev, now))

# The balloon can report a buddy block at order 2 or above. Count
# pages in the two smaller orders across zones, saturating before
# arithmetic. The floor is 4 MiB on the stock 4 KiB kernel.
# Missing or malformed counters retain the existing pass.
def Plan.compact.floor() -> U32:
  1024

def Plan.compact.pages(a: Maybe<&2, U32>, b: Maybe<&2, U32>, rest: U32) -> U32:
  match a b:
    case Some{x} Some{y}:
      +cap = Plan.compact.floor()
      U32.min(cap, U32.add(rest, U32.add(U32.min(cap, x), U32.mul(2, U32.min(cap, y)))))
    case _ _:
      Plan.compact.floor()

def Plan.compact.zone(+ws: List<&2, String>, rest: U32) -> U32:
  valid = String.eq(Plan.nth(ws, 0n), "Node") && String.eq(Plan.nth(ws, 2n), "zone")
  a b = U32.read(Plan.nth(ws, 4n)) U32.read(Plan.nth(ws, 5n))
  Bool.pick(U32, valid && Bool.not(String.is_empty(Plan.nth(ws, 6n))), Plan.compact.pages(a, b, rest), Plan.compact.floor())

def Plan.compact.zones(lines: List<&2, String>) -> U32:
  match lines:
    case Nil{}:
      0
    case Con{line, more}:
      Plan.compact.zone(Plan.words(line), Plan.compact.zones(more))

def Plan.compact.fragmented(+buddy: String, order: String) -> Bool:
  Bool.not(String.eq(String.trim(order), "2"))
    || U32.is_ge(U32.from_nat(String.length(buddy)), 4096)
    || Bool.not(String.ends_with(buddy, "\n"))
    || String.is_empty(String.trim(buddy))
    || U32.is_ge(Plan.compact.zones(String.lines(String.trim(buddy))), Plan.compact.floor())

# PID 1's memory chore state: the reclaim guard and the compaction
# window's start. The compaction window starts at boot (stat: /proc/stat
# then), so the first compaction has a full window at its first run.
type Mem is Data:
  Mem{guard: Guard, compact: Gauge}

def Plan.mem_init(stat: String) -> Mem:
  Mem{Plan.guard.init(), Plan.gauge(stat)}

# --- The shared read-only layer store (docs/GOAL.md section 10, shared
# image layers). The host shares its store (~/.vk8s/layers, bend-vmm
# --share with tag=layers,meta,ro) into VM nodes and says so on the
# kernel command line (VK8S_LAYERS=1, Plan.layers_on). Such a node
# mounts it at /mnt/layers and runs the Bend proxy snapshotter
# (host/snapshotter.bend: containerd's snapshots API over gRPC on a Unix
# socket) before containerd, whose config names it as proxy plugin
# "bend" and as the CRI's snapshotter. A layer the store holds is a
# lower directory under /mnt/layers; any other layer containerd unpacks
# onto the node disk, as with overlayfs. Without the share (container
# mode, native nodes, the gVisor harness, VMs started without the flag)
# the plan stays as it is: overlayfs.

def Plan.layers_dir() -> String:
  "/mnt/layers"

# The 9p mount of the store (its tag "layers").
def Plan.layers_mount() -> Step:
  Mount{"9p", "layers", Plan.layers_dir(), "trans=virtio,version=9p2000.L,msize=524288"}

def Plan.snapshotter_name() -> String:
  "bend"

def Plan.snapshotter_sock() -> String:
  "/run/vk8s/snapshotter.sock"

# The snapshotter's root on the node disk, where the CRI looks for a
# snapshotter's image file system (<containerd root>/
# io.containerd.snapshotter.v1.<name>).
def Plan.snapshotter_root() -> String:
  Plan.data() ++ "/containerd/io.containerd.snapshotter.v1." ++ Plan.snapshotter_name()

# The layers this node holds, on its share for the host's store
# (src/layers/pb.bend Spb.held).
def Plan.layers_held() -> String:
  Plan.host_dir() ++ "/layers.held"

# The snapshotter daemon: `vk8s-guest snapshotter SOCKET ROOT HELD`.
def Plan.snapshotter() -> Step:
  Daemon{"snapshotter", Plan.guest_bin(), ["snapshotter", Plan.snapshotter_sock(), Plan.snapshotter_root(), Plan.layers_held()]}

# containerd's proxy plugin (docs/PLUGINS.md, "Proxy Plugins").
def Plan.proxy_plugins() -> String:
  "[proxy_plugins]\n  [proxy_plugins.bend]\n    type = \"snapshot\"\n    address = \"" ++ Plan.snapshotter_sock() ++ "\"\n"

def Plan.snapshotter_word.at(hit: Bool, +c: Char, +t: String, rest: String) -> String:
  match hit:
    case True{}:
      "snapshotter = \"bend\"" ++ String.drop(t, 24n)
    case False{}:
      SCon{c, rest}

# A config with its (first) `snapshotter = "overlayfs"` as
# `snapshotter = "bend"`.
def Plan.snapshotter_word(text: String) -> String:
  match text:
    case SNil{}:
      SNil{}
    case SCon{+c, +t}:
      Plan.snapshotter_word.at(String.starts_with(SCon{c, t}, "snapshotter = \"overlayfs\""), c, t, Plan.snapshotter_word(t))

# A containerd config with the CRI on the Bend snapshotter, and the
# proxy plugin at its end.
def Plan.containerd_layers(text: String) -> String:
  Plan.snapshotter_word(text) ++ Plan.proxy_plugins()

def Plan.containerd_config_path() -> String:
  "/etc/containerd/config.toml"

# The steps that replace the write of containerd's config: the store's
# mount, the snapshotter and its socket, then the config.
def Plan.layers_steps(+text: String) -> +List<Step>:
  [ Plan.layers_mount(),
    Plan.bb(["mkdir", "-p", "/run/vk8s", Plan.snapshotter_root()]),
    Plan.snapshotter(),
    WaitFile{Plan.snapshotter_sock(), 30000},
    Write{Plan.containerd_config_path(), Plan.containerd_layers(text)} ]

def Plan.is_containerd_config(st: Step) -> Bool:
  match st:
    case Write{p, t}:
      String.eq(p, Plan.containerd_config_path())
    case _:
      False{}

def Plan.write_text(st: Step) -> String:
  match st:
    case Write{p, t}:
      t
    case _:
      ""

def Plan.with_layers.swap(hit: Bool, +st: Step, +rest: +List<Step>) -> +List<Step>:
  match hit:
    case True{}:
      List.append(&2, Step, Plan.layers_steps(Plan.write_text(st)), rest)
    case False{}:
      Con{st, rest}

def Plan.with_layers.go(steps: +List<Step>) -> +List<Step>:
  match steps:
    case Nil{}:
      Nil{}
    case Con{+st, rest}:
      Plan.with_layers.swap(Plan.is_containerd_config(st), st, Plan.with_layers.go(rest))

# A boot plan on the shared layer store (on), or as it is (off).
def Plan.with_layers(on: Bool, steps: +List<Step>) -> +List<Step>:
  match on:
    case True{}:
      Plan.with_layers.go(steps)
    case False{}:
      steps

# Whether a boot uses the store: a VM (not container mode) whose kernel
# command line says VK8S_LAYERS=1, in a role with a containerd (not the
# image cache or the node host).
def Plan.layers_on(container: Bool, +role: String, +word: String) -> Bool:
  Bool.not(container) && String.eq(word, "1") && Bool.not(String.eq(role, "cache")) && Bool.not(String.eq(role, "node-host"))

# PID 1's environment on the store: ctr's default snapshotter (its
# --snapshotter flag reads CONTAINERD_SNAPSHOTTER), so the plan's image
# imports unpack for the CRI's snapshotter.
def Plan.layers_env_name() -> String:
  "CONTAINERD_SNAPSHOTTER"

# --- An rshared / on VM nodes (docs/GOAL.md section 4, agent-substrate):
# kind's node entrypoint runs `mount --make-rshared /`, and so does vk8s's
# container mode (Container.system); a VM node's / was private, so runc
# refused a pod volume with mountPropagation HostToContainer or
# Bidirectional ("is mounted on "/" but it is not a shared or slave
# mount"; agent-substrate's atelet, /var/lib/ate). The step goes right
# after the cgroup2 mount of Plan.system.
def Plan.rshared_step() -> Step:
  Plan.bb(["mount", "--make-rshared", "/"])

def Plan.is_cgroup2_mount(st: Step) -> Bool:
  match st:
    case Mount{t, s, d, o}:
      String.eq(t, "cgroup2")
    case _:
      False{}

def Plan.with_rshared.put(hit: Bool, +st: Step, +rest: +List<Step>) -> +List<Step>:
  match hit:
    case True{}:
      Con{st, Con{Plan.rshared_step(), rest}}
    case False{}:
      Con{st, rest}

def Plan.with_rshared.go(steps: +List<Step>) -> +List<Step>:
  match steps:
    case Nil{}:
      Nil{}
    case Con{+st, rest}:
      Plan.with_rshared.put(Plan.is_cgroup2_mount(st), st, Plan.with_rshared.go(rest))

# A VM boot plan with an rshared / (on), or as it is (off: container mode,
# whose plan has the step already).
def Plan.with_rshared(on: Bool, steps: +List<Step>) -> +List<Step>:
  match on:
    case True{}:
      Plan.with_rshared.go(steps)
    case False{}:
      steps

# --- PID 1's timer slack (vk8s design; vcluster runs no PID 1): 1 ms,
# written to /proc/self/timerslack_ns right after /proc mounts. PID 1
# writes files itself, so the value is its own, and every process it
# starts later inherits it (fork copies the slack). The kernel may then
# fire a sleep's or a timeout's timer up to 1 ms late, which lets timers
# of different processes expire together: fewer guest interrupts, so
# fewer host wakeups. Real-time tasks keep no slack. Kubernetes' own
# timeouts and periods are seconds, far above the slack.
def Plan.timer_slack_ns() -> String:
  "1000000"

def Plan.slack_step() -> Step:
  Write{"/proc/self/timerslack_ns", Plan.timer_slack_ns()}

def Plan.is_proc_mount(st: Step) -> Bool:
  match st:
    case Mount{t, s, d, o}:
      String.eq(t, "proc")
    case _:
      False{}

# after: the step before steps mounted /proc. The slack goes right there,
# and the rest of the plan is returned as it is, unwalked.
def Plan.with_slack.go(steps: +List<Step>, after: Bool) -> +List<Step>:
  match steps after:
    case _ True{}:
      Con{Plan.slack_step(), steps}
    case Nil{} False{}:
      Nil{}
    case Con{+st, rest} False{}:
      Con{st, Plan.with_slack.go(rest, Plan.is_proc_mount(st))}

# A VM boot plan whose PID 1 sets the slack (on), or as it is (off: a
# container node, whose processes inherit the node host's slack).
def Plan.with_slack(on: Bool, steps: +List<Step>) -> +List<Step>:
  match on:
    case True{}:
      Plan.with_slack.go(steps, False{})
    case False{}:
      steps

# Whether a plan sets the slack before it starts any process in the
# background (Daemon, Spawn).
def Plan.is_slack_step(st: Step) -> Bool:
  match st:
    case Write{p, t}:
      String.eq(p, "/proc/self/timerslack_ns") && String.eq(t, Plan.timer_slack_ns())
    case _:
      False{}

def Plan.starts_process(st: Step) -> Bool:
  match st:
    case Daemon{n, p, a}:
      True{}
    case Spawn{n, p, a}:
      True{}
    case _:
      False{}

def Plan.slack_first.go(slack: Bool, start: Bool, more: Bool) -> Bool:
  match slack start:
    case True{} _:
      True{}
    case False{} True{}:
      False{}
    case False{} False{}:
      more

def Plan.slack_first(steps: +List<Step>) -> Bool:
  match steps:
    case Nil{}:
      False{}
    case Con{+st, rest}:
      Plan.slack_first.go(Plan.is_slack_step(st), Plan.starts_process(st), Plan.slack_first(rest))

# --- The shared layer store's mount, v2 (docs/ref/review-security-
# boundary-delta.md F7): read-only and nosuid in the guest too. bend-vmm
# refuses every write to the share (tag ro: src/fs/readonly.bend's
# allowlist, EROFS); the guest's own ro is defence in depth against a VMM
# gap, since one store serves every node of every cluster. nosuid: no
# set-user-ID program runs from /mnt/layers itself (a pod's setuid
# programs run through its overlay mount, whose flags rule). No nodev:
# the review finds it not needed for lower directories. A privileged pod
# can still remount it, so the VMM stays the boundary. Plan.layers_mount and Plan.with_layers stay
# as their laws pin them; PID 1 uses these.

def Plan.layers_mount.v2() -> Step:
  Mount{"9p", "layers", Plan.layers_dir(), "trans=virtio,version=9p2000.L,msize=524288,ro,nosuid"}

def Plan.layers_steps.v2(+text: String) -> +List<Step>:
  [ Plan.layers_mount.v2(),
    Plan.bb(["mkdir", "-p", "/run/vk8s", Plan.snapshotter_root()]),
    Plan.snapshotter(),
    WaitFile{Plan.snapshotter_sock(), 30000},
    Write{Plan.containerd_config_path(), Plan.containerd_layers(text)} ]

def Plan.with_layers.swap.v2(hit: Bool, +st: Step, +rest: +List<Step>) -> +List<Step>:
  match hit:
    case True{}:
      List.append(&2, Step, Plan.layers_steps.v2(Plan.write_text(st)), rest)
    case False{}:
      Con{st, rest}

def Plan.with_layers.go.v2(steps: +List<Step>) -> +List<Step>:
  match steps:
    case Nil{}:
      Nil{}
    case Con{+st, rest}:
      Plan.with_layers.swap.v2(Plan.is_containerd_config(st), st, Plan.with_layers.go.v2(rest))

# A boot plan on the shared layer store (on), with the store mounted
# read-only and nosuid, or as it is (off).
def Plan.with_layers.v2(on: Bool, steps: +List<Step>) -> +List<Step>:
  match on:
    case True{}:
      Plan.with_layers.go.v2(steps)
    case False{}:
      steps

# --- containerd's snapshot annotations on the shared layer store
# (docs/GOAL.md section 10, "the store fills itself"; work item W6 of
# docs/ref/explore-layers-autofill.md). The node's snapshotter asks the
# host's layer filler for a layer the store does not hold
# (src/layers/ask.bend Ask.of_labels.v2), and the ask needs the image
# that the layer belongs to. containerd's CRI passes it to Prepare as
# labels (cri.image-ref, cri.manifest-digest, cri.layer-digest:
# containerd v2.2.3 pkg/snapshotters/annotations.go) only when
# DisableSnapshotAnnotations is false
# (internal/cri/server/images/image_pull.go:267). Its TOML key is
# disable_snapshot_annotations, in the CRI images plugin's ImageConfig
# (internal/cri/config/config.go:291, `toml:"disable_snapshot_annotations"`),
# and its default is true (internal/cri/config/config_unix.go:33). So
# a node on the store sets it to false, on the line after
# `snapshotter = "bend"`, in the same section. A node without the store
# (container mode, native and join nodes, a VM without VK8S_LAYERS=1)
# keeps the config byte for byte: Plan.with_layers.v3 with off returns
# the plan as it is, and Join.install.containerd stays as its law pins
# it. Plan.with_layers.v2 stays as its law pins it; PID 1 uses v3.

# The CRI images key that lets the snapshot annotations through.
def Plan.snapshot_annotations() -> String:
  "disable_snapshot_annotations = false"

def Plan.snapshotter_word.at.v2(hit: Bool, +c: Char, +t: String, rest: String) -> String:
  match hit:
    case True{}:
      "snapshotter = \"bend\"\n  " ++ Plan.snapshot_annotations() ++ String.drop(t, 24n)
    case False{}:
      SCon{c, rest}

# A config with its (first) `snapshotter = "overlayfs"` as
# `snapshotter = "bend"` and, on the next line at the same indent,
# `disable_snapshot_annotations = false`.
def Plan.snapshotter_word.v2(text: String) -> String:
  match text:
    case SNil{}:
      SNil{}
    case SCon{+c, +t}:
      Plan.snapshotter_word.at.v2(String.starts_with(SCon{c, t}, "snapshotter = \"overlayfs\""), c, t, Plan.snapshotter_word.v2(t))

# A containerd config with the CRI on the Bend snapshotter, the snapshot
# annotations passed to it, and the proxy plugin at its end.
def Plan.containerd_layers.v2(text: String) -> String:
  Plan.snapshotter_word.v2(text) ++ Plan.proxy_plugins()

def Plan.layers_steps.v3(+text: String) -> +List<Step>:
  [ Plan.layers_mount.v2(),
    Plan.bb(["mkdir", "-p", "/run/vk8s", Plan.snapshotter_root()]),
    Plan.snapshotter(),
    WaitFile{Plan.snapshotter_sock(), 30000},
    Write{Plan.containerd_config_path(), Plan.containerd_layers.v2(text)} ]

def Plan.with_layers.swap.v3(hit: Bool, +st: Step, +rest: +List<Step>) -> +List<Step>:
  match hit:
    case True{}:
      List.append(&2, Step, Plan.layers_steps.v3(Plan.write_text(st)), rest)
    case False{}:
      Con{st, rest}

def Plan.with_layers.go.v3(steps: +List<Step>) -> +List<Step>:
  match steps:
    case Nil{}:
      Nil{}
    case Con{+st, rest}:
      Plan.with_layers.swap.v3(Plan.is_containerd_config(st), st, Plan.with_layers.go.v3(rest))

# A boot plan on the shared layer store (on), with the store mounted
# read-only and nosuid and the snapshot annotations on, or as it is
# (off).
def Plan.with_layers.v3(on: Bool, steps: +List<Step>) -> +List<Step>:
  match on:
    case True{}:
      Plan.with_layers.go.v3(steps)
    case False{}:
      steps

# --- One squashfs image per layer (docs/ref/layers-sqfs.md, v4). The
# store's share moves to /mnt/layers-store (read-only, nosuid, as v2/v3
# mount /mnt/layers), and /mnt/layers becomes a tmpfs where the node's
# snapshotter mounts each layer it uses at /mnt/layers/<hex>
# (Lay.mount, unchanged): its image <hex>.sqfs on a loop device, or a
# bind of a directory left by an older store. The snapshotter's lower
# directories stay /mnt/layers/<hex>. Plan.with_layers.v3 stays as its
# laws pin it; PID 1 uses v4.

def Plan.layers_store.v4() -> String:
  "/mnt/layers-store"

def Plan.layers_store_mount.v4() -> Step:
  Mount{"9p", "layers", Plan.layers_store.v4(), "trans=virtio,version=9p2000.L,msize=524288,ro,nosuid"}

def Plan.layers_tmpfs.v4() -> Step:
  Mount{"tmpfs", "tmpfs", Plan.layers_dir(), "mode=0755,nosuid"}

def Plan.layers_steps.v4(+text: String) -> +List<Step>:
  [ Plan.layers_store_mount.v4(),
    Plan.layers_tmpfs.v4(),
    Plan.bb(["mkdir", "-p", "/run/vk8s", Plan.snapshotter_root()]),
    Plan.snapshotter(),
    WaitFile{Plan.snapshotter_sock(), 30000},
    Write{Plan.containerd_config_path(), Plan.containerd_layers.v2(text)} ]

def Plan.with_layers.swap.v4(hit: Bool, +st: Step, +rest: +List<Step>) -> +List<Step>:
  match hit:
    case True{}:
      List.append(&2, Step, Plan.layers_steps.v4(Plan.write_text(st)), rest)
    case False{}:
      Con{st, rest}

def Plan.with_layers.go.v4(steps: +List<Step>) -> +List<Step>:
  match steps:
    case Nil{}:
      Nil{}
    case Con{+st, rest}:
      Plan.with_layers.swap.v4(Plan.is_containerd_config(st), st, Plan.with_layers.go.v4(rest))

# A boot plan on the shared layer store of images (on), or as it is (off).
def Plan.with_layers.v4(on: Bool, steps: +List<Step>) -> +List<Step>:
  match on:
    case True{}:
      Plan.with_layers.go.v4(steps)
    case False{}:
      steps

# --- The shared layer store in node containers (docs/GOAL.md section 11,
# "Shared assets and layers off the VM", the container half; v5). On a
# Linux host with `--backend container`, the host binds its store
# (~/.vk8s/layers) read-only at /mnt/layers-store in every node container
# (src/guest/container.bend Container.mounts.v2) and says so in PID 1's
# environment (VK8S_LAYERS=1, which the host sets only when its own
# VK8S_LAYERS=1: the opt-in). The node then runs the same snapshotter as
# a VM node, which loop-mounts each layer image it uses at
# /mnt/layers/<hex>, in the container's own mount namespace: the
# container's end drops every such mount, and busybox's mount -o loop
# makes its loop devices auto-clearing, so they go with the mounts.
#
# What differs from a VM node (v4): no 9p mount (the runtime made the
# bind), and loop devices. The container's /dev is a tmpfs with runc's
# default nodes, so the host's /dev/loop-control and /dev/loopN are not
# there; the runtime binds the host's /dev (devtmpfs, no submounts) at
# Plan.hostdev.v5 and the snapshotter, when it starts, links
# /dev/loop-control and /dev/loop0 ..
# /dev/loop<Plan.loop_links.v5 - 1> to it. A link whose loop device does
# not exist yet resolves once the kernel makes it (LOOP_CTL_GET_FREE
# makes one when none is free), so busybox's mount finds the device it
# was given. Plan.layers_on.v2 lets a container boot use the store; the
# cache and node-host roles still never do.

def Plan.layers_on.v2(container: Bool, +role: String, +word: String) -> Bool:
  String.eq(word, "1") && Bool.not(String.eq(role, "cache")) && Bool.not(String.eq(role, "node-host"))

# Where the node container sees the host's /dev (a read-only bind).
def Plan.hostdev.v5() -> String:
  "/run/vk8s/hostdev"

# How many /dev/loopN links the snapshotter makes.
def Plan.loop_links.v5() -> U32:
  4096

def Plan.loop_paths.go(n: Nat, +i: U32) -> +List<String>:
  match n:
    case 0n:
      Nil{}
    case 1n+k:
      Con{Plan.hostdev.v5() ++ "/loop" ++ U32.show(i), Plan.loop_paths.go(k, (i + 1 : U32))}

# The host's /dev/loop-control and /dev/loop0 .. loop<n-1> as the node
# container sees them (Plan.hostdev.v5).
def Plan.loop_paths.v5() -> +List<String>:
  Con{Plan.hostdev.v5() ++ "/loop-control", Plan.loop_paths.go(U32.to_nat(Plan.loop_links.v5()), 0)}

# busybox's argv for the links, no shell: each of Plan.loop_paths.v5
# linked into /dev under its own name (ln -s with many targets and a
# directory). The node's snapshotter runs it when it starts and finds
# Plan.hostdev.v5 (host/snapshotter.bend Snapd.loop_links), so no plan
# step carries 4097 words.
def Plan.loop_links_args.v5() -> +List<String>:
  List.append(&2, String, ["ln", "-sf"], List.append(&2, String, Plan.loop_paths.v5(), ["/dev/"]))

def Plan.layers_steps.v5(+text: String) -> +List<Step>:
  [ Plan.layers_tmpfs.v4(),
    Plan.bb(["mkdir", "-p", "/run/vk8s", Plan.snapshotter_root()]),
    Plan.snapshotter(),
    WaitFile{Plan.snapshotter_sock(), 30000},
    Write{Plan.containerd_config_path(), Plan.containerd_layers.v2(text)} ]

def Plan.with_layers.swap.v5(hit: Bool, +st: Step, +rest: +List<Step>) -> +List<Step>:
  match hit:
    case True{}:
      List.append(&2, Step, Plan.layers_steps.v5(Plan.write_text(st)), rest)
    case False{}:
      Con{st, rest}

def Plan.with_layers.go.v5(steps: +List<Step>) -> +List<Step>:
  match steps:
    case Nil{}:
      Nil{}
    case Con{+st, rest}:
      Plan.with_layers.swap.v5(Plan.is_containerd_config(st), st, Plan.with_layers.go.v5(rest))

def Plan.with_layers.ctr.v5(container: Bool, steps: +List<Step>) -> +List<Step>:
  match container:
    case True{}:
      Plan.with_layers.go.v5(steps)
    case False{}:
      Plan.with_layers.go.v4(steps)

# A boot plan on the shared layer store (on): a VM's as v4, a node
# container's with the store bound by the runtime; or as it is (off).
def Plan.with_layers.v5(on: Bool, container: Bool, steps: +List<Step>) -> +List<Step>:
  match on:
    case True{}:
      Plan.with_layers.ctr.v5(container, steps)
    case False{}:
      steps

# --- No IPv6 on VM and container nodes (docs/ref/review-security-
# boundary-delta.md F2). The cluster is IPv4 only: kube-router polices
# IPv4 (no --enable-ipv6) and the startup gate is iptables (IPv4) only.
# A pod's own network namespace resets its IPv6 settings to the kernel's
# defaults, so it still has a link-local fe80:: address, and the node's
# bridge forwards a pod's IPv6 frames to a peer on the same node whatever
# the node's own sysctls say. So a node:
#   - disables IPv6 on its own interfaces (all) and on those made later
#     (default: the cni0 bridge, the pods' host-side veths), so no pod
#     reaches the node itself over IPv6;
#   - drops every forwarded IPv6 packet (ip6tables FORWARD policy DROP):
#     bridge-nf-call-ip6tables (Plan.sysctls) hands the bridged frames
#     to ip6tables FORWARD, so pod to pod over fe80:: on the same node
#     stops there, before the gate opens and after.
# These steps write the node's network namespace only (the guest's, or a
# node container's own), never a host's. A native host node never runs
# them (docs/STATUS.md: native IPv6 is the host's). Only when the kernel
# has IPv6 (v6: /proc/sys/net/ipv6 exists), as Values.sysctls; without
# it no pod speaks IPv6 at all.

def Plan.ip6tables() -> String:
  "/usr/sbin/ip6tables"

def Plan.ipv6_off() -> +List<Step>:
  [ Write{"/proc/sys/net/ipv6/conf/all/disable_ipv6", "1"},
    Write{"/proc/sys/net/ipv6/conf/default/disable_ipv6", "1"},
    Run{Plan.ip6tables(), ["-w", "-P", "FORWARD", "DROP"]} ]

# A guest's plan after its share's mount with IPv6 off first (v6), or as
# it is.
def Plan.with_ipv6_off(v6: Bool, steps: +List<Step>) -> +List<Step>:
  match v6:
    case True{}:
      List.append(&2, Step, Plan.ipv6_off(), steps)
    case False{}:
      steps

# --- Optional sets on demand (docs/GOAL.md section 11). gVisor's runsc,
# its shim and gvisor-bin/ are the gvisor set, which a node has only when
# its cluster was made with --gvisor. Without it the node's plan writes no
# runsc runtime into the containerd config, no runsc.toml and no gvisor
# RuntimeClass (Plan.with_gvisor). The etcd set (etcd, etcdutl) is the
# control plane's only with the etcd backing store, and only Plan.store
# True and the etcd restore run them (Plan.uses_bin).

# Whether this node runs gVisor: VK8S_GVISOR (a VM's kernel command line,
# from its cluster's setting) when it says 1 or 0; else whether runsc is
# in bin/ when PID 1 starts (have): a container node binds bin/ before
# PID 1 runs, a native cluster's bin/ is its sets unpacked; a VM mounts
# bin/ later, so there it is no.
def Plan.gvisor_on.pick(yes: Bool, no: Bool, have: Bool) -> Bool:
  match yes no:
    case True{} _:
      True{}
    case False{} True{}:
      False{}
    case False{} False{}:
      have

def Plan.gvisor_on(+env: String, have: Bool) -> Bool:
  Plan.gvisor_on.pick(String.eq(env, "1"), String.eq(env, "0"), have)

# The containerd config's runsc runtime begins with this table
# (Plan.containerd_runsc); its options table and keys are indented.
def Plan.runsc_table() -> String:
  "[plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runsc]"

def Plan.runsc_lines.now(top: Bool, hit: Bool, inside: Bool) -> Bool:
  match top:
    case True{}:
      hit
    case False{}:
      inside

def Plan.runsc_lines.keep(drop: Bool, +l: String, rest: +List<String>) -> +List<String>:
  match drop:
    case True{}:
      rest
    case False{}:
      Con{l, rest}

# The lines of a TOML text without the runsc runtime's table: from its
# header to the next top-level header ("[" in the first column). Empty
# lines stay.
def Plan.runsc_lines(ls: +List<String>, +inside: Bool) -> +List<String>:
  match ls:
    case Nil{}:
      Nil{}
    case Con{+l, t}:
      +now = Plan.runsc_lines.now(String.starts_with(l, "["), String.eq(l, Plan.runsc_table()), inside)
      Plan.runsc_lines.keep(now && Bool.not(String.is_empty(l)), l, Plan.runsc_lines(t, now))

def Plan.without_runsc.go(has: Bool, +text: String) -> String:
  match has:
    case True{}:
      String.join(Plan.runsc_lines(String.split(text, '\n'), False{}), "\n")
    case False{}:
      text

# A containerd config without the runsc runtime (any other text as it is).
def Plan.without_runsc(+text: String) -> String:
  Plan.without_runsc.go(String.contains(text, Plan.runsc_table()), text)

def Plan.any_contains(xs: +List<String>, +s: String) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case Con{x, t}:
      String.contains(x, s) || Plan.any_contains(t, s)

# A step that exists for gVisor alone: runsc.toml, the RuntimeClass's
# manifest and its apply (by name, so a native cluster's relocated paths
# match too).
def Plan.gvisor_step(st: Step) -> Bool:
  match st:
    case Write{+path, text}:
      String.ends_with(path, "/runsc.toml") || String.ends_with(path, "/runtimeclass-gvisor.yaml")
    case Run{prog, +args}:
      Plan.any_contains(args, "runtimeclass-gvisor.yaml")
    case _:
      False{}

def Plan.gvisor_strip(st: Step) -> Step:
  match st:
    case Write{+path, +text}:
      Write{path, Plan.without_runsc(text)}
    case other:
      other

def Plan.without_gvisor.keep(drop: Bool, +st: Step, rest: +List<Step>) -> +List<Step>:
  match drop:
    case True{}:
      rest
    case False{}:
      Con{Plan.gvisor_strip(st), rest}

def Plan.without_gvisor(steps: +List<Step>) -> +List<Step>:
  match steps:
    case Nil{}:
      Nil{}
    case Con{+st, t}:
      Plan.without_gvisor.keep(Plan.gvisor_step(st), st, Plan.without_gvisor(t))

# A node's plan with gVisor (on: as it is) or without it.
def Plan.with_gvisor(on: Bool, steps: +List<Step>) -> +List<Step>:
  match on:
    case True{}:
      steps
    case False{}:
      Plan.without_gvisor(steps)

def Plan.uses_bin.step(st: Step, +p: String) -> Bool:
  match st:
    case Run{+prog, args}:
      String.eq(prog, p)
    case Daemon{name, +prog, args}:
      String.eq(prog, p)
    case Spawn{name, +prog, args}:
      String.eq(prog, p)
    case _:
      False{}

# Whether a step runs bin/<name> (a set's binary).
def Plan.uses_bin(steps: +List<Step>, +name: String) -> Bool:
  match steps:
    case Nil{}:
      False{}
    case Con{st, t}:
      Plan.uses_bin.step(st, Plan.bin() ++ "/" ++ name) || Plan.uses_bin(t, name)
