import Base
import ../src/guest/supervise.bend as S

def T.check(+name: String, ok: Bool) -> IO(Unit):
  match ok:
    case True{}:
      IO.print("PASS " ++ name)
    case False{}:
      IO.print("FAIL " ++ name)

def main() -> IO(Unit):
  do IO<Unit>:
    T.check("one pass after startup", S.Sup.asset_due(True{}, 120)
      && Bool.not(S.Sup.asset_due(True{}, 119)) && Bool.not(S.Sup.asset_due(True{}, 240)))
    T.check("container nodes leave the shared cache alone", Bool.not(S.Sup.asset_due(False{}, 120)))
    +svcs : +List<S.Svc> = [
      S.Svc{"kine", "/bin/kine", [], "", 11, 0, 0n},
      S.Svc{"down", "/bin/down", [], "", 0, 1, 200n},
      S.Svc{"sibling", "/bin-old/kine", [], "", 12, 0, 0n},
      S.Svc{"other", "/bin/../other", [], "", 13, 0, 0n},
      S.Svc{"outside", "/tmp/tool", ["/bin/other"], "", 14, 0, 0n},
      S.Svc{"kubelet", "/bin/kubelet", [], "", 15, 1, 0n}]
    T.check("only running programs under the asset directory",
      String.eq(String.join(S.Sup.assets(svcs, "/bin"), "|"), "/bin/kine|/bin/kubelet"))
