import Base

# Wake on a parent directory change, an already present marker, or a
# timeout. The caller must check the path again after a wake.
def PathEvent.wait(path: String, ms: U32) -> IO(Result<&1, &1, U32 & String, Unit>):
  import "./effs/path_event.c"
  import "./effs/path_event.js"

def PathEvent.fallback(r: Result<&1, &1, U32 & String, Unit>) -> IO(Unit):
  match r:
    case Fail{e}:
      IO.sleep(500)
    case Done{u}:
      IO.pure(Unit, Unit{})

def PathEvent.marker(path: String) -> IO(Unit):
  do IO<Unit>:
    r : Result<&1, &1, U32 & String, Unit> <- PathEvent.wait(path, 60000)
    PathEvent.fallback(r)
