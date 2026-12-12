import Base
import bend-kube-runtime@0.12.0.0/src/json.bend as J
import ../src/translate/pods.bend as P
import ../src/sync/classic.bend as K
import ../src/sync/core.bend as C

# The Pod Generation regression coalesces two virtual changes into one
# host update. Both statuses initially say 499, but only the virtual pod
# has generation 500. The following resync must be quiet.
def pod(g: String, +obs: String) -> J.Json:
  J.Json.obj([
    J.KV{"metadata", J.Json.obj([J.KV{"generation", J.JNum{g}}])},
    J.KV{"spec", J.Json.obj([])},
    J.KV{"status", J.Json.obj([J.KV{"observedGeneration", J.JNum{obs}},
      J.KV{"conditions", J.Json.arr([J.Json.obj([J.KV{"type", J.JStr{"Ready"}}, J.KV{"observedGeneration", J.JNum{obs}}])])}])}])

def result(ws: List<&2, P.Write>) -> String:
  match ws:
    case Nil{}:
      "quiet"
    case Con{w, rest}:
      match w:
        case P.WPatchVirtual{+o}:
          U32.show(K.Classic.obs(o)) ++ "/" ++ J.Json.show(J.Json.at(o, ["status", "conditions"]))
        case _:
          result(rest)

def step(obs: String) -> String:
  +sin: P.SInp = P.SInp{P.Inp{[], [], "", "", [], []}, P.DInp{[], []}, [], True{}, False{}, None{}}
  result(K.Classic.pods_dispatch(C.DSync{None{}, pod("500", obs), None{}, pod("499", "499")}, P.Pods.cfg.default("suffix", "test", "vcluster"), sin))

def report(+got: String, ok: Bool) -> IO(Unit):
  match ok:
    case True{}:
      IO.print("PASS generation " ++ got)
    case False{}:
      IO.print("FAIL generation " ++ got)

def check(+got: String, want: String) -> IO(Unit):
  report(got, String.eq(got, want))

def main() -> IO(Unit):
  do IO<Unit>:
    check(step("499"), "500/" ++ J.Json.show(J.Json.at(P.Pods.norm(pod("500", "500")), ["status", "conditions"])))
    check(step("500"), "quiet")
