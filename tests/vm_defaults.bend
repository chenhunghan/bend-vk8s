import Base
import bend-kube-runtime@0.12.0.0/src/json.bend as J
import ../src/cli/cli.bend as C
import ../src/config/vcluster.bend as Config
import ../src/guest/values.bend as V

# Read the generated share through the guest's config parser.
def T.args(args: +List<String>) -> Bool:
  match args:
    case ["--watch-cache=false"]:
      True{}
    case _:
      False{}

def T.accepted(parsed: Result<&2, &2, String, J.Json>) -> Bool:
  match parsed:
    case Done{+doc}:
      String.is_empty(V.Values.unsupported.v2(doc)) && T.args(V.Values.extra_args(doc, "apiServer"))
    case Fail{e}:
      False{}

def T.solo.args(args: +List<String>) -> Bool:
  String.eq(String.join(args, "|"),
    "--watch-cache=false|--feature-gates=UnknownVersionInteroperabilityProxy=false,APIServerIdentity=false")

def T.solo(parsed: Result<&2, &2, String, J.Json>) -> Bool:
  match parsed:
    case Done{+doc}:
      String.is_empty(V.Values.unsupported.v2(doc)) && T.solo.args(V.Values.extra_args(doc, "apiServer"))
    case Fail{e}:
      False{}

def T.check(+label: String, ok: Bool) -> IO(Unit):
  match ok:
    case True{}:
      IO.print("PASS " ++ label)
    case False{}:
      IO.print("FAIL " ++ label)

def main() -> IO(Unit):
  do IO<Unit>:
    T.check("default API server arguments", T.accepted(Config.Config.parse(C.Cli.vm_guest_values(True{}, False{}, 0, ""))))
    T.check("multi-worker defaults", String.is_empty(C.Cli.vm_guest_values(True{}, False{}, 3, "")))
    +base : String = C.Cli.vm_guest_values(True{}, False{}, 0, "")
    +version : String = "v1.36.6-0c159773"
    +enabled : Bool = C.Cli.solo.enabled(True{}, False{}, 0, True{}, version)
    +solo : String = C.Cli.solo.refresh(False{}, True{}, enabled, base)
    T.check("pinned standalone arguments through the guest parser", T.solo(Config.Config.parse(solo)))
    T.check("snapshot marks the generated file only",
      String.eq(C.Cli.solo.snapshot(False{}, solo), "SOLO_V1=1\n") &&
      String.is_empty(C.Cli.solo.snapshot(False{}, base)) && String.is_empty(C.Cli.solo.snapshot(True{}, solo)) &&
      String.is_empty(C.Cli.solo.snapshot(False{}, solo ++ "# edited")))
    T.check("restore rebuilds compatible generated settings",
      String.eq(C.Cli.solo.restore("1", "sqlite", "v1.36.6", enabled), solo))
    T.check("restore leaves legacy, mismatched and ineligible snapshots alone",
      String.is_empty(C.Cli.solo.restore("", "sqlite", "v1.36.6", enabled)) &&
      String.is_empty(C.Cli.solo.restore("1", "etcd", "v1.36.6", enabled)) &&
      String.is_empty(C.Cli.solo.restore("1", "sqlite", "v1.35.0", enabled)) &&
      String.is_empty(C.Cli.solo.restore("1", "sqlite", "v1.36.6", False{})))
    T.check("unchanged generated file needs no write", String.is_empty(C.Cli.solo.refresh(False{}, True{}, enabled, solo)))
    T.check("other releases restore compatible arguments", String.eq(C.Cli.solo.refresh(False{}, False{}, False{}, solo), base))
    T.check("an explicit copy of generated settings stays untouched", String.is_empty(C.Cli.solo.refresh(True{}, True{}, enabled, base)))
    T.check("manual edits stay untouched", String.is_empty(C.Cli.solo.refresh(False{}, True{}, enabled, base ++ "# custom")))
    T.check("no generated settings for classic or etcd",
      Bool.not(C.Cli.solo.enabled(False{}, False{}, 0, True{}, version) || C.Cli.solo.enabled(True{}, True{}, 0, True{}, version)))
    T.check("legacy clusters keep identity garbage collection", String.is_empty(C.Cli.solo.refresh(False{}, False{}, enabled, base)))
    T.check("explicit gates survive a version change", String.is_empty(C.Cli.solo.refresh(True{}, False{}, False{}, solo)))
    +managed : Bool = C.Cli.solo.managed(False{}, enabled, base, solo)
    +limit : String = C.Cli.solo.go_limit(managed, 2, 2048)
    +flags : +List<String> = C.Cli.vmm_flags_x("/dir", "/assets", "one", 6443, 2, 2048, False{}, "")
    +boot : +List<String> = C.Cli.go_flags(limit, flags)
    T.check("default VM keeps two CPUs and one Go execution slot per process",
      String.contains(String.join(boot, "|"), "--cpus|2|") &&
      String.eq(C.Cli.cmdline_of(boot), C.Cli.cmdline_of(flags) ++ " GOMAXPROCS=1"))
    T.check("subsequent cold boot keeps the generated policy", C.Cli.solo.managed(False{}, enabled, solo, ""))
    T.check("no tuning after version or topology change", Bool.not(C.Cli.solo.managed(False{}, False{}, solo, base)))
    T.check("legacy and edited files keep Go defaults", Bool.not(C.Cli.solo.managed(False{}, enabled, base, "") ||
      C.Cli.solo.managed(False{}, enabled, solo ++ "# edited", "")))
    T.check("custom values file wins even with matching content", Bool.not(C.Cli.solo.managed(True{}, enabled, solo, "")))
    T.check("larger memory or CPU allocation keeps Go defaults",
      String.is_empty(C.Cli.solo.go_limit(managed, 2, 4096)) && String.is_empty(C.Cli.solo.go_limit(managed, 4, 2048)))
    T.check("existing guest assignment wins", String.eq(C.Cli.cmdline_of(C.Cli.go_flags(limit,
      C.Cli.cmdline_add(flags, " GOMAXPROCS=2"))), C.Cli.cmdline_of(flags) ++ " GOMAXPROCS=2"))
    T.check("explicit host opt-out keeps command line", String.eq(C.Cli.cmdline_of(C.Cli.go_flags("0", flags)), C.Cli.cmdline_of(flags)))
    T.check("managed VM advertises local network expansion", String.eq(C.Cli.cmdline_of(C.Cli.local_pods(managed, boot)),
      C.Cli.cmdline_of(boot) ++ " VK8S_LOCAL_PODS=1"))
    T.check("unmanaged VM uses stock networking", String.eq(C.Cli.cmdline_of(C.Cli.local_pods(False{}, boot)), C.Cli.cmdline_of(boot)))
    +report : Bool = C.Cli.solo.report(managed, 2, 2048)
    +reporting : +List<String> = C.Cli.vmm_flags_for(report, "/dir", "/assets", "one", 6443, 2, 2048, False{}, "")
    T.check("Mac default keeps the balloon and reports whole free pages",
      String.eq(String.join(reporting, "|"), String.join(List.take(&2, String, flags, 22n), "|") ++ "|--balloon|free-page-reporting"))
    T.check("other hosts keep the automatic balloon",
      String.eq(String.join(C.Cli.vmm_flags_for(False{}, "/dir", "/assets", "one", 6443, 2, 2048, False{}, ""), "|"), String.join(flags, "|")))
    T.check("resized and unmanaged guests keep automatic inflation",
      Bool.not(C.Cli.solo.report(managed, 2, 4096) || C.Cli.solo.report(managed, 4, 2048) || C.Cli.solo.report(False{}, 2, 2048)))
