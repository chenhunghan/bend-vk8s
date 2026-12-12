import Base
import ../src/cli/cli.bend as C
import ../src/cli/assets.bend as A
import ../src/cli/manifest.bend as M
import ../src/cli/ports.bend as PT

# The vk8s command line of src/cli/cli.bend, run.

def T.check(+name: String, ok: Bool) -> IO(Unit):
  match ok:
    case True{}:
      IO.print("PASS " ++ name)
    case False{}:
      IO.print("FAIL " ++ name)

def T.show(c: C.Cmd) -> String:
  match c:
    case C.Create{n, p, cpu, mem, etcd, nodes}:
      "create " ++ n ++ " " ++ U32.show(p) ++ " " ++ U32.show(cpu) ++ " " ++ U32.show(mem) ++ " "
        ++ Bool.show(etcd) ++ " " ++ U32.show(nodes)
    case C.Delete{n, d}:
      "delete " ++ n ++ " " ++ Bool.show(d)
    case C.List{}:
      "list"
    case C.Connect{n, p, u}:
      "connect " ++ n ++ " " ++ Bool.show(p) ++ " " ++ Bool.show(u)
    case C.Pause{n}:
      "pause " ++ n
    case C.Resume{n}:
      "resume " ++ n
    case C.Vmm{flags}:
      "vmm " ++ String.join(flags, " ")
    case C.Version{}:
      "version"
    case C.Help{msg}:
      "help " ++ msg
    case C.ListJson{}:
      "list json"
    case C.Describe{n, co, js}:
      "describe " ++ n ++ " " ++ Bool.show(co) ++ " " ++ Bool.show(js)
    case C.Logs{n, comp}:
      "logs " ++ n ++ " " ++ comp
    case C.Snapshot{n, path}:
      "snapshot " ++ n ++ " " ++ path
    case C.Restore{n, path}:
      "restore " ++ n ++ " " ++ path
    case C.SnapshotOpen{n, path}:
      "snapshot open " ++ n ++ " " ++ path
    case C.Exec{n, cmd}:
      "exec " ++ n ++ " " ++ String.join(cmd, " ")
    case C.Cache{a}:
      "cache " ++ a
    case C.Upgrade{n, p, cpu, mem, etcd, nodes}:
      "upgrade " ++ n
    case C.NodeAdd{n, c}:
      "node add " ++ n ++ " " ++ U32.show(c)
    case C.WithValues{c, f}:
      "values " ++ f
    case C.TokenCreate{n, e, k, c}:
      "token create " ++ n
    case C.TokenList{n, j}:
      "token list " ++ n
    case C.TokenDelete{n, i}:
      "token delete " ++ n ++ " " ++ i
    case C.NodeLoad{n, node, a}:
      "node load " ++ n ++ " " ++ node ++ " " ++ a
    case C.Certs{a, n}:
      "certs " ++ a ++ " " ++ n
    case C.Classic{c, k, ns}:
      "classic " ++ k ++ " " ++ ns
    case C.NoConnect{c}:
      "noconnect"
    case C.NodeDelete{n, node, d}:
      "node delete " ++ n ++ " " ++ node ++ " " ++ Bool.show(d)
    case C.AssetsPrune{d}:
      "assets prune " ++ Bool.show(d)
    case C.CachePrune{rs}:
      "cache prune " ++ String.join(rs, " ")

def T.parses(args: +List<String>, +want: String) -> Bool:
  String.eq(T.show(C.Cli.parse(args)), want)

def T.is(a: Bool, b: Bool) -> Bool:
  match a b:
    case True{} True{}:
      True{}
    case False{} False{}:
      True{}
    case _ _:
      False{}


# The connect/delete lines collapse every help message to "help".
def T.show_b(c: C.Cmd) -> String:
  match c:
    case C.Help{m}:
      "help"
    case _:
      T.show(c)

def T.check_args.go(+name: String, ok: Bool) -> String:
  match ok:
    case True{}:
      "PASS " ++ name
    case False{}:
      "FAIL " ++ name

def T.check_args(+name: String, args: +List<String>, +want: String) -> IO(Unit):
  IO.print(T.check_args.go(name, String.eq(T.show_b(C.Cli.parse(args)), want)))

def main() -> IO(Unit):
  do IO<Unit>:
    T.check("parse create demo", T.parses(["create", "demo"], "create demo 0 2 2048 False 0"))
    T.check("parse create demo --nodes 2 --backing-store etcd",
      T.parses(["create", "demo", "--nodes", "2", "--backing-store", "etcd"], "create demo 0 2 2048 True 2"))
    T.check("parse create Bad_Name",
      T.parses(["create", "Bad_Name"],
        "help invalid cluster name \"Bad_Name\": use lowercase letters, digits and '-' (at most 52)\n"))
    T.check("parse vmm --mem 512", T.parses(["vmm", "--mem", "512"], "vmm --mem 512"))
    T.check("parse list", T.parses(["list"], "list"))
    T.check("valid_name demo", T.is(C.Cli.valid_name("demo"), True{}))
    T.check("valid_name Bad_Name", T.is(C.Cli.valid_name("Bad_Name"), False{}))
    T.check("valid_name -demo", T.is(C.Cli.valid_name("-demo"), False{}))
    T.check("valid_name demo-", T.is(C.Cli.valid_name("demo-"), False{}))
    T.check("valid_name empty", T.is(C.Cli.valid_name(""), False{}))
    T.check("lan_ip 0", String.eq(C.Cli.lan_ip(0), "10.10.0.2"))
    T.check("lan_ip 1", String.eq(C.Cli.lan_ip(1), "10.10.0.3"))
    T.check("join_port 10001", U32.is_eq(C.Cli.join_port(10001), 20001))
    T.check("join_port stays clear of the kubelet range", U32.is_gt(C.Cli.join_port(12000), C.Cli.kubelet_port(11999)))
    T.check("join_endpoint", String.eq(C.Cli.join_endpoint(), "10.10.0.2:8443"))
    T.check("api_endpoint", String.eq(C.Cli.api_endpoint(), "10.10.0.2:6443"))
    T.check("a standalone VM forwards the API and the join server",
      String.eq(C.Cli.forwards(False{}, 11500), "127.0.0.1:11500:6443,127.0.0.1:21500:8443"))
    T.check("a classic VM forwards no join server",
      Bool.not(String.contains(C.Cli.forwards(True{}, 11500), ":8443")))
    T.check("worker_name", String.eq(C.Cli.worker_name("demo", 1), "demo-worker-1"))
    T.check_args("connect defaults", ["connect", "demo"], "connect demo False True")
    T.check_args("connect --print", ["connect", "demo", "--print"], "connect demo True True")
    T.check_args("connect --update-current=false", ["connect", "demo", "--update-current=false"], "connect demo False False")
    T.check_args("connect --print=false --update-current=true", ["connect", "demo", "--print=false", "--update-current=true"],
      "connect demo False True")
    T.check_args("connect unknown option", ["connect", "demo", "--bogus"], "help")
    T.check_args("delete defaults", ["delete", "demo"], "delete demo True")
    T.check_args("delete --delete-context=false", ["delete", "demo", "--delete-context=false"], "delete demo False")
    T.check_args("delete unknown option", ["delete", "demo", "--wait"], "help")
    T.check_args("connect bad name", ["connect", "Demo"], "help")
    T.check("snapshot create, no --format: the VM format",
      T.parses(["snapshot", "create", "demo", "/tmp/s.tar.gz"], "snapshot demo /tmp/s.tar.gz"))
    T.check("snapshot create --format vm",
      T.parses(["snapshot", "create", "demo", "file:///tmp/s.tar.gz", "--format", "vm"], "snapshot demo /tmp/s.tar.gz"))
    T.check("snapshot create --format open",
      T.parses(["snapshot", "create", "demo", "file:///tmp/s.tar.gz", "--format", "open"], "snapshot open demo /tmp/s.tar.gz"))
    T.check("snapshot create --format=open",
      T.parses(["snapshot", "create", "demo", "/tmp/s.tar.gz", "--format=open"], "snapshot open demo /tmp/s.tar.gz"))
    T.check("snapshot create --format=vm",
      T.parses(["snapshot", "create", "demo", "/tmp/s.tar.gz", "--format=vm"], "snapshot demo /tmp/s.tar.gz"))
    T.check("snapshot create --format raw",
      T.parses(["snapshot", "create", "demo", "/tmp/s.tar.gz", "--format", "raw"], "help vk8s snapshot: --format is open or vm, not \"raw\"\n"))
    T.check("snapshot create --format without a value",
      T.parses(["snapshot", "create", "demo", "/tmp/s.tar.gz", "--format"], "help vk8s snapshot: --format needs a value\n"))
    T.check("snapshot create --format open, then more",
      T.parses(["snapshot", "create", "demo", "/tmp/s.tar.gz", "--format", "open", "x"], "help vk8s snapshot: unexpected argument \"x\"\n"))
    T.check("snapshot create unknown option",
      T.parses(["snapshot", "create", "demo", "/tmp/s.tar.gz", "--bogus"], "help vk8s snapshot: unknown option --bogus\n"))
    T.check("snapshot create bad name",
      T.parses(["snapshot", "create", "Demo", "/tmp/s.tar.gz", "--format", "open"],
        "help invalid cluster name \"Demo\": use lowercase letters, digits and '-' (at most 52)\n"))
    T.check("snapshot create s3://",
      T.parses(["snapshot", "create", "demo", "s3://bucket/key", "--format", "open"], "help vk8s snapshot: s3:// is not supported yet (use a file path or file://)\n"))
    T.check("snapshot create oci://",
      T.parses(["snapshot", "create", "demo", "oci://ghcr.io/me/snap:v1"], "help vk8s snapshot: oci:// is not supported yet (use a file path or file://)\n"))
    T.check("snapshot create https://",
      T.parses(["snapshot", "create", "demo", "https://acct.blob.core.windows.net/c/s"], "help vk8s snapshot: https:// is not supported yet (use a file path or file://)\n"))
    T.check("snapshot create container://",
      T.parses(["snapshot", "create", "demo", "container:///data/s.tar.gz", "--format", "open"], "help vk8s snapshot: container:// is not supported yet (use a file path or file://)\n"))
    T.check("restore file://", T.parses(["restore", "demo2", "file:///tmp/s.tar.gz"], "restore demo2 /tmp/s.tar.gz"))
    T.check("restore bare path", T.parses(["restore", "demo2", "/tmp/s.tar.gz"], "restore demo2 /tmp/s.tar.gz"))
    T.check("restore oci://",
      T.parses(["restore", "demo2", "oci://ghcr.io/me/snap:v1"], "help vk8s restore: oci:// is not supported yet (use a file path or file://)\n"))
    T.check("restore s3://",
      T.parses(["restore", "demo2", "s3://bucket/key"], "help vk8s restore: s3:// is not supported yet (use a file path or file://)\n"))
    T.check("parse assets prune", T.parses(["assets", "prune"], "assets prune False"))
    T.check("parse assets prune --dry-run", T.parses(["assets", "prune", "--dry-run"], "assets prune True"))
    T.check_args("assets unknown command", ["assets", "list"], "help")
    T.check("assets_prune removes superseded releases only",
      String.eq(String.join(C.Cli.assets_prune(["v1.36.4-11112222", "v1.36.5-0a1b2c3d", "v1.36.6-69181a9a", "dev", ".fetch.Ab12Cd", "vx", "v1.36.6", "v1.36.5-0a1b2c3"],
        "v1.36.6-69181a9a", "v1.36.4-11112222", []), " "), "v1.36.5-0a1b2c3d"))
    T.check("assets_prune keeps what a running VM uses",
      String.eq(String.join(C.Cli.assets_prune(["v1.36.4-11112222", "v1.36.5-0a1b2c3d"], "v1.36.6-69181a9a", "",
        ["v1.36.4-11112222", "v1.36.5-0a1b2c3d"]), " "), ""))
    T.check("control plane VM gets the balloon last",
      String.eq(String.join(List.drop(&2, String, C.Cli.vmm_flags("/d", "/a", "demo", 10001, 2, 2048, False{}), 22n), " "),
        "--balloon auto"))
    T.check("worker VM gets the balloon last",
      String.eq(String.join(List.drop(&2, String, C.Cli.worker_flags("/d", "/n", "/a", "demo-worker-1", 1, "t", 2, 2048), 20n), " "),
        "--balloon auto"))
    T.check_args("cache prune names every registry", ["cache", "prune"], "cache prune docker.io registry.k8s.io ghcr.io quay.io")
    T.check_args("cache prune one registry", ["cache", "prune", "quay.io"], "cache prune quay.io")
    T.check_args("cache prune refuses a registry the cache does not serve", ["cache", "prune", "gcr.io"], "help")
    T.check_args("cache prune takes one registry at most", ["cache", "prune", "ghcr.io", "quay.io"], "help")
    T.check_args("cache status still parses", ["cache", "status"], "cache status")
    T.check("size_kib under 1 MiB", String.eq(C.Cli.size_kib(1023), "1023 KiB"))
    T.check("size_kib in MiB", String.eq(C.Cli.size_kib(1536), "1.5 MiB"))
    T.check("size_kib in GiB", String.eq(C.Cli.size_kib(3670016), "3.5 GiB"))
    T.check("du_kib skips other registries and bad lines",
      U32.is_eq(C.Cli.du_kib(["junk", "12\tdocker.io", "7\tghcr.io"], "ghcr.io"), 7))
    T.check("cache_sizes lists every registry and the total",
      String.eq(C.Cli.cache_sizes("2048\tdocker.io\n4\tregistry.k8s.io\n4\tghcr.io\n"),
        "  docker.io: 2.0 MiB\n  registry.k8s.io: 4 KiB\n  ghcr.io: 4 KiB\n  quay.io: 0 KiB\n  total: 2.0 MiB\n"))
    T.check("minus never wraps", U32.is_eq(C.Cli.minus(1, 5), 0))
    T.check("image cache VM gets the balloon last",
      String.eq(String.join(List.drop(&2, String, C.Cli.cache_flags("/c", "/a"), 20n), " "), "--balloon auto"))
    T.check("clone_gnu passes a path with a space as one argument",
      String.eq(String.join(C.Cli.clone_gnu("/a b/data.img", "/d/data.img"), "|"),
        "--reflink=auto|--sparse=always|/a b/data.img|/d/data.img"))
    T.check("clone_bsd is the APFS clone",
      String.eq(String.join(C.Cli.clone_bsd("/a b/data.img", "/d/data.img"), "|"), "-c|/a b/data.img|/d/data.img"))
    T.check("token expiry one hour on, UTC",
      String.eq(C.Cli.rfc3339_in_one_hour(1709210096), "2024-02-29T13:34:56Z"))
    T.check("rfc3339 in a zone east of UTC, leap day",
      String.eq(C.Cli.rfc3339_in(1709210096, "+0900"), "2024-02-29T21:34:56+09:00"))
    T.check("rfc3339 in a half-hour zone west of UTC",
      String.eq(C.Cli.rfc3339_in(1709210096, "-0530"), "2024-02-29T07:04:56-05:30"))
    T.check("rfc3339 in an unreadable zone is UTC",
      String.eq(C.Cli.rfc3339_in(1709210096, "CET"), "2024-02-29T12:34:56Z"))
    T.check("rfc1123z east of UTC, leap day",
      String.eq(C.Cli.rfc1123z(1709210096, "+0900"), "Thu, 29 Feb 2024 21:34:56 +0900"))
    T.check("rfc1123z west of UTC",
      String.eq(C.Cli.rfc1123z(1709210096, "-0530"), "Thu, 29 Feb 2024 07:04:56 -0530"))
    T.check("created_sh keeps CREATED",
      String.contains(C.Cli.created_sh(), "[ -n \"$c\" ] || c=$(stat -c %W"))
    T.check("preflight is quiet when nothing is missing", String.eq(C.Cli.preflight(["", " "]), ""))
    T.check("preflight names tar and curl",
      String.eq(C.Cli.preflight(["curl", "tar"]), "vk8s: missing on this host: curl, tar\n"))
    T.check("path_candidates of an empty PATH is the current directory",
      String.eq(String.join(C.Cli.path_candidates("", "tar"), "|"), "./tar"))
    T.check("path_candidates keeps a trailing empty entry",
      String.eq(String.join(C.Cli.path_candidates("/bin:", "tar"), "|"), "/bin/tar|./tar"))
    T.check("kvm_needed reads ostype with spaces around it",
      C.Cli.kvm_needed(True{}, " Linux \n"))
    T.check("kvm_needed is false on another kernel",
      Bool.not(C.Cli.kvm_needed(True{}, "Darwin\n")))
    T.check("sha256 check prefers shasum, falls back to sha256sum",
      String.contains(A.Assets.fetch_one_strict("http://h", "v", A.AssetFile{"Image.tgz", "abc"}), "else sha256sum -c --status; fi)"))
    T.check("manifest arch of uname -m on Linux x86_64 is amd64", String.eq(M.Manifest.arch(" x86_64 \n"), "amd64"))
    T.check("manifest arch of a FreeBSD-style amd64 is amd64", String.eq(M.Manifest.arch("amd64"), "amd64"))
    T.check("manifest arch of armv7l has no set", String.eq(M.Manifest.arch("armv7l"), ""))
    T.check("the arm64 set is the one Manifest.version names",
      String.eq(M.Manifest.version_for("arm64"), M.Manifest.version()))
    T.check("an unknown arch has no version", String.is_empty(M.Manifest.version_for("")))
    T.check("worker flags on amd64 name ttyS0 and no ttyAMA0",
      String.contains(String.join(C.Cli.arch_flags("amd64", C.Cli.worker_flags("/d", "/d/nodes/worker-1", "/a", "demo-worker-1", 1, "abcdef.0123456789abcdef", 2, 2048)), " "),
        "console=ttyS0 quiet panic=5 VK8S_ROLE=worker VK8S_NAME=demo-worker-1 VK8S_NODE_IP=10.10.0.3 VK8S_TOKEN=abcdef.0123456789abcdef VK8S_ARCH=amd64")
      && Bool.not(String.contains(String.join(C.Cli.arch_flags("amd64", C.Cli.worker_flags("/d", "/d/nodes/worker-1", "/a", "demo-worker-1", 1, "abcdef.0123456789abcdef", 2, 2048)), " "), "ttyAMA0")))
    T.check("control plane flags on amd64 keep classic words before VK8S_ARCH",
      String.contains(String.join(C.Cli.arch_flags("amd64", C.Cli.vmm_flags_x("/d", "/a", "demo", 10001, 2, 2048, False{}, C.Cli.classic_cmdline("ns"))), " "),
        "console=ttyS0 quiet panic=5 VK8S_NAME=demo VK8S_PORT=10001 VK8S_STORE=sqlite VK8S_MODE=classic VK8S_HOST_NAMESPACE=ns VK8S_ARCH=amd64"))
    T.check("a word that only starts like the console is left alone",
      String.eq(String.join(C.Cli.arch_flags("amd64", ["console=ttyAMA0x", "a"]), " "), "console=ttyAMA0x a"))
    # The Nodes a restore removes (vcluster ensureVClusterNodes: each node
    # found that the config does not name, in the order found).
    T.check("an open restore under a new name removes every Node of the snapshotted cluster",
      String.eq(String.join(C.Cli.restore_stale(True{}, ["d1", "d1-worker-1", "d1-worker-2", "joined", "d1c"], "d1c", []), " "), "d1 d1-worker-1 d1-worker-2 joined"))
    T.check("an open restore under the snapshot's name keeps its control plane's Node",
      String.eq(String.join(C.Cli.restore_stale(True{}, ["d1", "d1-worker-1"], "d1", []), " "), "d1-worker-1"))
    T.check("a VM restore removes only its own worker Nodes that it does not boot",
      String.eq(String.join(C.Cli.restore_stale(False{}, ["d1", "d1-worker-1", "d1-worker-2", "d1-worker-3", "joined"], "d1", [1, 3]), " "), "d1-worker-2"))
    T.check("every VM's kernel command line asks for power-efficient workqueues, the balloon flags stay last",
      String.eq(String.join(C.Cli.power_flags(["--mem", "2048", "--cmdline", "console=ttyAMA0 quiet panic=5 VK8S_NAME=demo", "--balloon", "auto"]), "|"),
        "--mem|2048|--cmdline|console=ttyAMA0 quiet panic=5 VK8S_NAME=demo workqueue.power_efficient=1|--balloon|auto"))
    T.check("a command line that sets workqueue.power_efficient already keeps its own",
      String.eq(String.join(C.Cli.power_flags(["--cmdline", "console=ttyS0 workqueue.power_efficient=0 VK8S_ARCH=amd64"]), "|"),
        "--cmdline|console=ttyS0 workqueue.power_efficient=0 VK8S_ARCH=amd64"))
    T.check("THP defaults to madvise even when a share names the parameter",
      String.eq(String.join(C.Cli.thp_flags(["--share", "/x/transparent_hugepage=never", "--cmdline", "console=ttyAMA0"]), "|"),
        "--share|/x/transparent_hugepage=never|--cmdline|console=ttyAMA0 transparent_hugepage=madvise"))
    T.check("respect an explicit THP setting at the start of the command line",
      String.eq(String.join(C.Cli.thp_flags(["--cmdline", "transparent_hugepage=always quiet"]), "|"),
        "--cmdline|transparent_hugepage=always quiet"))
    T.check("restore flags pass through THP tuning",
      String.eq(String.join(C.Cli.thp_flags(["--restore", "/d/snap"]), "|"), "--restore|/d/snap"))
    T.check("Go scheduling is opt-in and keeps the VM CPU count",
      String.eq(String.join(C.Cli.go_flags("1", ["--cpus", "2", "--cmdline", "quiet"]), "|"),
        "--cpus|2|--cmdline|quiet GOMAXPROCS=1"))
    T.check("Go scheduling keeps the explicit guest setting",
      String.eq(String.join(C.Cli.go_flags("1", ["--cmdline", "GOMAXPROCS=4 quiet"]), "|"),
        "--cmdline|GOMAXPROCS=4 quiet"))
    T.check("Go scheduling never forwards unrecognized settings",
      String.eq(String.join(C.Cli.go_flags("1 x=y", ["--cmdline", "quiet"]), "|"), "--cmdline|quiet"))
    T.check("Go scheduling leaves snapshot restore alone",
      String.eq(String.join(C.Cli.go_flags("1", ["--restore", "/d/snap"]), "|"), "--restore|/d/snap"))
    T.check("flags without a kernel command line pass unchanged",
      String.eq(String.join(C.Cli.power_flags(["--restore", "/d/snap", "--control", "/d/ctl.sock"]), "|"), "--restore|/d/snap|--control|/d/ctl.sock"))
    T.check("only the kernel command line decides: a path that names the parameter does not",
      String.eq(String.join(C.Cli.power_flags(["--share", "/x/workqueue.power_efficient=0", "--cmdline", "console=ttyAMA0"]), "|"),
        "--share|/x/workqueue.power_efficient=0|--cmdline|console=ttyAMA0 workqueue.power_efficient=1"))
    # The line the host appends to a VM's console log before each boot:
    # the guest assets' release (the name of their dir) and the time, as
    # Go's time.RFC3339 in UTC.
    T.check("boot mark: a release's assets",
      String.eq(C.Cli.boot_mark("/home/u/.vk8s/assets/v1.36.6-69181a9a", 1796282764), "=== vk8s v1.36.6-69181a9a: boot at 2026-12-03T07:26:04Z ===\n"))
    T.check("boot mark: a local build dir with a trailing slash",
      String.eq(C.Cli.boot_mark("/src/out/", 0), "=== vk8s out: boot at 1970-01-01T00:00:00Z ===\n"))
    # a home's ports (docs/ref/isolated-instances.md)
    T.check("default ports leave a VM's command line as it is",
      String.eq(C.Cli.cmdline_of(C.Cli.port_flags(PT.Ports.default(), ["--mem", "512", "--cmdline", "console=ttyAMA0 quiet VK8S_NAME=demo"])),
        "console=ttyAMA0 quiet VK8S_NAME=demo"))
    T.check("non-default ports go on a VM's command line",
      String.eq(C.Cli.cmdline_of(C.Cli.port_flags(PT.Ports{32100, 32110, 32200}, ["--cmdline", "console=ttyAMA0"])),
        "console=ttyAMA0 VK8S_CACHE_PORT=32100 VK8S_LAYERS_PORT=32110 VK8S_NODEHOST_PORT=32200"))
    T.check("cache forwards at 32100 reach the VM's 15001-15004",
      String.eq(C.Cli.cache_forwards_at(32100), "127.0.0.1:32100:15001,127.0.0.1:32101:15002,127.0.0.1:32102:15003,127.0.0.1:32103:15004"))
    T.check("cache status names the home's ports",
      String.starts_with(C.Cli.cache_status.v3(True{}, "", "/h/.vk8s/cache/store", 0, "/h/.vk8s/cache/data.img", 32100),
        "image cache: running on 127.0.0.1:32100-32103\n"))
