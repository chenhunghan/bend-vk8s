import Base
import bend-kube-runtime@0.12.0.0/src/pb.bend as P
import ../src/layers/snap.bend as S
import ../src/layers/place.bend as PC
import ../src/layers/pb.bend as B

# containerd api/services/snapshots/v1/snapshots.proto. A call has
# one routing decision for the request, pull timer and diagnostics.
def T.expected(m: Maybe<&2, B.SpMeth>) -> String:
  match m:
    case None{}:
      ""
    case Some{B.SmPrepare{}}:
      "Prepare"
    case Some{B.SmView{}}:
      "View"
    case Some{B.SmMounts{}}:
      "Mounts"
    case Some{B.SmCommit{}}:
      "Commit"
    case Some{B.SmRemove{}}:
      "Remove"
    case Some{B.SmStat{}}:
      "Stat"
    case Some{B.SmUpdate{}}:
      "Update"
    case Some{B.SmList{}}:
      "List"
    case Some{B.SmUsage{}}:
      "Usage"
    case Some{B.SmCleanup{}}:
      "Cleanup"

def T.check(+path: String, want: String, suffix: String, busy: Bool) -> IO(Unit):
  do IO<Unit>:
    +r : B.SpRoute = B.Spb.route(path)
    +m : Maybe<&2, B.SpMeth> = B.SpRoute.method(r)
    +ok : Bool = String.eq(T.expected(m), want) && String.eq(B.SpRoute.name(r), suffix)
      && Bool.pick(Bool, busy, B.Spb.busy.v7(m), Bool.not(B.Spb.busy.v7(m)))
    IO.print(Bool.pick(String, ok, "PASS ", "FAIL ") ++ path)

# Usage reads metadata from the store, even when a native node mounts
# the layer itself elsewhere. Never use an unchecked chain as a filename.
def T.path(m: Maybe<&2, B.SpProbe>, +chain: String) -> String:
  match m:
    case None{}:
      ""
    case Some{B.SpProbe{c, path}}:
      Bool.pick(String, String.eq(c, chain), path, "wrong chain")

def T.record(+name: String, pl: PC.Place, k: S.SKind, +layer: String, +want: String) -> IO(Unit):
  do IO<Unit>:
    +m : Maybe<&2, B.SpProbe> = B.Spb.rec.at(Some{S.Snap{"key", 1, k, "", layer, [], 0, 0}}, PC.Place.store(pl))
    +ok : Bool = String.eq(T.path(m, layer), want)
    IO.print(Bool.pick(String, ok, "PASS ", "FAIL ") ++ name)

def T.same(xs: List<&2, U32>, ys: List<&2, U32>) -> Bool:
  match xs ys:
    case Nil{} Nil{}:
      True{}
    case Con{x, xt} Con{y, yt}:
      U32.is_eq(x, y) && T.same(xt, yt)
    case _ _:
      False{}

def T.stat(name: String, +info: S.Info) -> IO(Unit):
  old new = P.Pb.encode(P.Pb.msg(1, B.Spb.info(info))) B.Spb.stat(info)
  IO.print(Bool.pick(String, T.same(old, new), "PASS ", "FAIL ") ++ name)

def main() -> IO(Unit):
  do IO<Unit>:
    +s : String = "/containerd.services.snapshots.v1.Snapshots/"
    T.check(s ++ "Prepare", "Prepare", "Prepare", True{})
    T.check(s ++ "View", "View", "View", True{})
    T.check(s ++ "Mounts", "Mounts", "Mounts", False{})
    T.check(s ++ "Commit", "Commit", "Commit", True{})
    T.check(s ++ "Remove", "Remove", "Remove", False{})
    T.check(s ++ "Stat", "Stat", "Stat", False{})
    T.check(s ++ "Update", "Update", "Update", False{})
    T.check(s ++ "List", "List", "List", False{})
    T.check(s ++ "Usage", "Usage", "Usage", False{})
    T.check(s ++ "Cleanup", "Cleanup", "Cleanup", False{})
    T.check(s, "", "", False{})
    T.check(s ++ "Stat/", "", "Stat/", False{})
    T.check(s ++ "usage", "", "usage", False{})
    T.check("/containerd.services.snapshots.v2.Snapshots/Prepare", "", "Prepare", False{})
    T.check("/Stat", "", "", False{})
    +hex : String = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    +chain : String = "sha256:" ++ hex
    T.stat("Stat with absent parent and zero timestamps", S.Info{S.KActive{}, "key", "", [], 0, 0})
    T.stat("Stat with multibyte length and labels",
      S.Info{S.KCommitted{}, chain, "parent-" ++ chain,
        [S.Label{"digest", chain}, S.Label{"name", "café"}], 127, 16384})
    +vm : PC.Place = PC.Place.of("", "")
    +native : PC.Place = PC.Place.of("/home/dev/.vk8s/layers", "/node/layers")
    T.record("VM record", vm, S.KCommitted{}, chain, "/mnt/layers-store/" ++ hex ++ ".rec")
    T.record("native record", native, S.KCommitted{}, chain, "/home/dev/.vk8s/layers/" ++ hex ++ ".rec")
    T.record("local snapshot", native, S.KCommitted{}, "", "")
    T.record("active snapshot", vm, S.KActive{}, chain, "")
    T.record("view", vm, S.KView{}, chain, "")
    T.record("invalid digest", native, S.KCommitted{}, "sha256:../" ++ hex, "")
