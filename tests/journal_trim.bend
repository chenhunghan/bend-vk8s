import Base
import ../host/gsys.bend as GS

# The default test never targets a filesystem. An empty path fails
# before the native ioctl, and the JavaScript stand-in returns ENOSYS.
def Main.fallback() -> IO(Unit):
  do IO<Unit>:
    failed : String <- GS.Gs.journal.after(Fail{(5, "")}, "/mnt")
    skipped : String <- GS.Gs.journal.after(Done{(0, 4096)}, "")
    ok : Bool = String.eq(failed, "fstrim: FITRIM /mnt: errno 5\n")
      && String.starts_with(skipped, ": 4096 bytes trimmed\njournal discard unavailable (errno ")
    IO.print(Bool.pick(String, ok, "PASS trim fallback", "FAIL trim fallback"))

def Main.run(scratch: Bool) -> IO(Unit):
  match scratch:
    case True{}:
      GS.Gs.fstrim("/mnt", "/tmp/trim.log")
    case False{}:
      Main.fallback()

def Main.args(args: List<String>) -> IO(Unit):
  match args:
    case Con{_, Con{mode, Nil{}}}:
      Main.run(String.eq(mode, "--scratch"))
    case _:
      Main.fallback()

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    Main.args(args)
