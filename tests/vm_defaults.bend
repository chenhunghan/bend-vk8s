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
