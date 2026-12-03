import Base
import ../src/layers/serve.bend as V

# Tests for the layer filler's automatic gc (src/layers/serve.bend,
# Srv.gc.*): `vk8s layers serve` runs `vk8s layers gc` a short while
# after it starts, then once an hour; a round that takes the gc lock and
# changes nothing logs nothing.

def report(name: String, ok: Bool) -> IO(Unit):
  match ok:
    case True{}:
      IO.print("PASS " ++ name)
    case False{}:
      IO.print("FAIL " ++ name)

def T.cnt(+n: U32, +s: U32, +k: U32, +b: U32) -> V.GcCount:
  V.GcCount{n, s, k, b}

def main() -> IO(Unit):
  do IO<Unit>:
    report("the first round waits a minute after the start", U32.is_eq(V.Srv.gc.first_ms.v9(), 60000))
    report("then a round an hour", U32.is_eq(V.Srv.gc.every_ms.v9(), 3600000))
    report("the first round comes before the hourly one", U32.is_lt(V.Srv.gc.first_ms.v9(), V.Srv.gc.every_ms.v9()))
    report("the gc lock is in the layer locks' folder",
      String.eq(V.Srv.gc.lock.v9("/home/u/.vk8s"), "/home/u/.vk8s/layer-locks/gc"))
    report("a round that removes nothing is not logged", Bool.not(V.Srv.gc.loud.v9(T.cnt(0, 0, 0, 0))))
    report("a round that removes a layer is logged", V.Srv.gc.loud.v9(T.cnt(1, 0, 0, 0)))
    report("a round that skips a layer a fill holds is logged", V.Srv.gc.loud.v9(T.cnt(0, 1, 0, 0)))
    report("a round that removes a tmp entry is logged", V.Srv.gc.loud.v9(T.cnt(0, 0, 1, 0)))
    report("a round that removes a blob cache file is logged", V.Srv.gc.loud.v9(T.cnt(0, 0, 0, 1)))
    report("the round's line is gc's line",
      String.eq(V.Srv.gc.line.v9(T.cnt(2, 1, 3, 4)),
        "gc removed 2 layers (1 skipped: a fill holds them), 3 tmp entries and 4 blob cache files"))
    report("a round another gc holds the lock of says so",
      String.eq(V.Srv.gc.busy.v9("/r/layer-locks/gc"), "gc skipped this round: another gc holds /r/layer-locks/gc"))
