import Base
import ../../host/cache/path_event.bend as PE

def main.go(args: List<String>) -> IO(Unit):
  match args:
    case [p, +path]:
      do IO<Unit>:
        PE.PathEvent.marker(path)
        IO.print("wake")
        PE.PathEvent.marker(path)
        IO.print("wake")
    case _:
      IO.print("args")

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    main.go(args)
