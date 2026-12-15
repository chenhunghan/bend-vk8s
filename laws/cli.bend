import Base
import ../src/cli/cli.bend as C
import ../src/guest/plan.bend as P
import ../src/cli/ports.bend as PT

# Spec for src/cli/cli.bend: the vk8s command line (vcluster's
# `vcluster ... --driver docker` verbs) and the cluster LAN's names.

# Cli.parse: argv without the program name.

# `create NAME` with every default: port 0 (picked later), 2 CPUs,
# 2048 MiB, SQLite (vcluster standalone's default backing store), no
# worker VMs.
law cli.parse.create:
  {C.Cli.parse(["create", "demo"]) == C.Create{"demo", 0, 2, 2048, False{}, 0} : C.Cmd}

law cli.parse.create_nodes_etcd:
  {C.Cli.parse(["create", "demo", "--nodes", "2", "--backing-store", "etcd"])
    == C.Create{"demo", 0, 2, 2048, True{}, 2} : C.Cmd}

# A name that is not a DNS label is refused with help.
law cli.parse.create_bad_name:
  {C.Cli.parse(["create", "Bad_Name"])
    == C.Help{"invalid cluster name \"Bad_Name\": use lowercase letters, digits and '-' (at most 52)\n"} : C.Cmd}

# `vmm` hands every later word to bend-vmm unchanged.
law cli.parse.vmm:
  {C.Cli.parse(["vmm", "--mem", "512"]) == C.Vmm{["--mem", "512"]} : C.Cmd}

law cli.parse.list:
  {C.Cli.parse(["list"]) == C.List{} : C.Cmd}

# Cli.valid_name: a DNS label, as vcluster's name pattern
# ^[a-z0-9]([-a-z0-9]*[a-z0-9])?$ (config/config.go, Name), and at most 52
# characters (vk8s's limit).

law cli.valid_name.plain:
  {C.Cli.valid_name("demo") == True{} : Bool}

law cli.valid_name.one_char:
  {C.Cli.valid_name("a") == True{} : Bool}

law cli.valid_name.dashes_digits:
  {C.Cli.valid_name("my-vcluster-1") == True{} : Bool}

law cli.valid_name.leading_digit:
  {C.Cli.valid_name("1abc") == True{} : Bool}

law cli.valid_name.empty:
  {C.Cli.valid_name("") == False{} : Bool}

law cli.valid_name.upper_underscore:
  {C.Cli.valid_name("Bad_Name") == False{} : Bool}

law cli.valid_name.leading_dash:
  {C.Cli.valid_name("-demo") == False{} : Bool}

law cli.valid_name.trailing_dash:
  {C.Cli.valid_name("demo-") == False{} : Bool}

law cli.valid_name.dot:
  {C.Cli.valid_name("a.b") == False{} : Bool}

law cli.valid_name.len_52:
  {C.Cli.valid_name("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa") == True{} : Bool}

law cli.valid_name.len_53:
  {C.Cli.valid_name("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa") == False{} : Bool}

# Cli.lan_ip: the control plane is 10.10.0.2, worker i is 10.10.0.(2+i).

law cli.lan_ip.control_plane:
  {C.Cli.lan_ip(0) == "10.10.0.2" : String}

law cli.lan_ip.worker_1:
  {C.Cli.lan_ip(1) == "10.10.0.3" : String}

law cli.lan_ip.worker_2:
  {C.Cli.lan_ip(2) == "10.10.0.4" : String}

# Cli.worker_name: NAME-worker-i.

law cli.worker_name.first:
  {C.Cli.worker_name("demo", 1) == "demo-worker-1" : String}

law cli.worker_name.tenth:
  {C.Cli.worker_name("demo", 10) == "demo-worker-10" : String}

# vcluster's docker-driver commands (cmd/vclusterctl/cmd: list.go --output
# table|json, describe.go --config-only and --output/-o, connect.go
# "-- COMMAND", snapshot create NAME URL, restore NAME URL).

law cli.list.json:
  {C.Cli.parse(["list", "--output", "json"]) == C.ListJson{} : C.Cmd}

law cli.list.table:
  {C.Cli.parse(["list", "--output", "table"]) == C.List{} : C.Cmd}

law cli.describe.plain:
  {C.Cli.parse(["describe", "demo"]) == C.Describe{"demo", False{}, False{}} : C.Cmd}

law cli.describe.config_only:
  {C.Cli.parse(["describe", "demo", "--config-only"]) == C.Describe{"demo", True{}, False{}} : C.Cmd}

law cli.describe.json:
  {C.Cli.parse(["describe", "demo", "-o", "json"]) == C.Describe{"demo", False{}, True{}} : C.Cmd}

law cli.connect.exec:
  {C.Cli.parse(["connect", "demo", "--", "kubectl", "get", "ns"]) == C.Exec{"demo", ["kubectl", "get", "ns"]} : C.Cmd}

law cli.snapshot.file_url:
  {C.Cli.parse(["snapshot", "create", "demo", "file:///tmp/s.tar.gz"]) == C.Snapshot{"demo", "/tmp/s.tar.gz"} : C.Cmd}

law cli.restore.path:
  {C.Cli.parse(["restore", "demo2", "/tmp/s.tar.gz"]) == C.Restore{"demo2", "/tmp/s.tar.gz"} : C.Cmd}

law cli.logs.component:
  {C.Cli.parse(["logs", "demo", "kube-apiserver"]) == C.Logs{"demo", "kube-apiserver"} : C.Cmd}

# `list --output json`: json.MarshalIndent of vcluster's ListVCluster
# (expected text from running encoding/json on the same values).

law cli.list_json.one:
  {C.Cli.list_json([C.Entry{"demo", "running", 1000, "2026-11-07T16:00:00+08:00", True{}}], 1300)
   == "[\n    {\n        \"Created\": \"2026-11-07T16:00:00+08:00\",\n        \"Name\": \"demo\",\n        \"Namespace\": \"vk8s\",\n        \"Version\": \"\",\n        \"Status\": \"running\",\n        \"AgeSeconds\": 300,\n        \"Connected\": true\n    }\n]\n" : String}

law cli.list_json.empty:
  {C.Cli.list_json([], 1300) == "[]\n" : String}

# `list`: the AGE column is HumanDuration of now - created.
law cli.list_table.age:
  {C.Cli.list_table([C.Entry{"demo", "running", 1000, "", True{}}], 1300)
   == "  \n    \u{1b}[32mNAME\u{1b}[0m | \u{1b}[32mSTATUS \u{1b}[0m | \u{1b}[32mCONNECTED\u{1b}[0m | \u{1b}[32mAGE\u{1b}[0m  \n  -------+---------+-----------+------\n    demo | running | True      | 5m   \n  \n" : String}

# Socket paths (sockaddr_un.sun_path is 104 bytes on macOS, NUL included).

law cli.paths_fit.home:
  {C.Cli.paths_fit("/Users/chh/.vk8s/clusters/demo") == True{} : Bool}

law cli.paths_fit.edge:
  {C.Cli.paths_fit("/Users/chh/.vk8s/clusters/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa") == True{} : Bool}

law cli.paths_fit.too_long:
  {C.Cli.paths_fit("/Users/chh/.vk8s/clusters/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa") == False{} : Bool}

law cli.node_dir:
  {C.Cli.node_dir("/h/.vk8s/clusters/demo", 2) == "/h/.vk8s/clusters/demo/nodes/worker-2" : String}

# The image cache VM.

law cli.cache.start:
  {C.Cli.parse(["cache", "start"]) == C.Cache{"start"} : C.Cmd}

law cli.cache.bad:
  {C.Cli.parse(["cache", "go"]) == C.Help{"usage: vk8s cache start|stop|status\n"} : C.Cmd}

# One bend-vmm --forward value, every registry's port from the loopback.
law cli.cache_forwards:
  {C.Cli.cache_forwards(P.Plan.mirrors())
   == "127.0.0.1:15001:15001,127.0.0.1:15002:15002,127.0.0.1:15003:15003,127.0.0.1:15004:15004" : String}

# vcluster create --upgrade (cmd/vclusterctl/cmd/create.go: a bare flag,
# anywhere among the options).
law cli.create.upgrade:
  {C.Cli.parse(["create", "demo", "--upgrade", "--nodes", "2"]) == C.Upgrade{"demo", 0, 2, 2048, False{}, 2} : C.Cmd}

# Nodes (vcluster node delete NODE, --drain default true; vk8s node add).

law cli.node.add_default:
  {C.Cli.parse(["node", "add", "demo"]) == C.NodeAdd{"demo", 1} : C.Cmd}

law cli.node.add_count:
  {C.Cli.parse(["node", "add", "demo", "--count", "3"]) == C.NodeAdd{"demo", 3} : C.Cmd}

law cli.node.delete:
  {C.Cli.parse(["node", "delete", "demo", "demo-worker-2"]) == C.NodeDelete{"demo", "demo-worker-2", True{}} : C.Cmd}

law cli.node.delete_no_drain:
  {C.Cli.parse(["node", "delete", "demo", "demo-worker-2", "--drain=false"]) == C.NodeDelete{"demo", "demo-worker-2", False{}} : C.Cmd}

# Worker indices need not be dense: new ones go after the highest.
law cli.workers.next:
  {C.Cli.workers_next(C.Cli.workers_of("1 4"), 2) == [5, 6] : List<&2, U32>}

law cli.workers.drop:
  {C.Cli.workers_show(C.Cli.workers_drop(C.Cli.workers_of("1 2 4"), 2)) == "1 4" : String}

law cli.workers.upto:
  {C.Cli.workers_show(C.Cli.workers_upto(3)) == "1 2 3" : String}

law cli.worker_index:
  {C.Cli.worker_index("demo", "demo-worker-12") == Some{12} : Maybe<&2, U32>}

law cli.worker_index.other:
  {C.Cli.worker_index("demo", "demo") == None{} : Maybe<&2, U32>}

# Bootstrap tokens from the guest (security review F4), kubeadm's pattern
# [a-z0-9]{6}.[a-z0-9]{16}.

law cli.token_ok.valid:
  {C.Cli.token_ok("abcdef.0123456789abcdef") == True{} : Bool}

law cli.token_ok.shell:
  {C.Cli.token_ok("abcdef.0123456789abcde;") == False{} : Bool}

law cli.token_ok.short:
  {C.Cli.token_ok("abcde.0123456789abcdef") == False{} : Bool}

# vk8s node add's short-lived join token, encoded as kubeadm encodes a
# BootstrapToken (cmd/kubeadm/app/apis/bootstraptoken/v1 ToSecret, the
# cluster-bootstrap key names).
law cli.token_secret:
  {C.Cli.token_secret("abcdef", "0123456789abcdef", "2026-11-07T12:00:00Z")
   == "apiVersion: v1\nkind: Secret\nmetadata:\n  name: bootstrap-token-abcdef\n  namespace: kube-system\ntype: bootstrap.kubernetes.io/token\nstringData:\n  token-id: abcdef\n  token-secret: 0123456789abcdef\n  expiration: 2026-11-07T12:00:00Z\n  usage-bootstrap-authentication: \"true\"\n  usage-bootstrap-signing: \"true\"\n  auth-extra-groups: system:bootstrappers:kubeadm:default-node-token\n" : String}

# vcluster create --connect (default true; pkg/cli/flags/create/create.go)
# and --restore URL.
law cli.create.no_connect:
  {C.Cli.parse(["create", "demo", "--connect=false", "--nodes", "1"]) == C.NoConnect{C.Create{"demo", 0, 2, 2048, False{}, 1}} : C.Cmd}

law cli.create.connect_default:
  {C.Cli.parse(["create", "demo", "--nodes", "1"]) == C.Create{"demo", 0, 2, 2048, False{}, 1} : C.Cmd}

law cli.create.restore:
  {C.Cli.parse(["create", "demo", "--restore", "file:///tmp/s.tgz"]) == C.Restore{"demo", "/tmp/s.tgz"} : C.Cmd}

# Classic mode: vcluster's default host namespace is vcluster-NAME
# (pkg/cli/create_helm.go).
law cli.create.classic_default_ns:
  {C.Cli.parse(["create", "demo", "--host-kubeconfig", "/k"]) == C.Classic{C.Create{"demo", 0, 2, 2048, False{}, 0}, "/k", "vcluster-demo"} : C.Cmd}

law cli.create.classic_ns:
  {C.Cli.parse(["create", "demo", "--host-kubeconfig", "/k", "--host-namespace", "team-a"]) == C.Classic{C.Create{"demo", 0, 2, 2048, False{}, 0}, "/k", "team-a"} : C.Cmd}

# vcluster certs rotate NAME / certs check NAME.
law cli.certs.rotate:
  {C.Cli.parse(["certs", "rotate", "demo"]) == C.Certs{"rotate", "demo"} : C.Cmd}

law cli.certs.bad:
  {C.Cli.parse(["certs", "renew", "demo"]) == C.Help{"usage: vk8s certs rotate|check NAME\n"} : C.Cmd}

# vcluster node load-image NODE --archive F (--image needs Docker).
law cli.node.load_archive:
  {C.Cli.parse(["node", "load-image", "demo", "demo-worker-1", "--archive", "/tmp/app.tar"]) == C.NodeLoad{"demo", "demo-worker-1", "/tmp/app.tar"} : C.Cmd}

law cli.certs.rotate_ca:
  {C.Cli.parse(["certs", "rotate-ca", "demo"]) == C.Certs{"rotate-ca", "demo"} : C.Cmd}

# vcluster token create|list|delete (cmd/vclusterctl/cmd/token): --expires
# defaults to 1h; --kubeadm, --control-plane; list --output table|json.
law cli.token.create_default:
  {C.Cli.parse(["token", "create", "demo"]) == C.TokenCreate{"demo", "1h", False{}, False{}} : C.Cmd}

law cli.token.create_flags:
  {C.Cli.parse(["token", "create", "demo", "--expires", "24h", "--kubeadm"]) == C.TokenCreate{"demo", "24h", True{}, False{}} : C.Cmd}

law cli.token.list_json:
  {C.Cli.parse(["token", "list", "demo", "--output", "json"]) == C.TokenList{"demo", True{}} : C.Cmd}

law cli.token.delete:
  {C.Cli.parse(["token", "delete", "demo", "abcdef"]) == C.TokenDelete{"demo", "abcdef"} : C.Cmd}

# vcluster create -f/--values FILE.
law cli.create.values:
  {C.Cli.parse(["create", "demo", "-f", "vcluster.yaml", "--nodes", "1"]) == C.WithValues{C.Create{"demo", 0, 2, 2048, False{}, 1}, "vcluster.yaml"} : C.Cmd}

# Proposed: classic mode's extra forwards (vk8s design, not vcluster's: the
# VM is outside the host network). Konnectivity's agent port and the fake
# kubelet sit on 13000.. and 16000.. at the API port's offset.
law cli.konn_port:
  {C.Cli.konn_port(10001) == 14001 : U32}
law cli.kubelet_port:
  {C.Cli.kubelet_port(12999) == 16999 : U32}
law cli.classic_forwards.on:
  {C.Cli.classic_forwards(True{}, 10001) == ",127.0.0.1:14001:8132,127.0.0.1:17001:10250" : String}
law cli.classic_forwards.off:
  for p: U32
  {C.Cli.classic_forwards(False{}, p) == "" : String}
law cli.konn_name:
  {C.Cli.konn_name("vc") == "vc-konnectivity" : String}


# Proposed: the standalone join server's forward (vk8s design, not
# vcluster's, which serves the API and /node/join on one port 8443). The
# guest's 8443 sits on host port 19000 plus the API port's offset in
# 10000..12999, so 19000..21999, clear of classic's 13000.. and 16000..
# ranges. The printed curl command is for nodes on the VM LAN.
law cli.join_port:
  {C.Cli.join_port(10001) == 20001 : U32}
law cli.join_port.low:
  {C.Cli.join_port(12000) == 19000 : U32}
law cli.join_port.high:
  {C.Cli.join_port(11999) == 21999 : U32}
law cli.forwards.standalone:
  {C.Cli.forwards(False{}, 10001) == "127.0.0.1:10001:6443,127.0.0.1:20001:8443" : String}
law cli.forwards.classic:
  {C.Cli.forwards(True{}, 10001) == "127.0.0.1:10001:6443,127.0.0.1:14001:8132,127.0.0.1:17001:10250" : String}
law cli.join_endpoint:
  {C.Cli.join_endpoint() == "10.10.0.2:8443" : String}
law cli.api_endpoint:
  {C.Cli.api_endpoint() == "10.10.0.2:6443" : String}

# Proposed: the opt-in open-format snapshot (docs/ref/snapshot-decisions.md
# D1, D3). Without --format, and with --format vm, `snapshot create` stays
# the VM-level snapshot (cli.snapshot.file_url above); --format open writes
# vcluster's archive (pkg/snapshot). Phase one reads and writes local
# files only: vcluster's other schemes (pkg/snapshot/options.go: oci, s3,
# container, https) are refused with an error that names the scheme.
# The messages are vk8s design.
law cli.snapshot.open:
  {C.Cli.parse(["snapshot", "create", "demo", "file:///tmp/s.tar.gz", "--format", "open"])
    == C.SnapshotOpen{"demo", "/tmp/s.tar.gz"} : C.Cmd}
law cli.snapshot.open_eq:
  {C.Cli.parse(["snapshot", "create", "demo", "/tmp/s.tar.gz", "--format=open"])
    == C.SnapshotOpen{"demo", "/tmp/s.tar.gz"} : C.Cmd}
law cli.snapshot.vm:
  {C.Cli.parse(["snapshot", "create", "demo", "file:///tmp/s.tar.gz", "--format", "vm"])
    == C.Snapshot{"demo", "/tmp/s.tar.gz"} : C.Cmd}
law cli.snapshot.bad_format:
  {C.Cli.parse(["snapshot", "create", "demo", "/tmp/s.tar.gz", "--format", "raw"])
    == C.Help{"vk8s snapshot: --format is open or vm, not \"raw\"\n"} : C.Cmd}
law cli.snapshot.format_no_value:
  {C.Cli.parse(["snapshot", "create", "demo", "/tmp/s.tar.gz", "--format"])
    == C.Help{"vk8s snapshot: --format needs a value\n"} : C.Cmd}
law cli.snapshot.unknown_option:
  {C.Cli.parse(["snapshot", "create", "demo", "/tmp/s.tar.gz", "--bogus"])
    == C.Help{"vk8s snapshot: unknown option --bogus\n"} : C.Cmd}
law cli.snapshot.s3:
  {C.Cli.parse(["snapshot", "create", "demo", "s3://bucket/key", "--format", "open"])
    == C.Help{"vk8s snapshot: s3:// is not supported yet (use a file path or file://)\n"} : C.Cmd}
law cli.snapshot.oci:
  {C.Cli.parse(["snapshot", "create", "demo", "oci://ghcr.io/me/snap:v1", "--format", "open"])
    == C.Help{"vk8s snapshot: oci:// is not supported yet (use a file path or file://)\n"} : C.Cmd}
law cli.snapshot.https:
  {C.Cli.parse(["snapshot", "create", "demo", "https://acct.blob.core.windows.net/c/s.tar.gz"])
    == C.Help{"vk8s snapshot: https:// is not supported yet (use a file path or file://)\n"} : C.Cmd}
law cli.snapshot.container:
  {C.Cli.parse(["snapshot", "create", "demo", "container:///data/s.tar.gz"])
    == C.Help{"vk8s snapshot: container:// is not supported yet (use a file path or file://)\n"} : C.Cmd}
# restore takes no --format (D2: it reads the archive's first entry).
law cli.restore.file_url:
  {C.Cli.parse(["restore", "demo2", "file:///tmp/s.tar.gz"]) == C.Restore{"demo2", "/tmp/s.tar.gz"} : C.Cmd}
law cli.restore.s3:
  {C.Cli.parse(["restore", "demo2", "s3://bucket/key"])
    == C.Help{"vk8s restore: s3:// is not supported yet (use a file path or file://)\n"} : C.Cmd}

# Proposed: vk8s assets prune [--dry-run] (vk8s design, docs/STATUS.md known
# divergences; vcluster has no equivalent). Of the dirs in ~/.vk8s/assets
# it removes release versions (scripts/release-assets.sh names them
# vK8S-HASH: "v", a digit, and "-" with 8 hex digits last) that are not the
# version this binary pins (Manifest.version), not the dir VK8S_ASSETS
# names, and not the assets of a running VM. Local builds (scripts/guest/
# build.sh installs v1.36.6, or dev) and download staging dirs (.fetch.*)
# stay.
law cli.assets.prune:
  {C.Cli.parse(["assets", "prune"]) == C.AssetsPrune{False{}} : C.Cmd}
law cli.assets.prune_dry_run:
  {C.Cli.parse(["assets", "prune", "--dry-run"]) == C.AssetsPrune{True{}} : C.Cmd}
law cli.assets.bad:
  {C.Cli.parse(["assets", "rm"]) == C.Help{"usage: vk8s assets prune [--dry-run]\n"} : C.Cmd}
law cli.assets_prune.superseded:
  {C.Cli.assets_prune(["v1.36.5-0a1b2c3d", "v1.36.6-69181a9a", "dev", ".fetch.Ab12Cd"], "v1.36.6-69181a9a", "", [])
    == ["v1.36.5-0a1b2c3d"] : +List<String>}
law cli.assets_prune.in_use:
  {C.Cli.assets_prune(["v1.36.5-0a1b2c3d", "v1.36.4-11112222"], "v1.36.6-69181a9a", "", ["v1.36.5-0a1b2c3d"])
    == ["v1.36.4-11112222"] : +List<String>}
law cli.assets_prune.override:
  {C.Cli.assets_prune(["v1.36.5-0a1b2c3d"], "v1.36.6-69181a9a", "v1.36.5-0a1b2c3d", []) == [] : +List<String>}
law cli.assets_prune.pinned_only:
  {C.Cli.assets_prune(["v1.36.6-69181a9a"], "v1.36.6-69181a9a", "", []) == [] : +List<String>}
law cli.assets_prune.local_build:
  {C.Cli.assets_prune(["v1.36.6", "v1.36.5-0a1b2c3d", "v1.36.5-0A1B2C3D"], "v1.36.6-69181a9a", "", []) == ["v1.36.5-0a1b2c3d"] : +List<String>}
# Proposed: memory give-back (vk8s design with bend-vmm e4b1bdf,
# docs/ref/footprint-decisions.md M1). Every VM, the control plane, the
# workers and the image cache, gets bend-vmm's virtio-balloon, after its
# other flags. Amended 2026-11-15 with the user's approval (was
# free-page-reporting): bend-vmm ea30ce3's automatic balloon (stats-driven
# inflate/deflate plus free page reporting), its default mode.
law cli.balloon_flags:
  {C.Cli.balloon_flags() == ["--balloon", "auto"] : +List<String>}
law cli.vmm_flags.balloon:
  {List.drop(&2, String, C.Cli.vmm_flags("/d", "/a", "demo", 10001, 2, 2048, False{}), 22n) == ["--balloon", "auto"] : +List<String>}
law cli.worker_flags.balloon:
  {List.drop(&2, String, C.Cli.worker_flags("/d", "/d/nodes/worker-1", "/a", "demo-worker-1", 1, "abcdef.0123456789abcdef", 2, 2048), 20n)
    == ["--balloon", "auto"] : +List<String>}
law cli.cache_flags.balloon:
  {List.drop(&2, String, C.Cli.cache_flags("/c", "/a"), 20n) == ["--balloon", "auto"] : +List<String>}
# Proposed: the snapshot decides the backing store (vk8s design,
# docs/ref/snapshot-decisions.md D15; vcluster has no equivalent). An open
# etcd archive restores into embedded etcd and a key/value archive into
# kine, and C.Restore carries no store. So `create --restore` and
# `restore` refuse --backing-store instead of ignoring it.
law cli.create.restore_backing_store:
  {C.Cli.parse(["create", "demo", "--restore", "/tmp/s.tgz", "--backing-store", "etcd"])
    == C.Help{"vk8s create: --backing-store cannot be combined with --restore; the snapshot decides the backing store\n"} : C.Cmd}
law cli.create.backing_store_restore:
  {C.Cli.parse(["create", "demo", "--backing-store", "sqlite", "--connect=false", "--restore", "file:///tmp/s.tgz"])
    == C.Help{"vk8s create: --backing-store cannot be combined with --restore; the snapshot decides the backing store\n"} : C.Cmd}
law cli.restore.backing_store:
  {C.Cli.parse(["restore", "demo2", "/tmp/s.tgz", "--backing-store", "etcd"])
    == C.Help{"vk8s restore: --backing-store cannot be combined with restore; the snapshot decides the backing store\n"} : C.Cmd}
# Proposed: portable host copies (docs/ref/explore-linux-hosts.md, Phase 1
# and D3; vcluster has no equivalent). One copy-on-write copy for disk
# images and archives, run as cp with an argument list (no shell): GNU cp
# first, which reflinks where the file system can and keeps holes; BSD cp
# rejects --reflink, so macOS then clones with APFS cp -c as before.
law cli.clone_gnu.args:
  {C.Cli.clone_gnu("/a b/data.img", "/d/data.img")
    == ["--reflink=auto", "--sparse=always", "/a b/data.img", "/d/data.img"] : +List<String>}
law cli.clone_bsd.args:
  {C.Cli.clone_bsd("/a b/data.img", "/d/data.img") == ["-c", "/a b/data.img", "/d/data.img"] : +List<String>}
# Proposed: dates are rendered in Bend (no BSD `date -r` or `date -v`). A
# bootstrap token of `node add` expires one hour after now, in time.RFC3339
# UTC. Expected values are Go's reference time (time package docs: Unix
# 1136239445 is "Mon Jan 2 15:04:05 MST 2006", MST = -0700).
law cli.rfc3339_in_one_hour:
  {C.Cli.rfc3339_in_one_hour(1136239445) == "2006-01-02T23:04:05Z" : String}
# describe's Created line (vcluster pkg/cli/describe_docker.go:41,
# time.RFC1123Z = "Mon, 02 Jan 2006 15:04:05 -0700"), in the zone that
# `date +%z` prints.
law cli.created_text:
  {C.Cli.rfc1123z(1136239445, "-0700") == "Mon, 02 Jan 2006 15:04:05 -0700" : String}
law cli.created_text.utc:
  {C.Cli.rfc1123z(1136239445, "+0000") == "Mon, 02 Jan 2006 22:04:05 +0000" : String}
# list's Created (time.RFC3339 = "2006-01-02T15:04:05Z07:00": Z when the
# offset is zero).
law cli.created_rfc3339:
  {C.Cli.rfc3339_in(1136239445, "-0700") == "2006-01-02T15:04:05-07:00" : String}
law cli.created_rfc3339.utc:
  {C.Cli.rfc3339_in(1136239445, "+0000") == "2006-01-02T22:04:05Z" : String}
# A cluster without CREATED takes its directory's birth time: GNU stat
# first (BSD stat rejects -c), then BSD stat -f %B.
law cli.created_sh.gnu_first:
  {String.contains(C.Cli.created_sh(), "c=$(stat -c %W \"$d\" 2>/dev/null) || c=$(stat -f %B \"$d\")") == True{} : Bool}
# Proposed: a preflight names every missing host tool (D4 a: nc from
# netcat-openbsd), and /dev/kvm for the VM backend on Linux.
law cli.preflight.names_missing:
  {C.Cli.preflight(["nc", "kubectl", "/dev/kvm"])
    == "vk8s: missing on this host: nc (netcat-openbsd: vk8s uses nc -U), kubectl, /dev/kvm (read and write access: sudo usermod -aG kvm \"$USER\", then log in again)\n" : String}
law cli.preflight.none:
  {C.Cli.preflight([]) == "" : String}
# The preflight runs in Bend, with no shell: each tool is looked up in
# every PATH entry (an empty entry is the current directory, as POSIX
# says), and /dev/kvm must open for reading and writing on Linux only
# (/proc/sys/kernel/ostype reads "Linux"; macOS has no /proc and uses
# Hypervisor.framework).
law cli.preflight_tools:
  {C.Cli.preflight_tools() == ["nc", "curl", "kubectl", "tar"] : +List<String>}
law cli.path_candidates:
  {C.Cli.path_candidates("/usr/local/bin::/usr/bin", "nc")
    == ["/usr/local/bin/nc", "./nc", "/usr/bin/nc"] : +List<String>}
law cli.kvm_needed.linux:
  {C.Cli.kvm_needed(True{}, "Linux\n") == True{} : Bool}
law cli.kvm_needed.macos:
  {C.Cli.kvm_needed(True{}, "") == False{} : Bool}
law cli.kvm_needed.no_vm:
  {C.Cli.kvm_needed(False{}, "Linux\n") == False{} : Bool}
# Proposed: per-role asset sets (docs/ref/footprint-decisions.md D1). With
# a per-role assets dir, each VM's --disk is base.img (/dev/vda), its data
# disk (/dev/vdb), then one read-only, nocache disk per set of its role,
# and its kernel command line names the sets (VK8S_SETS) in that order.
# The flag count before --balloon stays as cli.*_flags.balloon pin it.
law cli.disks_v3:
  {C.Cli.disks_v3("/a", "/d/data.img", ["node", "control-plane"])
    == "/a/base.img:ro:nocache,/d/data.img,/a/node.img:ro:nocache,/a/control-plane.img:ro:nocache" : String}
law cli.sets_word:
  {C.Cli.sets_word(["node", "control-plane"]) == " VK8S_SETS=node,control-plane" : String}
law cli.role_flags.off:
  for f: +List<String>
  for a: String
  for d: String
  for s: +List<String>
  {C.Cli.role_flags(False{}, f, a, d, s) == f : +List<String>}
law cli.role_flags.worker_disk:
  {List.take(&2, String, List.drop(&2, String, C.Cli.role_flags(True{},
      C.Cli.worker_flags("/d", "/d/nodes/worker-1", "/a", "demo-worker-1", 1, "abcdef.0123456789abcdef", 2, 2048),
      "/a", "/d/nodes/worker-1/data.img", ["node"]), 4n), 2n)
    == ["--disk", "/a/base.img:ro:nocache,/d/nodes/worker-1/data.img,/a/node.img:ro:nocache"] : +List<String>}
law cli.role_flags.worker_cmdline:
  {List.drop(&2, String, C.Cli.role_flags(True{},
      C.Cli.worker_flags("/d", "/d/nodes/worker-1", "/a", "demo-worker-1", 1, "abcdef.0123456789abcdef", 2, 2048),
      "/a", "/d/nodes/worker-1/data.img", ["node"]), 18n)
    == ["--cmdline", "console=ttyAMA0 quiet panic=5 VK8S_ROLE=worker VK8S_NAME=demo-worker-1 VK8S_NODE_IP=10.10.0.3 VK8S_TOKEN=abcdef.0123456789abcdef VK8S_SETS=node",
        "--balloon", "auto"] : +List<String>}
law cli.role_flags.cache:
  {List.drop(&2, String, C.Cli.role_flags(True{}, C.Cli.cache_flags("/c", "/a"), "/a", "/c/data.img", ["cache"]), 18n)
    == ["--cmdline", "console=ttyAMA0 quiet panic=5 VK8S_ROLE=cache VK8S_NAME=vk8s-cache VK8S_SETS=cache", "--balloon", "auto"] : +List<String>}
law cli.role_flags.vmm_balloon:
  {List.drop(&2, String, C.Cli.role_flags(True{}, C.Cli.vmm_flags("/d", "/a", "demo", 10001, 2, 2048, False{}), "/a", "/d/data.img",
      ["node", "control-plane"]), 22n) == ["--balloon", "auto"] : +List<String>}
law cli.cp_role.classic:
  {C.Cli.cp_role(" VK8S_MODE=classic VK8S_HOST_NAMESPACE=vcluster-demo") == "classic" : String}
law cli.cp_role.standalone:
  {C.Cli.cp_role("") == "standalone" : String}

# Proposed: the kernel command line per arch (docs/ref/explore-linux-
# hosts.md Phase 2). bend-vmm's README: an x86_64 guest's serial console
# is COM1 (console=ttyS0); arm64's is the PL011 (ttyAMA0), which the flag
# builders write. On amd64 the command line names ttyS0 and adds
# VK8S_ARCH=amd64 (the guest's image import platform, laws/plan.bend
# plan.arch_args.*). The flag order stays, so the balloon laws above hold
# for both arches. arm64 flags pass unchanged.
law cli.arch_flags.amd64:
  {C.Cli.arch_flags("amd64", ["--cpus", "1", "--cmdline", "console=ttyAMA0 quiet panic=5 VK8S_ROLE=cache VK8S_NAME=vk8s-cache", "--balloon", "auto"])
    == ["--cpus", "1", "--cmdline", "console=ttyS0 quiet panic=5 VK8S_ROLE=cache VK8S_NAME=vk8s-cache VK8S_ARCH=amd64", "--balloon", "auto"] : +List<String>}
law cli.arch_flags.arm64:
  {C.Cli.arch_flags("arm64", C.Cli.cache_flags("/c", "/a")) == C.Cli.cache_flags("/c", "/a") : +List<String>}
law cli.arch_flags.unknown:
  {C.Cli.arch_flags("", C.Cli.cache_flags("/c", "/a")) == C.Cli.cache_flags("/c", "/a") : +List<String>}
law cli.arch_flags.vmm_balloon_last:
  {List.drop(&2, String, C.Cli.arch_flags("amd64", C.Cli.vmm_flags("/d", "/a", "demo", 10001, 2, 2048, False{})), 22n) == ["--balloon", "auto"] : +List<String>}
law cli.arch_flags.worker_balloon_last:
  {List.drop(&2, String, C.Cli.arch_flags("amd64", C.Cli.worker_flags("/d", "/d/nodes/worker-1", "/a", "demo-worker-1", 1, "abcdef.0123456789abcdef", 2, 2048)), 20n)
    == ["--balloon", "auto"] : +List<String>}
# Proposed: per-arch role sets. A VM's role sets go on top of its arch's
# command line: on amd64 the --cmdline value names ttyS0, then
# VK8S_ARCH=amd64, then VK8S_SETS; the disks are the role's; the balloon
# flags stay last.
law cli.role_flags.amd64_cache_cmdline:
  {List.drop(&2, String, C.Cli.role_flags(True{}, C.Cli.arch_flags("amd64", C.Cli.cache_flags("/c", "/a")), "/a", "/c/data.img", ["cache"]), 18n)
    == ["--cmdline", "console=ttyS0 quiet panic=5 VK8S_ROLE=cache VK8S_NAME=vk8s-cache VK8S_ARCH=amd64 VK8S_SETS=cache", "--balloon", "auto"] : +List<String>}
law cli.role_flags.amd64_cache_disk:
  {List.take(&2, String, List.drop(&2, String, C.Cli.role_flags(True{}, C.Cli.arch_flags("amd64", C.Cli.cache_flags("/c", "/a")), "/a", "/c/data.img", ["cache"]), 4n), 2n)
    == ["--disk", "/a/base.img:ro:nocache,/c/data.img,/a/cache.img:ro:nocache"] : +List<String>}
# Proposed: VK8S_WAIT_SCALE (vk8s design, not vcluster's): how many times
# longer vk8s waits for its VMs (boot, join, the image cache, guest
# requests, the API after a rotation). A whole number from 1 to 100;
# anything else, unset included, is 1. CI's emulated KVM host (QEMU TCG
# with EL2, docs/GOAL.md section 8) runs the guests tens of times slower
# than KVM.
law cli.wait_scale.unset:
  {C.Cli.wait_scale("") == 1 : U32}
law cli.wait_scale.eight:
  {C.Cli.wait_scale("8") == 8 : U32}
law cli.wait_scale.max:
  {C.Cli.wait_scale("100") == 100 : U32}
law cli.wait_scale.zero:
  {C.Cli.wait_scale("0") == 1 : U32}
law cli.wait_scale.too_big:
  {C.Cli.wait_scale("101") == 1 : U32}
law cli.wait_scale.word:
  {C.Cli.wait_scale("slow") == 1 : U32}
law cli.wait_tries.unset:
  {C.Cli.wait_tries(360n, "") == 360n : Nat}
law cli.wait_tries.scaled:
  {C.Cli.wait_tries(120n, "8") == 960n : Nat}
# Proposed: a scale other than 1 goes on each VM's kernel command line as
# VK8S_WAIT_SCALE, so PID 1 scales the guest plan's waits (WaitTcp,
# WaitFile, the default endpoints' retries) by the same factor. Scale 1,
# unset or invalid, adds nothing. The flags keep their order.
law cli.scale_flags.unset:
  {List.drop(&2, String, C.Cli.scale_flags("", C.Cli.cache_flags("/c", "/a")), 18n)
    == ["--cmdline", "console=ttyAMA0 quiet panic=5 VK8S_ROLE=cache VK8S_NAME=vk8s-cache", "--balloon", "auto"] : +List<String>}
law cli.scale_flags.scaled:
  {List.drop(&2, String, C.Cli.scale_flags("20", C.Cli.cache_flags("/c", "/a")), 18n)
    == ["--cmdline", "console=ttyAMA0 quiet panic=5 VK8S_ROLE=cache VK8S_NAME=vk8s-cache VK8S_WAIT_SCALE=20", "--balloon", "auto"] : +List<String>}
law cli.scale_flags.word:
  {List.drop(&2, String, C.Cli.scale_flags("slow", C.Cli.cache_flags("/c", "/a")), 18n)
    == ["--cmdline", "console=ttyAMA0 quiet panic=5 VK8S_ROLE=cache VK8S_NAME=vk8s-cache", "--balloon", "auto"] : +List<String>}
law cli.scale_flags.amd64:
  {List.drop(&2, String, C.Cli.arch_flags("amd64", C.Cli.scale_flags("20", C.Cli.cache_flags("/c", "/a"))), 18n)
    == ["--cmdline", "console=ttyS0 quiet panic=5 VK8S_ROLE=cache VK8S_NAME=vk8s-cache VK8S_WAIT_SCALE=20 VK8S_ARCH=amd64", "--balloon", "auto"] : +List<String>}
# Proposed: vk8s cache prune [REGISTRY] and cache status (vk8s design;
# vcluster has no image cache). User decision 2026-11-17: no size cap;
# the user prunes. A registry the cache serves, or none for all of them.
law cli.cache.prune.all:
  {C.Cli.parse(["cache", "prune"]) == C.CachePrune{["docker.io", "registry.k8s.io", "ghcr.io", "quay.io"]} : C.Cmd}
law cli.cache.prune.one:
  {C.Cli.parse(["cache", "prune", "registry.k8s.io"]) == C.CachePrune{["registry.k8s.io"]} : C.Cmd}
law cli.cache.prune.unknown:
  {C.Cli.parse(["cache", "prune", "gcr.io"])
    == C.Help{"vk8s cache prune: unknown registry \"gcr.io\" (use docker.io, registry.k8s.io, ghcr.io or quay.io)\n"} : C.Cmd}
law cli.cache.prune.two:
  {C.Cli.parse(["cache", "prune", "ghcr.io", "quay.io"])
    == C.Help{"usage: vk8s cache prune [docker.io|registry.k8s.io|ghcr.io|quay.io]\n"} : C.Cmd}
law cli.cache.status:
  {C.Cli.parse(["cache", "status"]) == C.Cache{"status"} : C.Cmd}
# The host request (P.Plan.cache_prune reads it).
law cli.cache.prune.action:
  {C.Cli.cache_prune_action(["docker.io", "quay.io"]) == "cache-prune:docker.io,quay.io" : String}
# Sizes in KiB (du -k), shown to a tenth, rounded down.
law cli.size_kib.kib:
  {C.Cli.size_kib(1023) == "1023 KiB" : String}
law cli.size_kib.mib:
  {C.Cli.size_kib(1536) == "1.5 MiB" : String}
law cli.size_kib.gib:
  {C.Cli.size_kib(1572864) == "1.5 GiB" : String}
# A du -sk line is "KiB<TAB>name".
law cli.du_kib:
  {C.Cli.du_kib(["12\tdocker.io", "7\tghcr.io"], "ghcr.io") == 7 : U32}
law cli.du_kib.none:
  {C.Cli.du_kib(["12\tdocker.io"], "quay.io") == 0 : U32}
# data.img can grow while a cluster pulls: the freed size never wraps.
law cli.minus.under:
  {C.Cli.minus(1, 5) == 0 : U32}
# cache status of a cache that has not measured yet: the state, the
# allocated size of data.img and the expiry. distribution v3.1.2 schedules
# a blob's or manifest's expiry once, when it is fetched from the upstream
# (registry/proxy/proxyblobstore.go ServeBlob, proxymanifeststore.go Get:
# scheduler.AddBlob/AddManifest only after a remote fetch), with proxy ttl
# 168h (P.Plan.registry_config).
law cli.cache_status.unmeasured:
  {C.Cli.cache_status(False{}, False{}, "", 2048, "/h/data.img")
    == "image cache: stopped\n"
    ++ "  size per registry: not measured yet (the cache measures it while it runs)\n"
    ++ "  data.img on the host: 2.0 MiB allocated (/h/data.img)\n"
    ++ "  expiry: a cached image is removed 7 days (168h) after it was cached;\n"
    ++ "  pulls from the cache do not extend it ('vk8s cache prune' removes it now)\n" : String}

# Proposed: root tools (native preflight) are looked up in the user's PATH,
# then the sbin directories (Debian's user PATH has no /usr/sbin; sudo's
# secure_path does). vk8s's own choice, not vcluster's.
law cli.root_path:
  {C.Cli.path_candidates(C.Cli.root_path("/usr/bin"), "iptables-save")
    == ["/usr/bin/iptables-save", "/usr/local/sbin/iptables-save", "/usr/sbin/iptables-save", "/sbin/iptables-save"] : +List<String>}

# Proposed: the API port's range, vcluster's RandomPort
# (pkg/util/clihelper/clihelper.go:172-182, `10000 + rand.Intn(3000)`):
# 10000..12999 for any seed (docs/ref/review-direct-commits-main.md F8).
law cli.port_from.range:
  {[C.Cli.port_from(0), C.Cli.port_from(2999), C.Cli.port_from(3000), C.Cli.port_from(4294967295)]
    == [10000, 12999, 10000, 12295] : List<&2, U32>}
# Proposed: create probes every host port a cluster forwards, not only the
# API port (vk8s design; vcluster forwards one port; review F6): the API
# port and 13000, 16000 and 19000 plus its offset, the port modulo 3000
# (cli.konn_port, kubelet_port, join_port; 10000 has offset 1000, as
# cli.classic_forwards.on and cli.join_port pin for 10001).
law cli.host_ports.low:
  {C.Cli.host_ports(10000) == [10000, 14000, 17000, 20000] : List<&2, U32>}
law cli.host_ports.high:
  {C.Cli.host_ports(12999) == [12999, 13999, 16999, 19999] : List<&2, U32>}
law cli.host_ports.zero:
  {C.Cli.host_ports(12000) == [12000, 13000, 16000, 19000] : List<&2, U32>}
# Proposed: without a random number from the OS, the tries take the
# clock's seconds plus 997 times their index, so they differ (vk8s
# design; vcluster's math/rand needs no OS source; review F7).
law cli.fallback_seed:
  {[C.Cli.port_from(C.Cli.fallback_seed(1700000000, 0)), C.Cli.port_from(C.Cli.fallback_seed(1700000000, 1)),
    C.Cli.port_from(C.Cli.fallback_seed(1700000000, 2))] == [12000, 12997, 10994] : List<&2, U32>}
# Proposed: a port recorded by another cluster's port file is taken; the
# cluster's own file is not (vk8s design; review F5).
law cli.recorded_elsewhere.self:
  {C.Cli.recorded_elsewhere("/h/.vk8s/clusters/a/port:10000\n", "/h/.vk8s/clusters/a/port") == False{} : Bool}
law cli.recorded_elsewhere.other:
  {C.Cli.recorded_elsewhere("/h/.vk8s/clusters/a/port:10000\n/h/.vk8s/clusters/b/port:10000\n", "/h/.vk8s/clusters/a/port") == True{} : Bool}
law cli.recorded_elsewhere.prefix:
  {C.Cli.recorded_elsewhere("/h/.vk8s/clusters/ab/port:10000\n", "/h/.vk8s/clusters/a/port") == True{} : Bool}
law cli.recorded_elsewhere.none:
  {C.Cli.recorded_elsewhere("", "/h/.vk8s/clusters/a/port") == False{} : Bool}

# Proposed: VM nodes on the shared read-only layer store (docs/GOAL.md
# section 10; vk8s design): with VK8S_LAYERS=1 on the host, the store
# (~/.vk8s/layers) is a second share after the cluster share, read-only
# with .bend-meta metadata and the tag layers (bend-vmm README, --share
# DIR[,tag=NAME][,ro][,meta]), and the kernel command line says
# VK8S_LAYERS=1 to PID 1. The image cache VM never gets it.
law cli.layers_dir:
  {C.Cli.layers_dir("/h/.vk8s") == "/h/.vk8s/layers" : String}
law cli.with_layers.on:
  {C.Cli.with_layers(True{}, "/h/.vk8s/layers", ["--disk", "d", "--share", "/c/share,quota=1G", "--cmdline", "console=ttyAMA0 quiet", "--balloon", "auto"]) ==
    ["--disk", "d", "--share", "/c/share,quota=1G", "--share", "/h/.vk8s/layers,tag=layers,meta,ro", "--cmdline", "console=ttyAMA0 quiet VK8S_LAYERS=1", "--balloon", "auto"] : +List<String>}
law cli.with_layers.off:
  for d: String
  for xs: +List<String>
  {C.Cli.with_layers(False{}, d, xs) == xs : +List<String>}
law cli.layers_on.worker:
  {C.Cli.layers_on("1", "worker") == True{} : Bool}
law cli.layers_on.cache:
  {C.Cli.layers_on("1", "cache") == False{} : Bool}
law cli.layers_on.unset:
  {C.Cli.layers_on("", "worker") == False{} : Bool}
law cli.layers_on.zero:
  {C.Cli.layers_on("0", "") == False{} : Bool}

# Proposed: every VM share also caps its entries (security review
# 2026-11-18 F4; bend-vmm --share inodes, pin 0x37f03198).
law cli.share_quota.v2:
  {C.Cli.share_quota.v2() == "1G,inodes=100000" : String}

# Proposed: the shared layer store on by default (v2, GOAL section 10);
# VK8S_LAYERS=0 is the opt-out. vk8s's design.
law cli.layers_on.v2.unset:
  {C.Cli.layers_on.v2("", "worker") == True{} : Bool}
law cli.layers_on.v2.one:
  {C.Cli.layers_on.v2("1", "standalone") == True{} : Bool}
law cli.layers_on.v2.zero:
  {C.Cli.layers_on.v2("0", "worker") == False{} : Bool}
law cli.layers_on.v2.cache:
  {C.Cli.layers_on.v2("", "cache") == False{} : Bool}

# Proposed: the image cache on the host (`vk8s cache serve`, feat/no-cache-vm;
# vk8s design, vcluster has no image cache). Status shows each registry's
# size in the host store, the store's path, the disk an old cache VM left
# while it is there, and the expiry of src/oci/store.bend (72 h after the
# last use, Store.ttl; user decision 2026-11-17: 3 days from the last use
# once the registry is Bend's).
law cli.cache_status.v2.running:
  {C.Cli.cache_status.v2(True{}, "2048\tdocker.io\n1024\tquay.io\n", "/h/.vk8s/cache/store", 0, "/h/.vk8s/cache/data.img")
    == "image cache: running on 127.0.0.1:15001-15004\n"
    ++ "  size per registry:\n"
    ++ "  docker.io: 2.0 MiB\n  registry.k8s.io: 0 KiB\n  ghcr.io: 0 KiB\n  quay.io: 1.0 MiB\n  total: 3.0 MiB\n"
    ++ "  store on the host: /h/.vk8s/cache/store\n"
    ++ "  expiry: a cached blob is removed 72 hours (3 days) after its last use;\n"
    ++ "  every pull from the cache is a use ('vk8s cache prune' removes it now)\n" : String}
law cli.cache_status.v2.old_disk:
  {C.Cli.cache_status.v2(False{}, "", "/h/.vk8s/cache/store", 3072, "/h/.vk8s/cache/data.img")
    == "image cache: stopped\n"
    ++ "  size per registry:\n"
    ++ "  docker.io: 0 KiB\n  registry.k8s.io: 0 KiB\n  ghcr.io: 0 KiB\n  quay.io: 0 KiB\n  total: 0 KiB\n"
    ++ "  store on the host: /h/.vk8s/cache/store\n"
    ++ "  left by the old image cache VM: /h/.vk8s/cache/data.img (3.0 MiB allocated; 'vk8s cache prune' removes it)\n"
    ++ "  expiry: a cached blob is removed 72 hours (3 days) after its last use;\n"
    ++ "  every pull from the cache is a use ('vk8s cache prune' removes it now)\n" : String}
# Prune: what each pruned registry held, and the sum freed (with the old
# cache VM's disk when it went too).
law cli.cache_pruned.v2:
  {C.Cli.cache_pruned.v2(["docker.io", "quay.io"], "2048\tdocker.io\n512\tghcr.io\n1024\tquay.io\n", 1024)
    == "pruned docker.io (2.0 MiB), quay.io (1.0 MiB)\nfreed 4.0 MiB on the host\n" : String}

# Proposed: never silent without TLS (vk8s design; vcluster's Go binary
# links its own TLS, so it has no such case). A host whose OpenSSL 3 does
# not load is told once, with the cause and the fix: the image cache and
# the shared layer store degrade with a warning naming what is lost, and a
# command that needs the Kubernetes API stops before any change.
law cli.host_mac.darwin:
  {C.Cli.host_mac("Darwin\n") == True{} : Bool}
law cli.host_mac.linux:
  {C.Cli.host_mac("Linux\n") == False{} : Bool}
law cli.tls_absent.not_found:
  {C.Cli.tls_absent("TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)") == True{} : Bool}
law cli.tls_absent.symbol:
  {C.Cli.tls_absent("TLS: SSL_CTX_set_options is missing") == True{} : Bool}
law cli.tls_absent.loaded:
  {C.Cli.tls_absent("") == False{} : Bool}
law cli.tls_absent.socket:
  {C.Cli.tls_absent("Address already in use") == False{} : Bool}
law cli.tls_needed.mac:
  {C.Cli.tls_needed("vk8s token create", True{}, "TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)")
    == "vk8s token create needs TLS to reach the Kubernetes API, but OpenSSL 3 could not be loaded on this host (TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)). Fix: brew install openssl@3, or set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO to the paths of libssl.3.dylib and libcrypto.3.dylib" : String}
law cli.tls_needed.linux:
  {C.Cli.tls_needed("vk8s node add", False{}, "TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)")
    == "vk8s node add needs TLS to reach the Kubernetes API, but OpenSSL 3 could not be loaded on this host (TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)). Fix: install OpenSSL 3 (the libssl3 package), or set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO to the paths of libssl.so.3 and libcrypto.so.3" : String}
law cli.tls_degraded.both:
  {C.Cli.tls_degraded(True{}, True{}, True{}, True{}, "TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)")
    == "warning: OpenSSL 3 could not be loaded on this host (TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)), so the image cache and the shared layer store cannot reach the registries over TLS: the image cache serves only images already in its store, and nodes pull and unpack the rest themselves (slower). Fix: brew install openssl@3, or set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO to the paths of libssl.3.dylib and libcrypto.3.dylib" : String}
law cli.tls_degraded.cache:
  {C.Cli.tls_degraded(True{}, True{}, False{}, True{}, "TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)")
    == "warning: OpenSSL 3 could not be loaded on this host (TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)), so the image cache cannot reach the registries over TLS: it serves only images already in its store, and nodes pull the rest themselves (slower). Fix: brew install openssl@3, or set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO to the paths of libssl.3.dylib and libcrypto.3.dylib" : String}
law cli.tls_degraded.layers:
  {C.Cli.tls_degraded(True{}, False{}, True{}, False{}, "TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)")
    == "warning: OpenSSL 3 could not be loaded on this host (TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)), so the shared layer store cannot reach the registries over TLS: nodes pull and unpack images themselves (slower). Fix: install OpenSSL 3 (the libssl3 package), or set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO to the paths of libssl.so.3 and libcrypto.so.3" : String}
# Silent when OpenSSL loads, whatever is on; silent when nothing that
# needs it is on.
law cli.tls_degraded.loaded:
  for c: Bool
  for l: Bool
  for m: Bool
  for w: String
  {C.Cli.tls_degraded(False{}, c, l, m, w) == "" : String}
law cli.tls_degraded.none_on:
  for a: Bool
  for m: Bool
  for w: String
  {C.Cli.tls_degraded(a, False{}, False{}, m, w) == "" : String}

# Proposed: the release's OpenSSL 3 on a Mac (vk8s design,
# docs/ref/macos-tls.md). With it in host/ and the loader variables unset,
# vk8s points the loaders at it and SSL_CERT_FILE at macOS's bundle (its
# OPENSSLDIR is Homebrew's); a variable the user set wins, and without it
# nothing changes.
law cli.tls_env.release:
  {C.Cli.tls_env(True{}, "", "", "", "", "/u/.vk8s/assets/v/host")
    == ["BEND_KUBE_LIBSSL", "/u/.vk8s/assets/v/host/libssl.3.dylib", "BEND_KUBE_LIBCRYPTO", "/u/.vk8s/assets/v/host/libcrypto.3.dylib",
        "SSL_CERT_FILE", "/etc/ssl/cert.pem"] : +List<String>}
law cli.tls_env.own_certs:
  {C.Cli.tls_env(True{}, "", "", "", "/etc/certs", "/h")
    == ["BEND_KUBE_LIBSSL", "/h/libssl.3.dylib", "BEND_KUBE_LIBCRYPTO", "/h/libcrypto.3.dylib"] : +List<String>}
law cli.tls_env.absent:
  for s: String
  for c: String
  for f: String
  for d: String
  for dir: String
  {C.Cli.tls_env(False{}, s, c, f, d, dir) == [] : +List<String>}
law cli.tls_env.user_ssl:
  {C.Cli.tls_env(True{}, "/opt/ssl/libssl.3.dylib", "", "", "", "/h") == [] : +List<String>}
law cli.tls_env.user_crypto:
  {C.Cli.tls_env(True{}, "", "/opt/ssl/libcrypto.3.dylib", "", "", "/h") == [] : +List<String>}

# Proposed: a VM-format snapshot's metadata.json is written in Bend (no
# printf process, docs/GOAL.md section 11, fewer shell-outs). vk8s's own
# format; the expected bytes are what the replaced
#   printf '{"name":"%s","guest":"%s","kubernetesVersion":"%s",
#     "backingStore":"%s","nodes":%s,"vk8s":"0.1.0"}\n'
# printed for these settings.
law cli.snapshot_meta:
  {C.Cli.snapshot_meta("demo", "demo", "v1.34.1", "etcd", "2")
    == "{\"name\":\"demo\",\"guest\":\"demo\",\"kubernetesVersion\":\"v1.34.1\",\"backingStore\":\"etcd\",\"nodes\":2,\"vk8s\":\"0.1.0\"}\n" : String}

law cli.snapshot_meta.restored:
  {C.Cli.snapshot_meta("copy", "demo", "v1.34.1", "sqlite", "0")
    == "{\"name\":\"copy\",\"guest\":\"demo\",\"kubernetesVersion\":\"v1.34.1\",\"backingStore\":\"sqlite\",\"nodes\":0,\"vk8s\":\"0.1.0\"}\n" : String}

# Proposed: vk8s node add/delete and upgrade rewrite cluster.env's NODES
# and WORKERS in Bend (no grep/printf/mv process, docs/GOAL.md section 11,
# fewer shell-outs). vk8s's own format; the expected bytes are what the
# replaced
#   grep -v '^WORKERS=\|^NODES=' "$f" > "$f.new"
#   printf 'NODES=%s\nWORKERS=%s\n' COUNT SHOWN >> "$f.new"
# wrote for these files (run on the Mac).
law cli.env_workers:
  {C.Cli.env_workers("NAME=demo\nNODES=2\nPORT=6443\nWORKERS=1 2\nCREATED=1763600000\n", 3, "1 2 4")
    == "NAME=demo\nPORT=6443\nCREATED=1763600000\nNODES=3\nWORKERS=1 2 4\n" : String}

# A last line without a newline gets one; an empty line stays; a line
# that only contains WORKERS= further on stays.
law cli.env_workers.unended:
  {C.Cli.env_workers("A=1\n\nXWORKERS=9\nWORKERS=1", 0, "")
    == "A=1\n\nXWORKERS=9\nNODES=0\nWORKERS=\n" : String}

law cli.env_workers.empty:
  {C.Cli.env_workers("", 1, "1") == "NODES=1\nWORKERS=1\n" : String}

# Proposed: `vk8s token create --kubeadm` reads the cluster CA from the
# kubeconfig in Bend (no sed or base64 process, docs/GOAL.md section 11).
# The expected text is what the replaced
#   sed -n 's/^ *certificate-authority-data: *//p' kubeconfig.yaml | head -1
# printed for this file (run on the Mac): the first cluster's value, the
# spaces after the colon dropped.
law cli.ca_data:
  {C.Cli.ca_data("apiVersion: v1\nclusters:\n- cluster:\n    certificate-authority-data:   LS0tQUJD\n    server: https://127.0.0.1:6443\n  name: a\n- cluster:\n    certificate-authority-data: WFla\n")
    == "LS0tQUJD" : String}

# A key behind anything but spaces does not count (sed printed nothing).
law cli.ca_data.none:
  {C.Cli.ca_data("x: 1\n  #certificate-authority-data: Zm9v\n") == "" : String}

# Proposed: classic-mode delete cleans the host cluster through
# bend-kube-runtime's client on the host kubeconfig instead of a kubectl
# script (docs/GOAL.md section 11, fewer shell-outs). The objects are the
# ones the replaced script deleted:
#   kubectl -n NS delete service N N-konnectivity N-kubelet
#   kubectl -n NS delete lease vcluster-N-controller
#   kubectl -n NS delete pods,services,endpoints,configmaps,secrets,
#     serviceaccounts,persistentvolumeclaims -l vcluster.loft.sh/managed-by=N
#   kubectl delete persistentvolumes,storageclasses,priorityclasses -l ...
# with names from vcluster 1671d54b: pkg/leaderelection/leaderelection.go
#   leaseName := translate.SafeConcatName("vcluster", translate.VClusterName, "controller")
# pkg/util/translate/types.go
#   MarkerLabel = "vcluster.loft.sh/managed-by"
law cli.cleanup.services:
  {C.Cli.cleanup.services("demo") == ["demo", "demo-konnectivity", "demo-kubelet"] : +List<String>}

law cli.cleanup.lease:
  {C.Cli.cleanup.lease("demo") == "vcluster-demo-controller" : String}

law cli.cleanup.selector:
  {C.Cli.cleanup.selector("demo") == "vcluster.loft.sh/managed-by=demo" : String}

law cli.cleanup.ns_kinds:
  {C.Cli.cleanup.ns_kinds() == [C.CleanKind{"", "v1", "Pod", "pods"}, C.CleanKind{"", "v1", "Service", "services"},
    C.CleanKind{"", "v1", "Endpoints", "endpoints"}, C.CleanKind{"", "v1", "ConfigMap", "configmaps"},
    C.CleanKind{"", "v1", "Secret", "secrets"}, C.CleanKind{"", "v1", "ServiceAccount", "serviceaccounts"},
    C.CleanKind{"", "v1", "PersistentVolumeClaim", "persistentvolumeclaims"}] : List<&2, C.CleanKind>}

law cli.cleanup.cluster_kinds:
  {C.Cli.cleanup.cluster_kinds() == [C.CleanKind{"", "v1", "PersistentVolume", "persistentvolumes"},
    C.CleanKind{"storage.k8s.io", "v1", "StorageClass", "storageclasses"},
    C.CleanKind{"scheduling.k8s.io", "v1", "PriorityClass", "priorityclasses"}] : List<&2, C.CleanKind>}

# vcluster 1671d54b pkg/cli/delete_helm.go: the namespace goes when
#   namespace.Annotations[CreatedByVClusterAnnotation] == "true"
# (create_helm.go: CreatedByVClusterAnnotation = "vcluster.loft.sh/created")
# unless
#   if len(vClusters) > 0 { cmd.DeleteNamespace = false }
# (find.ListVClusters, VirtualClusterSelector = "app=vcluster").
law cli.cleanup.drop_ns.created:
  {C.Cli.cleanup.drop_ns("true", False{}) == True{} : Bool}

law cli.cleanup.drop_ns.other:
  {C.Cli.cleanup.drop_ns("true", True{}) == False{} : Bool}

law cli.cleanup.drop_ns.user:
  {C.Cli.cleanup.drop_ns("", False{}) == False{} : Bool}

# delete_helm.go: cmd.log.Donef("Successfully deleted virtual cluster namespace %s", cmd.Namespace)
law cli.cleanup.ns_done:
  {C.Cli.cleanup.ns_done("vcluster-demo") == "Successfully deleted virtual cluster namespace vcluster-demo" : String}

# Proposed: optional sets on demand (docs/GOAL.md section 11; vk8s design,
# vcluster has no gVisor). `create --gvisor` (cobra's bool flag forms:
# --gvisor, --gvisor=true, --gvisor=false) becomes VK8S_GVISOR for one
# run of vk8s without the flag, as --idle-sleep does; arguments after "--"
# (connect's command) are not vk8s's.
law cli.gvisor.env_name:
  {C.Cli.gvisor.env_name() == "VK8S_GVISOR" : String}
law cli.gvisor.has_flag:
  {[C.Cli.gvisor.has_flag(["create", "demo", "--gvisor"]), C.Cli.gvisor.has_flag(["create", "demo", "--gvisor=false"]),
    C.Cli.gvisor.has_flag(["create", "demo"]), C.Cli.gvisor.has_flag(["connect", "demo", "--", "x", "--gvisor"])]
   == [True{}, True{}, False{}, False{}] : List<&2, Bool>}
law cli.gvisor.value:
  {[C.Cli.gvisor.value(["create", "demo", "--gvisor", "--nodes", "1"]), C.Cli.gvisor.value(["create", "demo", "--gvisor=true"]),
    C.Cli.gvisor.value(["create", "demo", "--gvisor=false"]), C.Cli.gvisor.value(["create", "demo"])]
   == ["1", "1", "0", ""] : +List<String>}
law cli.gvisor.drop:
  {C.Cli.gvisor.drop(["create", "demo", "--gvisor", "--nodes", "1"]) == ["create", "demo", "--nodes", "1"] : +List<String>}
law cli.gvisor.drop_after_dash:
  {C.Cli.gvisor.drop(["connect", "demo", "--", "x", "--gvisor"]) == ["connect", "demo", "--", "x", "--gvisor"] : +List<String>}
# The setting decides when it says yes or no; else the cluster's record
# (cluster.env GVISOR), which upgrade, node add and restore read; else off.
law cli.gvisor.on.setting_yes:
  {[C.Cli.gvisor.on("1", ""), C.Cli.gvisor.on("true", "0")] == [True{}, True{}] : List<&2, Bool>}
law cli.gvisor.on.setting_no:
  {[C.Cli.gvisor.on("0", "1"), C.Cli.gvisor.on("false", "1")] == [False{}, False{}] : List<&2, Bool>}
law cli.gvisor.on.record:
  {[C.Cli.gvisor.on("", "1"), C.Cli.gvisor.on("", "0"), C.Cli.gvisor.on("", "")] == [True{}, False{}, False{}] : List<&2, Bool>}
law cli.gvisor.env_line:
  {[C.Cli.gvisor.env_line(True{}), C.Cli.gvisor.env_line(False{})] == ["GVISOR=1\n", "GVISOR=0\n"] : +List<String>}
law cli.gvisor.with_record:
  {[C.Cli.gvisor.with_record("NAME=a\nGVISOR=0\nPORT=1\n", True{}), C.Cli.gvisor.with_record("NAME=a\n", False{})]
   == ["NAME=a\nPORT=1\nGVISOR=1\n", "NAME=a\nGVISOR=0\n"] : +List<String>}
law cli.gvisor.keep:
  {[C.Cli.gvisor.keep("1"), C.Cli.gvisor.keep("")] == ["GVISOR=1\n", ""] : +List<String>}
# A VM of a gVisor cluster has VK8S_GVISOR=1 on its kernel command line.
law cli.gvisor_flags.on:
  {C.Cli.gvisor_flags(True{}, ["--mem", "2048", "--cmdline", "console=ttyAMA0 VK8S_ROLE=worker"])
   == ["--mem", "2048", "--cmdline", "console=ttyAMA0 VK8S_ROLE=worker VK8S_GVISOR=1"] : +List<String>}
law cli.gvisor_flags.off:
  for xs: +List<String>
  {C.Cli.gvisor_flags(False{}, xs) == xs : +List<String>}
# create names the optional features that are off and their flags.
law cli.optional_off:
  {[C.Cli.optional_off(False{}, False{}), C.Cli.optional_off(True{}, False{}), C.Cli.optional_off(False{}, True{}),
    C.Cli.optional_off(True{}, True{})]
   == [ "Optional features off: gVisor (--gvisor), etcd (--backing-store etcd)",
        "Optional features off: etcd (--backing-store etcd)",
        "Optional features off: gVisor (--gvisor)", "" ] : +List<String>}

# Proposed: uname -m and uname -s without a process (docs/GOAL.md section
# 11, fewer shell-outs). bend-vmm's Hvf.arch answers 0 in an arm64 build
# and 1 in an x86_64 one (host/hvf.c hvf_arch_run); `uname -m` said arm64
# on macOS and x86_64 on an x86_64 Linux host, and M.Manifest.arch reads
# either name.
law cli.machine.arm64:
  {C.Cli.machine(0) == "arm64" : String}

law cli.machine.x86_64:
  {C.Cli.machine(1) == "x86_64" : String}

law cli.machine.other:
  {C.Cli.machine(7) == "" : String}

# Hvf.sock_path_max answers sizeof(sun_path) - 1: 103 on macOS (sys/un.h
# char sun_path[104]; this Mac's build printed 103) and 107 on Linux
# (linux/un.h UNIX_PATH_MAX 108). `uname -s` printed Darwin and Linux.
law cli.os_of.darwin:
  {C.Cli.os_of(103) == "Darwin" : String}

law cli.os_of.linux:
  {C.Cli.os_of(107) == "Linux" : String}

law cli.os_of.other:
  {C.Cli.os_of(0) == "" : String}

# Proposed: create's port pick reads the clusters' port files in Bend
# (docs/GOAL.md section 11, fewer shell-outs) instead of
#   grep -rsHx --include=port -e PORT ~/.vk8s/clusters
# whose output Cli.recorded_elsewhere read: the cases of its laws above,
# and grep -x's whole-line match.
law cli.port_in.self:
  {C.Cli.port_in([C.PortFile{"/h/.vk8s/clusters/a/port", "10000\n"}], "/h/.vk8s/clusters/a/port", 10000) == False{} : Bool}

law cli.port_in.other:
  {C.Cli.port_in([C.PortFile{"/h/.vk8s/clusters/a/port", "10000\n"}, C.PortFile{"/h/.vk8s/clusters/b/port", "10000\n"}],
    "/h/.vk8s/clusters/a/port", 10000) == True{} : Bool}

law cli.port_in.prefix:
  {C.Cli.port_in([C.PortFile{"/h/.vk8s/clusters/ab/port", "10000\n"}], "/h/.vk8s/clusters/a/port", 10000) == True{} : Bool}

law cli.port_in.none:
  {C.Cli.port_in([], "/h/.vk8s/clusters/a/port", 10000) == False{} : Bool}

# grep -x: 1000 is not the line 10000, nor the line " 1000".
law cli.port_in.whole_line:
  {C.Cli.port_in([C.PortFile{"/h/.vk8s/clusters/b/port", "10000\n"}, C.PortFile{"/h/.vk8s/clusters/c/port", " 1000\n"}],
    "", 1000) == False{} : Bool}

law cli.port_in.no_newline:
  {C.Cli.port_in([C.PortFile{"/h/.vk8s/clusters/b/port", "10000"}], "", 10000) == True{} : Bool}

# A missing or unreadable port file reads as "" and records nothing.
law cli.port_in.empty:
  {C.Cli.port_in([C.PortFile{"/h/.vk8s/clusters/b/port", ""}], "", 0) == False{} : Bool}

# Proposed: the host kubeconfig's absolute path that classic create
# records, and the kubeconfig write's directory, in Bend (docs/GOAL.md
# section 11, fewer shell-outs) instead of sh's dirname, basename, cd and
# pwd. Expected values: what dirname(1) and basename(1) printed, and what
# /bin/sh (bash 3.2 on macOS) printed for
#   printf '%s/%s' "$(cd "$(dirname "$f")" && pwd)" "$(basename "$f")"
# with PWD=/w/x and the directories /h/a, /h/b, /h/real, /h/lnk -> real,
# /w/x and /w/k there (made under a scratch prefix, which is left out).
law cli.dirname.trailing:
  {C.Cli.dirname("/a/b/") == "/a" : String}

law cli.dirname.bare:
  {C.Cli.dirname("a") == "." : String}

law cli.dirname.root:
  {C.Cli.dirname("/") == "/" : String}

law cli.dirname.top:
  {C.Cli.dirname("/a") == "/" : String}

law cli.dirname.doubled:
  {C.Cli.dirname("a//b") == "a" : String}

law cli.dirname.empty:
  {C.Cli.dirname("") == "." : String}

law cli.basename.trailing:
  {C.Cli.basename("/a/b//") == "b" : String}

law cli.basename.root:
  {C.Cli.basename("//") == "/" : String}

law cli.abs_path.dots:
  {C.Cli.abs_path("/w/x", "/h/a/../b/./config") == "/h/b/config" : String}

# cd -L keeps a symbolic link's name, and ".." after it goes up lexically.
law cli.abs_path.link:
  {C.Cli.abs_path("/w/x", "/h/lnk/config") == "/h/lnk/config" : String}

law cli.abs_path.link_up:
  {C.Cli.abs_path("/w/x", "/h/lnk/../config") == "/h/config" : String}

law cli.abs_path.slashes:
  {C.Cli.abs_path("/w/x", "//h///b//config") == "/h/b/config" : String}

law cli.abs_path.relative:
  {C.Cli.abs_path("/w/x", "config") == "/w/x/config" : String}

law cli.abs_path.relative_up:
  {C.Cli.abs_path("/w/x", "../k/config") == "/w/k/config" : String}

law cli.abs_path.dot:
  {C.Cli.abs_path("/w/x", "./config") == "/w/x/config" : String}

# pwd printed "/", and printf '%s/%s' put a slash after it.
law cli.abs_path.at_root:
  {C.Cli.abs_path("/w/x", "/config") == "//config" : String}

# No absolute $PWD (sh would ask getcwd, for which no effect exists): a
# relative path stays as it is.
law cli.abs_path.no_pwd:
  {C.Cli.abs_path("", "config") == "config" : String}

# Proposed: the Nodes a restore deletes (vk8s restore under a new name
# listed the snapshotted cluster's Nodes for ever: on 2026-11-24 the open
# archive of d1 restored as d1c listed d1 and d1-worker-1 beside d1c).
# vcluster's docker driver keeps every node name across a restore
# (pkg/cli/restore_docker.go: "write a marker file with the original
# hostname ... This ensures the kubelet re-registers with the node name
# that matches etcd data"; the workers come from the snapshot's
# vcluster.yaml, "any custom configuration (including multi-node
# definitions) is preserved"), and its restore clients put every key of
# an archive back, /registry/minions included (pkg/snapshot/
# restoreclient.go restoreKeyValueSnapshot skips only the mappings and
# kube-root-ca.crt for a new vCluster). Where a node is not configured,
# pkg/cli/create_docker.go ensureVClusterNodes says:
#   // remove the nodes that are not in the config
#   for _, node := range nodes {
#     _, found := lo.Find(vClusterConfig.Experimental.Docker.Nodes, func(n config.ExperimentalDockerNode) bool {
#       return node.Name == n.Name
#     })
#     if !found { ... stopContainer ... removeContainer ... }
# The expected values below are that loop's removals, with the store's
# Node names as `nodes` and the nodes the restore boots as the config.
law cli.nodes_stale.new_name:
  {C.Cli.nodes_stale(["d1", "d1-worker-1", "d1c"], ["d1c"]) == ["d1", "d1-worker-1"] : List<&2, String>}

law cli.nodes_stale.all_found:
  {C.Cli.nodes_stale(["d1", "d1-worker-1"], ["d1", "d1-worker-1"]) == [] : List<&2, String>}

law cli.nodes_stale.order:
  {C.Cli.nodes_stale(["c", "a", "b", "d"], ["b", "x"]) == ["c", "a", "d"] : List<&2, String>}

# Nothing found: nothing to remove. Nothing configured: every node goes.
law cli.nodes_stale.nil:
  for live: List<&2, String>
  {C.Cli.nodes_stale([], live) == [] : List<&2, String>}

law cli.nodes_stale.none_live:
  for store: List<&2, String>
  {C.Cli.nodes_stale(store, []) == store : List<&2, String>}

# `found`: the node stays out of the removals. `!found`: it is removed,
# in its place.
law cli.nodes_stale.found:
  for n: String
  for t: List<&2, String>
  for live: List<&2, String>
  for h: {C.Cli.name_in(live, n) == True{} : Bool}
  {C.Cli.nodes_stale(Con{n, t}, live) == C.Cli.nodes_stale(t, live) : List<&2, String>}

law cli.nodes_stale.not_found:
  for n: String
  for t: List<&2, String>
  for live: List<&2, String>
  for h: {C.Cli.name_in(live, n) == False{} : Bool}
  {C.Cli.nodes_stale(Con{n, t}, live) == Con{n, C.Cli.nodes_stale(t, live)} : List<&2, String>}

# The nodes a vk8s cluster's VMs register (vk8s naming: the guest name,
# and Cli.worker_name per worker index, which need not be dense).
law cli.nodes_live.sparse:
  {C.Cli.nodes_live("d1", [1, 3]) == ["d1", "d1-worker-1", "d1-worker-3"] : List<&2, String>}

law cli.nodes_live.alone:
  {C.Cli.nodes_live("d1c", []) == ["d1c"] : List<&2, String>}

# The control plane is always one of them.
law cli.nodes_live.control_plane:
  for g: String
  for ws: List<&2, U32>
  {C.Cli.name_in(C.Cli.nodes_live(g, ws), g) == True{} : Bool}

# A worker Node of vk8s's making for a guest: GUEST-worker-NUMBER.
law cli.node_own.worker:
  {C.Cli.node_own("d1", "d1-worker-12") == True{} : Bool}

law cli.node_own.control_plane:
  {C.Cli.node_own("d1", "d1") == False{} : Bool}

law cli.node_own.other_cluster:
  {C.Cli.node_own("d1", "d10-worker-1") == False{} : Bool}

law cli.node_own.no_number:
  {C.Cli.node_own("d1", "d1-worker-") == False{} : Bool}

law cli.node_own.not_a_number:
  {C.Cli.node_own("d1", "d1-worker-gpu") == False{} : Bool}

# An open-format restore (vk8s design: a new cluster with its own CA
# around the archive's store; it boots the control plane only): every
# Node of the snapshotted cluster goes, whatever made it.
law cli.restore_stale.open:
  {C.Cli.restore_stale(True{}, ["d1", "d1-worker-1", "ext", "d1c"], "d1c", []) == ["d1", "d1-worker-1", "ext"] : List<&2, String>}

# Before the new control plane has registered, the answer is the same.
law cli.restore_stale.open_early:
  {C.Cli.restore_stale(True{}, ["d1", "d1-worker-1"], "d1c", []) == ["d1", "d1-worker-1"] : List<&2, String>}

# A VM-format restore keeps the guest name and the worker indices (as
# vcluster keeps the hostname and the configured nodes): nothing goes.
law cli.restore_stale.vm_same:
  {C.Cli.restore_stale(False{}, ["d1", "d1-worker-1", "d1-worker-3"], "d1", [1, 3]) == [] : List<&2, String>}

# A worker Node the restore does not boot goes (the rule of create
# --upgrade); a Node vk8s did not name stays (same CA: it can rejoin).
law cli.restore_stale.vm_gone:
  {C.Cli.restore_stale(False{}, ["d1", "d1-worker-1", "d1-worker-2", "ext"], "d1", [2]) == ["d1-worker-1"] : List<&2, String>}

# Neither format ever deletes the control plane's Node.
law cli.restore_stale.control_plane:
  for open: Bool
  for +t: List<&2, String>
  for +g: String
  for +ws: List<&2, U32>
  {C.Cli.restore_stale(open, Con{g, t}, g, ws) == C.Cli.restore_stale(open, t, g, ws) : List<&2, String>}

# What is said for each (ensureVClusterNodes:
# log.Infof("Removing node %s from vCluster %s", node.Name, vClusterName)).
law cli.removing_node:
  {C.Cli.removing_node("d1-worker-1", "d1c") == "Removing node d1-worker-1 from vCluster d1c" : String}

# Proposed: the TLS fix names a loader variable that is set (vk8s design;
# vcluster has no equivalent: Go links its own TLS). The loaders
# (bend-kube-runtime src/effs/tls.c, host/effs/tls_server.c,
# host/oci/effs/oci_blob.c) try a set BEND_KUBE_LIBSSL or
# BEND_KUBE_LIBCRYPTO as the only file, with no search. Observed on a Mac
# with Homebrew's openssl@3 on 2026-11-25: `BEND_KUBE_LIBCRYPTO=/nonexistent
# vk8s create` warned "Fix: brew install openssl@3, or set BEND_KUBE_LIBSSL
# and BEND_KUBE_LIBCRYPTO ..." (cli.tls_degraded.both), which names
# neither the cause nor a fix. tls_fix.v2, tls_needed.v2 and
# tls_degraded.v2 take the two variables' values; with neither set they
# are the texts above.
law cli.tls_named.crypto:
  {C.Cli.tls_named("", "/nonexistent") == "BEND_KUBE_LIBCRYPTO=/nonexistent" : String}

law cli.tls_named.ssl:
  {C.Cli.tls_named("/x/libssl.3.dylib", "") == "BEND_KUBE_LIBSSL=/x/libssl.3.dylib" : String}

law cli.tls_named.both:
  {C.Cli.tls_named("/x/libssl.3.dylib", "/x/libcrypto.3.dylib") == "BEND_KUBE_LIBSSL=/x/libssl.3.dylib and BEND_KUBE_LIBCRYPTO=/x/libcrypto.3.dylib" : String}

law cli.tls_named.neither:
  {C.Cli.tls_named("", "") == "" : String}

law cli.tls_fix.v2.crypto_mac:
  {C.Cli.tls_fix.v2(True{}, "", "/nonexistent")
    == "the search for OpenSSL is replaced by BEND_KUBE_LIBCRYPTO=/nonexistent; make BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO name a libssl.3.dylib and a libcrypto.3.dylib that load, or unset them" : String}

law cli.tls_fix.v2.both_linux:
  {C.Cli.tls_fix.v2(False{}, "/o/libssl.so.3", "/o/libcrypto.so.3")
    == "the search for OpenSSL is replaced by BEND_KUBE_LIBSSL=/o/libssl.so.3 and BEND_KUBE_LIBCRYPTO=/o/libcrypto.so.3; make BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO name a libssl.so.3 and a libcrypto.so.3 that load, or unset them" : String}

# Neither set: the search ran, and the fix is the one above.
law cli.tls_fix.v2.unset:
  for m: Bool
  {C.Cli.tls_fix.v2(m, "", "") == C.Cli.tls_fix(m) : String}

law cli.tls_needed.v2.restore:
  {C.Cli.tls_needed.v2("vk8s restore", True{}, "TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)", "", "/nonexistent")
    == "vk8s restore needs TLS to reach the Kubernetes API, but OpenSSL 3 could not be loaded on this host (TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)). Fix: the search for OpenSSL is replaced by BEND_KUBE_LIBCRYPTO=/nonexistent; make BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO name a libssl.3.dylib and a libcrypto.3.dylib that load, or unset them" : String}

law cli.tls_needed.v2.unset:
  for what: String
  for m: Bool
  for w: String
  {C.Cli.tls_needed.v2(what, m, w, "", "") == C.Cli.tls_needed(what, m, w) : String}

# The create of 2026-11-25, with the fix that applies.
law cli.tls_degraded.v2.both:
  {C.Cli.tls_degraded.v2(True{}, True{}, True{}, True{}, "TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)", "", "/nonexistent")
    == "warning: OpenSSL 3 could not be loaded on this host (TLS: OpenSSL not found (set BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO)), so the image cache and the shared layer store cannot reach the registries over TLS: the image cache serves only images already in its store, and nodes pull and unpack the rest themselves (slower). Fix: the search for OpenSSL is replaced by BEND_KUBE_LIBCRYPTO=/nonexistent; make BEND_KUBE_LIBSSL and BEND_KUBE_LIBCRYPTO name a libssl.3.dylib and a libcrypto.3.dylib that load, or unset them" : String}

law cli.tls_degraded.v2.unset:
  for a: Bool
  for c: Bool
  for l: Bool
  for m: Bool
  for w: String
  {C.Cli.tls_degraded.v2(a, c, l, m, w, "", "") == C.Cli.tls_degraded(a, c, l, m, w) : String}

# Still silent when OpenSSL loads, and when nothing that needs it is on.
law cli.tls_degraded.v2.loaded:
  for c: Bool
  for l: Bool
  for m: Bool
  for w: String
  for s: String
  for k: String
  {C.Cli.tls_degraded.v2(False{}, c, l, m, w, s, k) == "" : String}

law cli.tls_degraded.v2.none_on:
  for a: Bool
  for m: Bool
  for w: String
  for s: String
  for k: String
  {C.Cli.tls_degraded.v2(a, False{}, False{}, m, w, s, k) == "" : String}

# Proposed: power-efficient workqueues on every VM's kernel command line
# (vk8s design; vcluster boots no kernel). The guest kernels leave
# CONFIG_WQ_POWER_EFFICIENT_DEFAULT unset, so Vk8s.vmm adds
# workqueue.power_efficient=1 to --cmdline, unless the command line sets
# the parameter already. Other flags keep their order.
law cli.power_flags:
  {C.Cli.power_flags(["--mem", "2048", "--cmdline", "console=ttyAMA0 quiet panic=5 VK8S_NAME=demo", "--balloon", "auto"])
    == ["--mem", "2048", "--cmdline", "console=ttyAMA0 quiet panic=5 VK8S_NAME=demo workqueue.power_efficient=1", "--balloon", "auto"] : +List<String>}
law cli.power_flags.kept:
  {C.Cli.power_flags(["--cmdline", "console=ttyS0 workqueue.power_efficient=0"])
    == ["--cmdline", "console=ttyS0 workqueue.power_efficient=0"] : +List<String>}
law cli.power_flags.no_cmdline:
  {C.Cli.power_flags(["--restore", "/d/snap"]) == ["--restore", "/d/snap"] : +List<String>}
# Proposed: the line the host appends to a VM's console log before each
# boot (vk8s design: console.log keeps every boot, so each one starts
# with a marker that says when, on which assets). The time is Go's
# time.RFC3339 in UTC; 1796282764 is 2026-12-03T07:26:04Z (Go's
# time.Unix(1796282764, 0).UTC()); the version is the name of the
# assets dir (POSIX basename).
law cli.boot_mark:
  {[C.Cli.boot_mark("/home/u/.vk8s/assets/v1.36.6-69181a9a", 1796282764), C.Cli.boot_mark("/src/out/", 0)]
   == ["=== vk8s v1.36.6-69181a9a: boot at 2026-12-03T07:26:04Z ===\n", "=== vk8s out: boot at 1970-01-01T00:00:00Z ===\n"] : List<&2, String>}

# Proposed: a home's ports (docs/ref/isolated-instances.md). The cache
# VM's forwards with the host side at base: host port base+i to the VM's
# 15001+i; the default base is today's forwards.
law cli.cache_forwards_at:
  {[C.Cli.cache_forwards_at(32100), C.Cli.cache_forwards_at(15001)]
   == ["127.0.0.1:32100:15001,127.0.0.1:32101:15002,127.0.0.1:32102:15003,127.0.0.1:32103:15004",
       "127.0.0.1:15001:15001,127.0.0.1:15002:15002,127.0.0.1:15003:15003,127.0.0.1:15004:15004"] : List<&2, String>}
# Proposed: the default ports add nothing to a command line, so every
# default VM's flags stay byte for byte today's.
law cli.port_words.none:
  {C.Cli.port_words(PT.Ports.default()) == "" : String}
law cli.port_flags.none:
  for flags: List<&2, String>
  {C.Cli.port_flags(PT.Ports.default(), flags) == flags : List<&2, String>}
# A non-default setting adds its word to --cmdline.
law cli.port_words:
  {[C.Cli.port_words(PT.Ports{32100, 32110, 32200}), C.Cli.port_words(PT.Ports{15001, 32110, 16400})]
   == [" VK8S_CACHE_PORT=32100 VK8S_LAYERS_PORT=32110 VK8S_NODEHOST_PORT=32200", " VK8S_LAYERS_PORT=32110"] : List<&2, String>}
law cli.port_flags:
  {C.Cli.port_flags(PT.Ports{15001, 32110, 16400}, ["--mem", "512", "--cmdline", "console=ttyAMA0 quiet"])
   == ["--mem", "512", "--cmdline", "console=ttyAMA0 quiet VK8S_LAYERS_PORT=32110"] : List<&2, String>}
law cli.port_env:
  {[C.Cli.port_env(PT.Ports.default()), C.Cli.port_env(PT.Ports{32100, 32110, 32200})]
   == [[], ["VK8S_CACHE_PORT=32100", "VK8S_LAYERS_PORT=32110"]] : List<&2, List<&2, String>>}
law cli.cache_state.at:
  {[C.Cli.cache_state.at(True{}, 15001), C.Cli.cache_state.at(True{}, 32100), C.Cli.cache_state.at(False{}, 32100)]
   == [C.Cli.cache_state(True{}), "running on 127.0.0.1:32100-32103", "stopped"] : List<&2, String>}
law cli.cache_status_v3.default:
  for running: Bool
  for +text: String
  for +store: String
  for +kib: U32
  for +old: String
  {C.Cli.cache_status.v3(running, text, store, kib, old, 15001) == C.Cli.cache_status.v2(running, text, store, kib, old) : String}

# Proposed: vk8s kernel tuning preserves an explicit THP policy.
law cli.thp_flags.kept:
  for +flags: +List<String>
  {C.Cli.thp_flags.go(True{}, flags) == flags : +List<String>}

# Proposed: guest Go scheduling is opt-in and preserves a caller's limit.
law cli.go_flags.default:
  for +flags: +List<String>
  {C.Cli.go_flags("", flags) == flags : +List<String>}
law cli.go_flags.kept:
  for +flags: +List<String>
  {C.Cli.go_flags.add(True{}, flags) == flags : +List<String>}

# Proposed: only a standalone SQLite VM without workers or caller
# settings gets generated API server arguments.
law cli.vm_guest_values.explicit:
  for +c: Char
  for +tail: String
  {C.Cli.vm_guest_values(True{}, False{}, 0, SCon{c, tail}) == SCon{c, tail} : String}

law cli.vm_guest_values.classic:
  for +etcd: Bool
  for +workers: U32
  for +values: String
  {C.Cli.vm_guest_values(False{}, etcd, workers, values) == values : String}

law cli.vm_guest_values.etcd:
  for +workers: U32
  for +values: String
  {C.Cli.vm_guest_values(True{}, True{}, workers, values) == values : String}

law cli.vm_guest_values.worker:
  for +values: String
  {C.Cli.vm_guest_values(True{}, False{}, 1, values) == values : String}

# Proposed: API server identity is a beta gate in Kubernetes v1.36.6.
# Keep caller settings and remove generated gates on a version change.
law cli.solo.user:
  for initial: Bool
  for enabled: Bool
  for current: String
  {C.Cli.solo.refresh(True{}, initial, enabled, current) == "" : String}

law cli.solo.local:
  for version: String
  {C.Cli.solo.enabled(True{}, False{}, 0, False{}, version) == False{} : Bool}

law cli.solo.worker:
  for version: String
  {C.Cli.solo.enabled(True{}, False{}, 1, True{}, version) == False{} : Bool}

law cli.solo.other:
  {C.Cli.solo.enabled(True{}, False{}, 0, True{}, "v1.35.0-test") == False{} : Bool}

law cli.solo.legacy:
  for current: String
  {C.Cli.solo.refresh(False{}, False{}, True{}, current) == "" : String}

# Proposed: use one Go execution slot per process on a managed, default
# size single-server VM. Explicit and older configurations keep their policy.
law cli.solo.custom:
  for enabled: Bool
  for current: String
  for replacement: String
  {C.Cli.solo.managed(True{}, enabled, current, replacement) == False{} : Bool}

law cli.solo.ineligible:
  for current: String
  for replacement: String
  {C.Cli.solo.managed(False{}, False{}, current, replacement) == False{} : Bool}

law cli.solo.unmanaged_limit:
  for cpus: U32
  for mem: U32
  {C.Cli.solo.go_limit(False{}, cpus, mem) == "" : String}

law cli.solo.dual:
  {C.Cli.solo.go_limit(True{}, 2, 2048) == "1" : String}

law cli.solo.larger:
  for mem: U32
  {C.Cli.solo.go_limit(True{}, 4, mem) == "" : String}

# Proposed: only a managed VM may use the host expansion protocol.
law cli.local_pods.unmanaged:
  for +flags: +List<String>
  {C.Cli.local_pods(False{}, flags) == flags : +List<String>}

# Proposed: preserve only generated settings across a VM snapshot.
law cli.solo.snapshot_custom:
  for current: String
  {C.Cli.solo.snapshot(True{}, current) == "" : String}

law cli.solo.restore_legacy:
  for store: String
  for version: String
  for enabled: Bool
  {C.Cli.solo.restore("", store, version, enabled) == "" : String}

# Proposed: free page reporting alone for the managed default on macOS.
law cli.solo.report_managed:
  {C.Cli.solo.report(True{}, 2, 2048) == True{} : Bool}

law cli.solo.report_unmanaged:
  for cpus: U32
  for mem: U32
  {C.Cli.solo.report(False{}, cpus, mem) == False{} : Bool}

law cli.balloon_for.reporting:
  {C.Cli.balloon_for(True{}) == ["--balloon", "free-page-reporting"] : +List<String>}

law cli.balloon_for.auto:
  {C.Cli.balloon_for(False{}) == C.Cli.balloon_flags() : +List<String>}
