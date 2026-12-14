import Base
import ./bin_file.bend as B
import ./snapshot_open.bend as O
import ../src/standalone/snapshot.bend as S
import bend-kube-runtime@0.12.0.0/src/unz.bend as Z

def Probe.finish(f: File, acc: List<&2, List<&2, U32>>) -> IO(List<&2, List<&2, U32>>):
  do IO<List<&2, List<&2, U32>>>:
    B.BinFile.close(f)
    return acc

def Probe.head.more(f: File, enough: Bool, +n: U32, +have: Nat, acc: List<&2, List<&2, U32>>,
  again: File -> U32 -> Nat -> List<&2, List<&2, U32>> -> IO(List<&2, List<&2, U32>>)) -> IO(List<&2, List<&2, U32>>):
  match enough:
    case True{}:
      Probe.finish(f, acc)
    case False{}:
      again(f, n, have, acc)

def Probe.head.fed(f: File, o: Result<&1, &1, U32 & String, List<&2, U32>>, +n: U32, +have: Nat, +want: Nat, acc: List<&2, List<&2, U32>>,
  again: File -> U32 -> Nat -> List<&2, List<&2, U32>> -> IO(List<&2, List<&2, U32>>)) -> IO(List<&2, List<&2, U32>>):
  match o:
    case Fail{e}:
      Probe.finish(f, acc)
    case Done{+out}:
      +chunk : List<&2, U32> = List.take(&2, U32, out, Nat.sub(want, have))
      +h : Nat = Nat.add(have, List.length(&2, U32, chunk))
      Probe.head.more(f, Bool.not(Nat.is_gt(want, h)), n, h, Con{chunk, acc}, again)

def Probe.head.feed(f: File, empty: Bool, +bs: List<&2, U32>, +id: U32, +have: Nat, +want: Nat, acc: List<&2, List<&2, U32>>,
  again: File -> U32 -> Nat -> List<&2, List<&2, U32>> -> IO(List<&2, List<&2, U32>>)) -> IO(List<&2, List<&2, U32>>):
  match empty:
    case True{}:
      Probe.finish(f, acc)
    case False{}:
      IO.bind(Result<&1, &1, U32 & String, List<&2, U32>>, List<&2, List<&2, U32>>, Z.Unz.feed(id, bs, 262144),
        o => Probe.head.fed(f, o, U32.from_nat(List.length(&2, U32, bs)), have, want, acc, again))

def Probe.head.read(r: File & B.BinFile.Res(List<&2, U32>), +id: U32, +have: Nat, +want: Nat, acc: List<&2, List<&2, U32>>,
  again: File -> U32 -> Nat -> List<&2, List<&2, U32>> -> IO(List<&2, List<&2, U32>>)) -> IO(List<&2, List<&2, U32>>):
  match r:
    case (f, Fail{m}):
      Probe.finish(f, acc)
    case (f, Done{+bs}):
      Probe.head.feed(f, List.is_empty(&2, U32, bs), bs, id, have, want, acc, again)

# Bound the output of one feed before zlib materializes a Bend list.
# 128 compressed bytes can expand to about 129 KiB. Keep the original
# 64 MiB input budget even for long gzip headers.
def Probe.head.loop(fuel: Nat, f: File, +id: U32, +at: U32, +have: Nat, +want: Nat, acc: List<&2, List<&2, U32>>) -> IO(List<&2, List<&2, U32>>):
  match fuel:
    case 0n:
      Probe.finish(f, acc)
    case 1n+k:
      do IO<List<&2, List<&2, U32>>>:
        r : File & B.BinFile.Res(List<&2, U32>) <- B.BinFile.read(f, at, 128)
        Probe.head.read(r, id, have, want, acc, next => n => h => a => Probe.head.loop(k, next, id, (at + n : U32), h, want, a))

def Probe.file(r: B.BinFile.Res(File), id: U32, want: Nat) -> IO(List<&2, List<&2, U32>>):
  match r:
    case Fail{e}:
      IO.pure(List<&2, List<&2, U32>>, Nil{})
    case Done{f}:
      Probe.head.loop(524288n, f, id, 0, 0n, want, Nil{})

def Probe.head.opened(r: Result<&1, &1, U32 & String, U32>, +path: String, +want: Nat) -> IO(List<&2, U32>):
  match r:
    case Fail{e}:
      IO.pure(List<&2, U32>, Nil{})
    case Done{+id}:
      do IO<List<&2, U32>>:
        file : B.BinFile.Res(File) <- B.BinFile.open(path)
        acc : List<&2, List<&2, U32>> <- Probe.file(file, id, want)
        _ : Result<&1, &1, U32 & String, Unit> <- Z.Unz.close(id)
        return List.concat(&2, U32, List.reverse(&2, List<&2, U32>, acc))

# The first want bytes of a gzip file's decompressed stream, fewer when it
# is shorter or goes bad (what gzip -dc | head -c printed), through
# bend-kube-runtime's Unz (zlib), no gzip process.
def Probe.head(+path: String, +want: Nat) -> IO(List<&2, U32>):
  IO.bind(Result<&1, &1, U32 & String, U32>, List<&2, U32>, Z.Unz.open(Z.Unz.gzip()), r => Probe.head.opened(r, path, want))

# Stop only on a complete first entry. Ending between a PAX or GNU
# extension and its following header can look like an empty archive.
def Probe.first(r: O.Open.R(List<&2, S.Snap.Rec>), +path: String) -> IO(O.Open.Fmt):
  match r:
    case Done{Con{S.Rec{name, value}, rest}}:
      IO.pure(O.Open.Fmt, O.Open.fmt.name(name))
    case _:
      do IO<O.Open.Fmt>:
        pre : List<&2, U32> <- Probe.head(path, 1048576n)
        return O.Open.fmt(pre)

def Probe.format(+path: String) -> IO(O.Open.Fmt):
  do IO<O.Open.Fmt>:
    pre : List<&2, U32> <- Probe.head(path, 4096n)
    Probe.first(S.Snap.Tar.heads(1n, pre), path)
