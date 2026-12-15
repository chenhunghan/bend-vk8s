import Base
import ../src/guest/plan.bend as P

# The control-plane command lines of src/guest/plan.bend, run: vcluster's
# base flags (pkg/k8s/k8s.go) merged with vk8s's apiserver overrides.

def T.check(+name: String, ok: Bool) -> IO(Unit):
  match ok:
    case True{}:
      IO.print("PASS " ++ name)
    case False{}:
      IO.print("FAIL " ++ name)

def T.same(xs: +List<String>, ys: +List<String>) -> Bool:
  String.eq(String.join(xs, "\n"), String.join(ys, "\n"))

def T.pki(+f: String) -> String:
  "/var/lib/vcluster/pki/" ++ f

# The apiserver's flags after the merge; etcd: the store's flags.
def T.apiserver(store: +List<String>) -> +List<String>:
  List.append(&2, String,
    [ "--service-cluster-ip-range=10.96.0.0/12",
      "--allow-privileged=true",
      "--authorization-mode=Node,RBAC",
      "--client-ca-file=" ++ T.pki("client-ca.crt"),
      "--enable-bootstrap-token-auth=true" ],
  List.append(&2, String, store,
    [ "--proxy-client-cert-file=" ++ T.pki("front-proxy-client.crt"),
      "--proxy-client-key-file=" ++ T.pki("front-proxy-client.key"),
      "--requestheader-allowed-names=front-proxy-client",
      "--requestheader-client-ca-file=" ++ T.pki("front-proxy-ca.crt"),
      "--requestheader-extra-headers-prefix=X-Remote-Extra-",
      "--requestheader-group-headers=X-Remote-Group",
      "--requestheader-username-headers=X-Remote-User",
      "--secure-port=6443",
      "--service-account-issuer=https://kubernetes.default.svc.cluster.local",
      "--service-account-key-file=" ++ T.pki("sa.pub"),
      "--service-account-signing-key-file=" ++ T.pki("sa.key"),
      "--tls-cert-file=" ++ T.pki("apiserver.crt"),
      "--tls-private-key-file=" ++ T.pki("apiserver.key"),
      "--profiling=false",
      "--kubelet-client-certificate=" ++ T.pki("apiserver-kubelet-client.crt"),
      "--kubelet-client-key=" ++ T.pki("apiserver-kubelet-client.key"),
      "--enable-admission-plugins=NodeRestriction",
      "--kubelet-preferred-address-types=InternalDNS,InternalIP,Hostname,ExternalDNS,ExternalIP",
      "--bind-address=0.0.0.0",
      "--advertise-address=10.10.0.2",
      "--endpoint-reconciler-type=lease" ]))

# A step as one line, for comparisons.
def T.step(s: P.Step) -> String:
  match s:
    case P.Run{prog, args}:
      "run " ++ prog ++ " " ++ String.join(args, " ")
    case P.Daemon{n, prog, args}:
      "daemon " ++ n
    case P.WaitFile{path, ms}:
      "waitfile " ++ path
    case P.Log{t}:
      "log " ++ t
    case _:
      "other"

def T.steps(ss: +List<P.Step>) -> +List<String>:
  match ss:
    case Nil{}:
      Nil{}
    case Con{s, t}:
      Con{T.step(s), T.steps(t)}

def T.lines(ss: +List<P.Step>) -> String:
  String.join(T.steps(ss), "\n")

# Every Run's arguments as PID 1 runs them on a guest of this arch
# (P.Plan.arch_args), one line per Run.
def T.arch_step(s: P.Step, +arch: String) -> String:
  match s:
    case P.Run{prog, args}:
      String.join(P.Plan.arch_args(arch, args), " ")
    case _:
      ""

def T.arch_lines(ss: +List<P.Step>, +arch: String) -> String:
  match ss:
    case Nil{}:
      ""
    case Con{s, t}:
      T.arch_step(s, arch) ++ "\n" ++ T.arch_lines(t, arch)

# s without the first copy of line (s when it has none).
def T.cut.at(hit: Bool, +c: Char, +t: String, +line: String, rest: String) -> String:
  match hit:
    case True{}:
      String.drop(t, Nat.sub(String.length(line), 1n))
    case False{}:
      SCon{c, rest}

def T.cut(s: String, +line: String) -> String:
  match s:
    case SNil{}:
      SNil{}
    case SCon{+c, +t}:
      T.cut.at(String.starts_with(SCon{c, t}, line), c, t, line, T.cut(t, line))

def T.first(ss: +List<P.Step>) -> P.Step:
  match ss:
    case Nil{}:
      P.Log{""}
    case Con{s, t}:
      s

def T.last(ss: +List<P.Step>) -> P.Step:
  match ss:
    case Nil{}:
      P.Log{""}
    case Con{s, Nil{}}:
      s
    case Con{s, t}:
      T.last(t)

# The step right after the first /proc mount, as path=text when it is a
# Write ("" otherwise).
def T.write_word(st: P.Step) -> String:
  match st:
    case P.Write{+path, +text}:
      path ++ "=" ++ text
    case _:
      ""

def T.is_proc(st: P.Step) -> Bool:
  match st:
    case P.Mount{t, s, d, o}:
      String.eq(t, "proc")
    case _:
      False{}

def T.after_proc.go(hit: Bool, rest: +List<P.Step>, more: String) -> String:
  match hit:
    case True{}:
      match rest:
        case Con{+st, t}:
          T.write_word(st)
        case Nil{}:
          ""
    case False{}:
      more

def T.after_proc(ss: +List<P.Step>) -> String:
  match ss:
    case Nil{}:
      ""
    case Con{+st, +t}:
      T.after_proc.go(T.is_proc(st), t, T.after_proc(t))

# The text the steps write to path ("" when none does).
def T.write_of.pick(hit: Bool, +t: String, more: String) -> String:
  match hit:
    case True{}:
      t
    case False{}:
      more

def T.write_of.step(st: P.Step, +path: String, more: String) -> String:
  match st:
    case P.Write{+p, +t}:
      T.write_of.pick(String.eq(p, path), t, more)
    case _:
      more

def T.write_of(ss: +List<P.Step>, +path: String) -> String:
  match ss:
    case Nil{}:
      ""
    case Con{+st, t}:
      T.write_of.step(st, path, T.write_of(t, path))

def T.needs_cache(r: P.Reclaim) -> Bool:
  match r:
    case P.MeasureCache{g}:
      True{}
    case P.Decided{turn}:
      False{}

def T.cache_window(busy: U32, idle: U32, b: U32, vm: String) -> Bool:
  T.needs_cache(P.Plan.reclaim.sample(P.Guard{P.Gauge{True{}, 1000, 900}, True{}, 9000, b, False{}},
    "cpu " ++ U32.show(busy) ++ " 0 100 " ++ U32.show(idle) ++ " 0 0 0 0 0 0\ncpu0 12 0 30 100\n", vm))

def main() -> IO(Unit):
  do IO<Unit>:
    T.check("add_sans on the real kubeadm config puts the SAN first",
      String.contains(P.Plan.add_sans(P.Plan.kubeadm_config(P.Plan.classic_cfg("vc", 12000, False{}, "10.96.0.0/12")), ["10.100.0.5"]),
        "certSANs:\n  - 10.100.0.5\n  - 127.0.0.1\n"))
    T.check("add_sans with no SANs leaves the real kubeadm config alone",
      String.eq(P.Plan.add_sans(P.Plan.kubeadm_config(P.Plan.default_cfg("demo", 12000, False{})), []), P.Plan.kubeadm_config(P.Plan.default_cfg("demo", 12000, False{}))))
    T.check("apiserver flags, kine",
      T.same(P.Plan.apiserver_args(P.Plan.default_cfg("demo", 6443, False{})),
        T.apiserver(["--etcd-servers=unix:///var/lib/vcluster/kine.sock"])))
    T.check("apiserver flags, etcd",
      T.same(P.Plan.apiserver_args(P.Plan.default_cfg("demo", 6443, True{})),
        T.apiserver([ "--etcd-servers=https://127.0.0.1:2379",
          "--etcd-cafile=" ++ T.pki("etcd/ca.crt"),
          "--etcd-certfile=" ++ T.pki("apiserver-etcd-client.crt"),
          "--etcd-keyfile=" ++ T.pki("apiserver-etcd-client.key") ])))
    T.check("controller-manager flags end with the private-nodes flags",
      T.same(List.drop(&2, String, P.Plan.controller_manager_args(P.Plan.default_cfg("demo", 6443, False{})), 12n),
        [ "--cluster-signing-cert-file=" ++ T.pki("server-ca.crt"),
          "--cluster-signing-key-file=" ++ T.pki("server-ca.key"),
          "--controllers=*,bootstrapsigner,tokencleaner",
          "--allocate-node-cidrs=true",
          "--cluster-cidr=10.244.0.0/16",
          "--cloud-provider=external" ]))
    T.check("scheduler flags",
      T.same(P.Plan.scheduler_args(),
        [ "--authentication-kubeconfig=" ++ T.pki("scheduler.conf"),
          "--authorization-kubeconfig=" ++ T.pki("scheduler.conf"),
          "--bind-address=127.0.0.1",
          "--kubeconfig=" ++ T.pki("scheduler.conf"),
          "--leader-elect=true" ]))
    T.check("kine flags",
      T.same(P.Plan.kine_args(),
        [ "--endpoint=sqlite:///var/lib/vcluster/state.db?_journal=WAL&cache=shared&_busy_timeout=30000&_txlock=immediate",
          "--metrics-bind-address=127.0.0.1:2381",
          "--listen-address=unix:///var/lib/vcluster/kine.sock" ]))
    T.check("sh_quote empty", String.eq(P.Plan.sh_quote(""), "''"))
    T.check("sh_quote plain", String.eq(P.Plan.sh_quote("abc"), "'abc'"))
    T.check("sh_quote single quote", String.eq(P.Plan.sh_quote("it's"), "'it'\\''s'"))
    T.check("snapshot-export, etcd: etcdctl snapshot save into export.tmp, then export",
      T.same(T.steps(P.Plan.request("snapshot-export", P.Plan.default_cfg("demo", 12000, True{}), "/o")),
        [ "run /bin/busybox rm -rf /var/lib/vk8s-host/snapshot/export /var/lib/vk8s-host/snapshot/export.tmp",
          "run /bin/busybox mkdir -p /var/lib/vk8s-host/snapshot/export.tmp",
          "run /var/lib/vcluster/bin/etcdctl --endpoints https://127.0.0.1:2379 --cacert " ++ T.pki("etcd/ca.crt")
            ++ " --cert " ++ T.pki("apiserver-etcd-client.crt") ++ " --key " ++ T.pki("apiserver-etcd-client.key")
            ++ " snapshot save /var/lib/vk8s-host/snapshot/export.tmp/db",
          "run /bin/busybox mv /var/lib/vk8s-host/snapshot/export.tmp /var/lib/vk8s-host/snapshot/export" ]))
    T.check("snapshot-export, kine: count-only get, then pages at one revision",
      T.same(T.steps(P.Plan.request("snapshot-export", P.Plan.default_cfg("demo", 12000, False{}), "/o")),
        [ "run /bin/busybox rm -rf /var/lib/vk8s-host/snapshot/export /var/lib/vk8s-host/snapshot/export.tmp",
          "run /bin/busybox mkdir -p /var/lib/vk8s-host/snapshot/export.tmp",
          "run /bin/busybox sh -c " ++ P.Plan.kine_dump_script(),
          "run /bin/busybox mv /var/lib/vk8s-host/snapshot/export.tmp /var/lib/vk8s-host/snapshot/export" ]))
    T.check("kine dump: the count-only get comes first",
      String.contains(P.Plan.kine_dump_script(), "c get / --prefix --count-only -w json > $d/count.json; rv $d/count.json > $d/revision;"))
    T.check("kine dump: later pages at the first page's revision",
      String.contains(P.Plan.kine_dump_script(), "c get \"$k\" 0 --limit 1000 --rev \"$r\" -w json > $d/page-$n.json"))
    T.check("snapshot-export with more words has no steps",
      List.is_empty(&2, P.Step, P.Plan.request("snapshot-export; rm -rf /", P.Plan.default_cfg("demo", 12000, True{}), "/o")))
    T.check("snapshot-export in classic mode has no steps",
      List.is_empty(&2, P.Step, P.Plan.request_mode(True{}, "snapshot-export", P.Plan.default_cfg("demo", 12000, True{}), "/o")))
    T.check("snapshot-dump, etcd: the steps of snapshot-export",
      T.same(T.steps(P.Plan.request("snapshot-dump", P.Plan.default_cfg("demo", 12000, True{}), "/o")),
        T.steps(P.Plan.request("snapshot-export", P.Plan.default_cfg("demo", 12000, True{}), "/o"))))
    T.check("snapshot-dump, kine: the v2 paging script",
      T.same(T.steps(P.Plan.request("snapshot-dump", P.Plan.default_cfg("demo", 12000, False{}), "/o")),
        [ "run /bin/busybox rm -rf /var/lib/vk8s-host/snapshot/export /var/lib/vk8s-host/snapshot/export.tmp",
          "run /bin/busybox mkdir -p /var/lib/vk8s-host/snapshot/export.tmp",
          "run /bin/busybox sh -c " ++ P.Plan.kine_dump_script.v2(),
          "run /bin/busybox mv /var/lib/vk8s-host/snapshot/export.tmp /var/lib/vk8s-host/snapshot/export" ]))
    T.check("kine dump v2: the count-only get writes -w fields (etcdctl 3.5 refuses -w json)",
      String.contains(P.Plan.kine_dump_script.v2(), "c get / --prefix --count-only -w fields > $d/count.txt;"))
    T.check("kine dump v2: no count-only get with -w json",
      Bool.not(String.contains(P.Plan.kine_dump_script.v2(), "--count-only -w json")))
    T.check("snapshot-dump with more words has no steps",
      List.is_empty(&2, P.Step, P.Plan.request("snapshot-dump; rm -rf /", P.Plan.default_cfg("demo", 12000, True{}), "/o")))
    T.check("snapshot-dump in classic mode has no steps",
      List.is_empty(&2, P.Step, P.Plan.request_mode(True{}, "snapshot-dump", P.Plan.default_cfg("demo", 12000, True{}), "/o")))
    T.check("boot without the restore marker is the boot, kine",
      String.eq(T.lines(P.Plan.boot_restore(P.Plan.default_cfg("demo", 12000, False{}), False{})),
        T.lines(P.Plan.boot(P.Plan.default_cfg("demo", 12000, False{})))))
    T.check("boot without the restore marker is the boot, etcd",
      String.eq(T.lines(P.Plan.boot_restore(P.Plan.default_cfg("demo", 12000, True{}), False{})),
        T.lines(P.Plan.boot(P.Plan.default_cfg("demo", 12000, True{})))))
    T.check("restore boot, etcd: etcdutl restore right before etcd starts",
      String.contains(T.lines(P.Plan.boot_restore(P.Plan.default_cfg("demo", 12000, True{}), True{})),
        "log vk8s: restoring etcd from the snapshot\nrun /var/lib/vcluster/bin/etcdutl snapshot restore /var/lib/vk8s-host/snapshot/db --name demo"
        ++ " --data-dir /var/lib/vcluster/etcd --initial-cluster demo=https://127.0.0.1:2380 --initial-cluster-token vcluster"
        ++ " --initial-advertise-peer-urls https://127.0.0.1:2380 --bump-revision 1000 --mark-compacted\n"
        ++ "run /bin/busybox rm -f /var/lib/vk8s-host/snapshot/restore /var/lib/vk8s-host/snapshot/db\ndaemon etcd\n"))
    T.check("restore boot, kine: the puts after kine starts, before kube-apiserver",
      String.contains(T.lines(P.Plan.boot_restore(P.Plan.default_cfg("demo", 12000, False{}), True{})),
        "daemon kine\nwaitfile /var/lib/vcluster/kine.sock\nlog vk8s: restoring kine from the snapshot\nrun /bin/busybox sh -c "
        ++ P.Plan.kine_puts_script() ++ "\nrun /bin/busybox rm -f /var/lib/vk8s-host/snapshot/restore /var/lib/vk8s-host/snapshot/puts\ndaemon kube-apiserver\n"))
    T.check("restore boot adds three steps, etcd",
      Nat.is_eq(List.length(&2, P.Step, P.Plan.boot_restore(P.Plan.default_cfg("demo", 12000, True{}), True{})),
        Nat.add(List.length(&2, P.Step, P.Plan.boot(P.Plan.default_cfg("demo", 12000, True{}))), 3n)))
    T.check("restore boot adds three steps, kine",
      Nat.is_eq(List.length(&2, P.Step, P.Plan.boot_restore(P.Plan.default_cfg("demo", 12000, False{}), True{})),
        Nat.add(List.length(&2, P.Step, P.Plan.boot(P.Plan.default_cfg("demo", 12000, False{}))), 3n)))
    T.check("kine puts: vcluster's txn create shape",
      String.contains(P.Plan.kine_puts_script(), "printf 'mod(\"%s\") = \"0\"\\n\\nput %s %s\\n\\n\\n' \"$k\" \"$k\" \"$v\" | c txn -w json"))
    T.check("the control plane's kubelet removes images unused for 1h",
      String.ends_with(P.Plan.kubelet_config("cluster.local"), "staticPodPath: /etc/kubernetes/manifests\nimageMaximumGCAge: 1h\n"))
    T.check("workers' kubelet-config (kubeadm upload-config) removes images unused for 1h",
      String.ends_with(P.Plan.kubeadm_config(P.Plan.default_cfg("demo", 6443, False{})), "kind: KubeletConfiguration\ncgroupDriver: cgroupfs\nfailSwapOn: false\nresolvConf: /etc/resolv.conf\nimageMaximumGCAge: 1h\n"))
    T.check("extra startup trim runs once between reclaim passes",
      P.Plan.fstrim_due(95) && Bool.not(P.Plan.fstrim_due(94) || P.Plan.fstrim_due(96)
        || P.Plan.fstrim_due(190) || P.Plan.fstrim_due(695)))
    T.check("fstrim runs every 10 min of 1 s ticks",
      Bool.and(Bool.and(P.Plan.fstrim_due(600), P.Plan.fstrim_due(1800)), Bool.not(Bool.or(P.Plan.fstrim_due(1), P.Plan.fstrim_due(601)))))
    T.check("every VM mounts its data disk where fstrim trims it",
      String.eq(P.Plan.data(), "/var/lib/vcluster"))
    T.check("missing refault counter skips meminfo", Bool.not(T.cache_window(100, 5800, 0, "pgscan_file 200\n")))
    T.check("malformed first counter stays missing", Bool.not(T.cache_window(100, 5800, 0,
      "workingset_refault_file invalid\nworkingset_refault_file 9100\n")))
    T.check("busy window skips meminfo", Bool.not(T.cache_window(1000, 4900, 0, "workingset_refault_file 9100\n")))
    T.check("backoff skips meminfo", Bool.not(T.cache_window(100, 5800, 2, "workingset_refault_file 9100\n")))
    T.check("last backoff tick requests meminfo", T.cache_window(100, 5800, 1, "workingset_refault_file 9100\n"))
    T.check("refault spike skips meminfo", Bool.not(T.cache_window(100, 5800, 0, "workingset_refault_file 12000\n")))
    T.check("idle reclaim writes the root cgroup's memory.reclaim, file pages only",
      String.contains(P.Plan.idle_reclaim_script(), "\"${k}K swappiness=0\" > /sys/fs/cgroup/memory.reclaim"))
    T.check("idle reclaim needs a busy share under 10% of the window",
      String.contains(P.Plan.idle_reclaim_script(), "[ $((b*100)) -lt $((dt*10)) ] || exit 0"))
    T.check("idle reclaim keeps 64 MiB of file cache",
      String.contains(P.Plan.idle_reclaim_script(), "END { print s - 65536 }"))
    T.check("idle reclaim runs every 30 s", U32.is_eq(P.Plan.reclaim_every_ticks(), 30))
    T.check("an amd64 guest imports its preloaded images as linux/amd64",
      String.contains(T.arch_lines(P.Plan.runtime(), "amd64"), "images import --platform linux/amd64 \"$f\"")
      && Bool.not(String.contains(T.arch_lines(P.Plan.runtime(), "amd64"), "linux/arm64")))
    T.check("an arm64 guest imports its preloaded images as linux/arm64",
      String.contains(T.arch_lines(P.Plan.runtime(), "arm64"), "images import --platform linux/arm64 \"$f\""))
    T.check("node load-image on amd64 imports linux/amd64",
      String.contains(T.arch_lines(P.Plan.image_load.go(True{}, "img.tar"), "amd64"), "images import --platform linux/amd64 -;"))
    T.check("an amd64 guest imports its preloaded images as linux/amd64, blobs discarded",
      String.contains(T.arch_lines(P.Plan.runtime.v2(), "amd64"), "images import --local --discard-unpacked-layers --platform linux/amd64 \"$f\"")
      && Bool.not(String.contains(T.arch_lines(P.Plan.runtime.v2(), "amd64"), "linux/arm64")))
    T.check("node load-image on amd64 imports linux/amd64, blobs discarded",
      String.contains(T.arch_lines(P.Plan.image_load.go.v2(True{}, "img.tar"), "amd64"), "images import --local --discard-unpacked-layers --platform linux/amd64 -;"))
    T.check("arch_args keeps runs of spaces and empty words",
      String.eq(String.join(P.Plan.arch_args("amd64", ["a  linux/arm64 ", "", "linux/arm64x"]), "|"), "a  linux/amd64 ||linux/arm64x"))
    T.check("the store on: the real VM config passes the snapshot annotations, next to snapshotter = \"bend\"",
      String.contains(P.Plan.containerd_layers.v2(P.Plan.containerd_config.v2()),
        "[plugins.'io.containerd.cri.v1.images']\n  snapshotter = \"bend\"\n  disable_snapshot_annotations = false\n  discard_unpacked_layers = true\n"))
    T.check("the store on: disable_snapshot_annotations is set once",
      Bool.not(String.contains(String.drop(P.Plan.containerd_layers.v2(P.Plan.containerd_config.v2()), 240n), "disable_snapshot_annotations"))
      && String.contains(P.Plan.containerd_layers.v2(P.Plan.containerd_config.v2()), "disable_snapshot_annotations"))
    T.check("the store on: v2 differs from v1 only by the annotations line",
      String.eq(T.cut(P.Plan.containerd_layers.v2(P.Plan.containerd_config.v2()), "  disable_snapshot_annotations = false\n"),
        P.Plan.containerd_layers(P.Plan.containerd_config.v2())))
    T.check("the store off: the VM config has no disable_snapshot_annotations",
      Bool.not(String.contains(P.Plan.containerd_config.v2(), "disable_snapshot_annotations")))
    T.check("the store off: the VM plan keeps its containerd config byte for byte",
      String.eq(P.Plan.write_text(T.first(P.Plan.with_layers.v3(False{}, [P.Write{"/etc/containerd/config.toml", P.Plan.containerd_config.v2()}]))),
        P.Plan.containerd_config.v2()))
    T.check("the store on: the VM plan writes the v2 config",
      String.eq(P.Plan.write_text(T.last(P.Plan.with_layers.v3(True{}, [P.Write{"/etc/containerd/config.toml", P.Plan.containerd_config.v2()}]))),
        P.Plan.containerd_layers.v2(P.Plan.containerd_config.v2())))
    T.check("container mode never turns the store on",
      Bool.not(P.Plan.layers_on(True{}, "", "1") || P.Plan.layers_on(True{}, "worker", "1")))
    T.check("PID 1 sets its timer slack to 1 ms right after /proc mounts",
      String.eq(T.after_proc(P.Plan.with_slack(True{}, P.Plan.system())), "/proc/self/timerslack_ns=1000000"))
    T.check("the timer slack comes before every service: control plane, worker, cache",
      P.Plan.slack_first(P.Plan.with_slack(True{}, P.Plan.boot(P.Plan.default_cfg("demo", 6443, False{}))))
      && P.Plan.slack_first(P.Plan.with_slack(True{}, P.Plan.worker(P.WCfg{"demo-worker-1", "10.10.0.3", "abcdef.0123456789abcdef"})))
      && P.Plan.slack_first(P.Plan.with_slack(True{}, P.Plan.cache())))
    T.check("without with_slack no plan sets the timer slack",
      Bool.not(P.Plan.slack_first(P.Plan.boot(P.Plan.default_cfg("demo", 6443, False{}))))
      && Bool.not(P.Plan.slack_first(P.Plan.with_slack(False{}, P.Plan.system()))))
    # a home's cache ports (docs/ref/isolated-instances.md): the runtime
    # plan's hosts.toml files name base + i, the default keeps today's
    T.check("cache port 32100: docker.io's hosts.toml names 10.0.2.2:32100",
      String.contains(T.write_of(P.Plan.with_cache_port(32100, P.Plan.runtime.v2()), "/etc/containerd/certs.d/docker.io/hosts.toml"),
        "[host.\"http://10.0.2.2:32100\"]"))
    T.check("cache port 32100: quay.io's hosts.toml names 10.0.2.2:32103",
      String.contains(T.write_of(P.Plan.with_cache_port(32100, P.Plan.runtime.v2()), "/etc/containerd/certs.d/quay.io/hosts.toml"),
        "[host.\"http://10.0.2.2:32103\"]"))
    T.check("cache port 32100 rewrites no other step",
      String.eq(T.write_of(P.Plan.with_cache_port(32100, P.Plan.runtime.v2()), "/etc/containerd/config.toml"),
        T.write_of(P.Plan.runtime.v2(), "/etc/containerd/config.toml"))
      && Nat.is_eq(List.length(&2, P.Step, P.Plan.with_cache_port(32100, P.Plan.runtime.v2())), List.length(&2, P.Step, P.Plan.runtime.v2())))
    T.check("default cache port: hosts.toml is today's (10.0.2.2:15002 for registry.k8s.io)",
      String.eq(T.write_of(P.Plan.with_cache_port(15001, P.Plan.runtime.v2()), "/etc/containerd/certs.d/registry.k8s.io/hosts.toml"),
        "server = \"https://registry.k8s.io\"\n\n[host.\"http://10.0.2.2:15002\"]\n  capabilities = [\"pull\"]\n"))
    T.check("one API server needs no version-skew proxy",
      String.eq(String.join(P.Plan.daemon_args("kube-apiserver", ["--secure-port=6443"]), "|"),
        "--feature-gates=UnknownVersionInteroperabilityProxy=false|--secure-port=6443"))
    T.check("explicit gates win without reordering or a second feature-gates flag",
      String.eq(String.join(P.Plan.daemon_args("kube-apiserver", ["--secure-port=6443", "--feature-gates=UnknownVersionInteroperabilityProxy=true"]), "|"),
        "--secure-port=6443|--feature-gates=UnknownVersionInteroperabilityProxy=true"))
    T.check("a separate feature-gates value stays intact",
      String.eq(String.join(P.Plan.daemon_args("kube-apiserver", ["--feature-gates", "ClusterTrustBundle=true"]), "|"),
        "--feature-gates|ClusterTrustBundle=true"))
    T.check("no API flags on the scheduler",
      String.eq(String.join(P.Plan.daemon_args("kube-scheduler", ["--leader-elect=false"]), "|"), "--leader-elect=false"))
    T.check("few small blocks leave reportable memory alone",
      Bool.not(P.Plan.compact.fragmented("Node 0, zone      DMA     50     6    3  2 0 1 4 0 2 6 73 \n", "2\n")))
    T.check("one page below the compaction threshold",
      Bool.not(P.Plan.compact.fragmented("Node 0, zone DMA 1 511 10000\n", "2")))
    T.check("compaction counts both pages in each order-one block across zones",
      P.Plan.compact.fragmented("Node 0, zone DMA 2 10 0\nNode 1, zone Normal 2 500 0\n", "2"))
    T.check("different reporting order retains idle compaction",
      P.Plan.compact.fragmented("Node 0, zone DMA 0 0 0\n", "9"))
    T.check("missing or malformed buddy counts retain idle compaction",
      P.Plan.compact.fragmented("", "2")
        && P.Plan.compact.fragmented("Node 0, zone DMA 1 0 0\nNode 0, zone Normal ? 0 0\n", "2")
        && P.Plan.compact.fragmented("Node 0, zone DMA 0 0 0", "2"))
    T.check("huge order-one counts cannot wrap below the threshold",
      P.Plan.compact.fragmented("Node 0, zone DMA 0 2147483648 0\n", "2"))
