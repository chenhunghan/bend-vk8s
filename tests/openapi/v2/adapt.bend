import Base
import ../../../host/multicall.bend as H
import ../../../src/guest/multicall.bend as M

# The storage-source tree is disposable. Regenerate its routes from the
# verified original so the combined V2 and V3 rewrite runs exactly once.
def T.install(args: List<String>) -> IO(Unit):
  match args:
    case [_, +src]:
      do IO<Unit>:
        +routes : String = src ++ M.Multi.static_path()
        +original : String = routes ++ ".original"
        H.MC.verify(original, M.Multi.static_hash(), original)
        body : String <- H.MC.run("cat", [original])
        H.MC.adapt(src ++ M.Multi.v2_path(), M.Multi.v2_hash(), M.Multi.v2_handler)
        H.MC.write(routes, M.Multi.v2_routes(body))
    case _:
      IO.die(Unit, 1, "expected a disposable storage-source Kubernetes directory")

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    T.install(args)
