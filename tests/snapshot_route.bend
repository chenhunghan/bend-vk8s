import Base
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
