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
    T.check("unchanged generated file needs no write", String.is_empty(C.Cli.solo.refresh(False{}, True{}, enabled, solo)))
    T.check("other releases restore compatible arguments", String.eq(C.Cli.solo.refresh(False{}, False{}, False{}, solo), base))
    T.check("an explicit copy of generated settings stays untouched", String.is_empty(C.Cli.solo.refresh(True{}, True{}, enabled, base)))
    T.check("manual edits stay untouched", String.is_empty(C.Cli.solo.refresh(False{}, True{}, enabled, base ++ "# custom")))
    T.check("no generated settings for classic or etcd",
      Bool.not(C.Cli.solo.enabled(False{}, False{}, 0, True{}, version) || C.Cli.solo.enabled(True{}, True{}, 0, True{}, version)))
    T.check("legacy clusters keep identity garbage collection", String.is_empty(C.Cli.solo.refresh(False{}, False{}, enabled, base)))
    T.check("explicit gates survive a version change", String.is_empty(C.Cli.solo.refresh(True{}, False{}, False{}, solo)))
