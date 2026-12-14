import Base
import 0x2324e729258ea5021b37b97947af4c3f/host/hvf.bend as HV
import ../../src/layers/fill.bend as F
import ../../src/layers/pull.bend as P
import ../../src/layers/sqfs.bend as Q
import ../../src/layers/store.bend as Y
import ../../src/layers/tar.bend as T
import ../../src/oci/size.bend as N
import ./fs.bend as L
import bend-kube-runtime@0.12.0.0/src/zip.bend as ZP
import ./unpack.bend as U

# Layer images (v3)
# =================
#
# A layer of the shared store as one read-only squashfs image,
# <root>/layers/<hex>.sqfs (src/layers/sqfs.bend, docs/ref/layers-sqfs.md),
# instead of a directory tree: a fill makes about a dozen host files
# whatever the layer holds, so a host that records every file it sees
# made, renamed or removed (endpoint security) is not flooded.
#
#   1. the image <root>/tmp/<hex>.<nonce>.sqfs made with O_EXCL (the next
#      nonce when another fill took it), open for the whole fill;
#   2. the blob decompressed to <root>/tmp/<hex>.<nonce>.tar, hashed as
#      it is written (no second read of the tar; Lu.diff.have), and that
#      SHA-256 checked against the diffID (as the v2 unpack does);
#   3. the unpack loop over the tar (Fill.head, Fill.ext), each regular
#      file stored in 128 or 512 KiB blocks after the super block and any
#      compressor options. Use XZ on request, otherwise libzstd or the
#      built-in lz4 encoder. Both store incompressible blocks raw.
#   4. the tables after the data and the super block at 0
#      (Sqfs.image), an fsync, the image closed;
#   5. the records (as v2), the rename into <root>/layers/<hex>.sqfs and
#      one F_FULLFSYNC of <root>/layers; the tar removed.
#
# A layer whose image would pass Li.max() is refused: the node unpacks
# it itself.

# The most bytes of file data an image holds (3.5 GiB), so the image and
# its tables stay below 4 GiB (src/layers/sqfs.bend's v1 limit).
def Li.max() -> U32:
  3758096384

# What the loop carries: the tar and the image, and what it has so far.
def Li.R(-A: Type) -> Type:
  (File & File) & U.Lu.R(A)

def Li.fail(-A: Type, f: File, g: File, +why: String) -> IO(Li.R(A)):
  IO.pure(Li.R(A), ((f, g), Fail{why}))

# The stored bytes of blocks: each word's length, without the raw bit.
def Li.stored(ws: List<&2, U32>) -> U32:
  match ws:
    case Nil{}:
      0
    case Con{w, t}:
      (U32.and(w, 16777215) + Li.stored(t) : U32)

# One file's blocks stored: the next entries with how many bytes that
# took and the blocks' words, or the failure.
def Li.copied.r(r: L.LayerFs.Res(List<&2, U32>), f: File, g: File,
  again: File -> File -> U32 -> List<&2, U32> -> IO(Li.R(Q.Packed & U32))) -> IO(Li.R(Q.Packed & U32)):
  match r:
    case Done{+ws}:
      again(f, g, Li.stored(ws), ws)
    case Fail{e}:
      Li.fail(Q.Packed & U32, f, g, U.Lu.why("storing a file's data in the image", e))

def Li.copied.g(p: File & L.LayerFs.Res(List<&2, U32>), f: File,
  again: File -> File -> U32 -> List<&2, U32> -> IO(Li.R(Q.Packed & U32))) -> IO(Li.R(Q.Packed & U32)):
  match p:
    case (g, r):
      Li.copied.r(r, f, g, again)

def Li.copied(q: File & (File & L.LayerFs.Res(List<&2, U32>)),
  again: File -> File -> U32 -> List<&2, U32> -> IO(Li.R(Q.Packed & U32))) -> IO(Li.R(Q.Packed & U32)):
  match q:
    case (f, p):
      Li.copied.g(p, f, again)

# Whether a file of size s still fits after cur (a stored file is never
# longer than the file).
def Li.fits(+cur: U32, +s: N.Size) -> Bool:
  match s:
    case N.Size{+hi, +lo}:
      Bool.and(U32.is_eq(hi, 0), Bool.and(U32.is_le(lo, Li.max()), U32.is_le(cur, (Li.max() - lo : U32))))

def Li.blocks(+enc: Q.Encoding, f: File, g: File, +at: N.Size, +size: N.Size, +cur: U32) ->
  IO(File & (File & L.LayerFs.Res(List<&2, U32>))):
  match enc:
    case Q.EncLz4{}:
      ZP.Zip.blocks(ZP.Zip.lz4(), f, U.Lu.hi(at), U.Lu.lo(at), U.Lu.hi(size), U.Lu.lo(size), Q.Sqfs.block(), g, 0, cur)
    case Q.EncXz{}:
      L.LayerFs.compressed_blocks(f, U.Lu.hi(at), U.Lu.lo(at), U.Lu.lo(size), Q.Sqfs.block(), g, cur, 0)
    case Q.EncWide{}:
      L.LayerFs.compressed_blocks(f, U.Lu.hi(at), U.Lu.lo(at), U.Lu.lo(size), Q.Sqfs.data_block(True{}), g, cur, 3)
    case Q.EncZstd{level}:
      L.LayerFs.compressed_blocks(f, U.Lu.hi(at), U.Lu.lo(at), U.Lu.lo(size), Q.Sqfs.block(), g, cur, level)

# Reuse only the payload, never the entry's name, inode or metadata.
def Li.compared(r: File & U32, +x: Q.Extent) -> File & Maybe<&2, Q.Extent>:
  (f, same) = r
  (f, Bool.pick(Maybe<&2, Q.Extent>, U32.is_eq(same, 1), Some{x}, None{}))

def Li.check(m: Maybe<&2, Q.Extent>, f: File, +at: N.Size) -> IO(File & Maybe<&2, Q.Extent>):
  match m:
    case None{}:
      IO.pure(File & Maybe<&2, Q.Extent>, (f, None{}))
    case Some{Q.Extent{+prev, +len, start, ws}}:
      do IO<File & Maybe<&2, Q.Extent>>:
        r : File & U32 <- L.LayerFs.equal_at(f, U.Lu.hi(prev), U.Lu.lo(prev), U.Lu.hi(at), U.Lu.lo(at), len)
        return Li.compared(r, Q.Extent{prev, len, start, ws})

def Li.store(r: File & Maybe<&2, Q.Extent>, +enc: Q.Encoding, g: File, +at: N.Size, +size: N.Size,
  +cur: U32, e: T.Ent, acc: Q.Packed,
  again: File -> File -> U32 -> Q.Packed -> IO(Li.R(Q.Packed & U32))) -> IO(Li.R(Q.Packed & U32)):
  match r:
    case (f, Some{Q.Extent{prev, len, start, ws}}):
      again(f, g, cur, Q.Sqfs.add(acc, Q.Zput{e, start, ws}))
    case (f, None{}):
      do IO<Li.R(Q.Packed & U32)>:
        q : File & (File & L.LayerFs.Res(List<&2, U32>)) <- Li.blocks(enc, f, g, at, size, cur)
        Li.copied(q, f2 => g2 => n => ws => again(f2, g2, (cur + n : U32),
          Q.Sqfs.record(acc, e, at, U.Lu.lo(size), cur, ws)))

def Li.copy(fits: Bool, +enc: Q.Encoding, f: File, g: File, +at: N.Size, +size: N.Size,
  +cur: U32, e: T.Ent, +acc: Q.Packed,
  again: File -> File -> U32 -> Q.Packed -> IO(Li.R(Q.Packed & U32))) -> IO(Li.R(Q.Packed & U32)):
  match fits:
    case False{}:
      Li.fail(Q.Packed & U32, f, g, "the layer's image would pass " ++ U32.show(Li.max()) ++ " bytes of data")
    case True{}:
      do IO<Li.R(Q.Packed & U32)>:
        r : File & Maybe<&2, Q.Extent> <- Li.check(Q.Sqfs.candidate(acc, U.Lu.lo(size)), f, at)
        Li.store(r, enc, g, at, size, cur, e, acc, again)

# One step's entries (es, with Fill.ops' operation for each, in order):
# a regular file's data stored in the image at cur (OCopy), every entry
# kept with where its data went and its blocks' words.
def Li.put(+enc: Q.Encoding, es: List<&2, T.Ent>, ops: List<&2, F.Op>, f: File, g: File, +cur: U32, acc: Q.Packed) ->
  IO(Li.R(Q.Packed & U32)):
  match es:
    case Nil{}:
      IO.pure(Li.R(Q.Packed & U32), ((f, g), Done{(acc, cur)}))
    case Con{+e, et}:
      match ops:
        case Nil{}:
          IO.pure(Li.R(Q.Packed & U32), ((f, g), Done{(Q.Sqfs.add(acc, Q.Zput{e, 0, Nil{}}), cur)}))
        case Con{o, ot}:
          match o:
            case F.OCopy{p, +at, +size}:
              Li.copy(Li.fits(cur, size), enc, f, g, at, size, cur, e, acc,
                f2 => g2 => end => acc2 => Li.put(enc, et, ot, f2, g2, end, acc2))
            case _:
              Li.put(enc, et, ot, f, g, cur, Q.Sqfs.add(acc, Q.Zput{e, 0, Nil{}}))

def Li.loop.read(-A: Type, p: File & L.LayerFs.Res(A), g: File,
  again: File -> File -> A -> IO(Li.R(Q.Packed & U32))) -> IO(Li.R(Q.Packed & U32)):
  match p:
    case (f, Fail{e}):
      Li.fail(Q.Packed & U32, f, g, U.Lu.why("reading the layer's tar", e))
    case (f, Done{bs}):
      again(f, g, bs)

def Li.loop.got(p: Q.Packed & U32, f: File, g: File,
  again: File -> File -> Q.Packed -> U32 -> IO(Li.R(Q.Packed & U32))) -> IO(Li.R(Q.Packed & U32)):
  match p:
    case (acc, cur):
      again(f, g, acc, cur)

def Li.loop.res(r: U.Lu.R(Q.Packed & U32), f: File, g: File,
  again: File -> File -> Q.Packed -> U32 -> IO(Li.R(Q.Packed & U32))) -> IO(Li.R(Q.Packed & U32)):
  match r:
    case Done{p}:
      Li.loop.got(p, f, g, again)
    case Fail{e}:
      IO.pure(Li.R(Q.Packed & U32), ((f, g), Fail{e}))

def Li.loop.files(fg: File & File, r: U.Lu.R(Q.Packed & U32),
  again: File -> File -> Q.Packed -> U32 -> IO(Li.R(Q.Packed & U32))) -> IO(Li.R(Q.Packed & U32)):
  match fg:
    case (f, g):
      Li.loop.res(r, f, g, again)

def Li.loop.made(q: Li.R(Q.Packed & U32),
  again: File -> File -> Q.Packed -> U32 -> IO(Li.R(Q.Packed & U32))) -> IO(Li.R(Q.Packed & U32)):
  match q:
    case (fg, r):
      Li.loop.files(fg, r, again)

# A singleton regular file below the duplicate threshold can share a
# worker request with the following header. Keep the header parser in
# Bend, including its checks for EOF and truncated records.
def Li.small.result(r: File & (File & L.LayerFs.Res(U32 & (U32 & List<&2, U32>))),
  e: T.Ent, +cur: U32, acc: Q.Packed, st: T.St, next: N.Size,
  again: File -> File -> Q.Packed -> U32 -> F.Act -> IO(Li.R(Q.Packed & U32))) -> IO(Li.R(Q.Packed & U32)):
  match r:
    case (f, (g, Fail{err})):
      Li.fail(Q.Packed & U32, f, g, U.Lu.why("storing a file's data in the image", err))
    case (f, (g, Done{(+word, header)})):
      +end = (cur + U32.and(word, 16777215) : U32)
      again(f, g, Q.Sqfs.add(acc, Q.Zput{e, cur, [word]}), end, F.Fill.header(st, next, header, ""))

def Li.small(empty: Bool, level: U32, +enc: Q.Encoding, e: T.Ent, +at: N.Size, +size: N.Size, f: File, g: File,
  +cur: U32, acc: Q.Packed, st: T.St, next: N.Size,
  again: File -> File -> Q.Packed -> U32 -> F.Act -> IO(Li.R(Q.Packed & U32))) -> IO(Li.R(Q.Packed & U32)):
  match empty level:
    case True{} _:
      again(f, g, Q.Sqfs.add(acc, Q.Zput{e, cur, Nil{}}), cur, F.AHead{st, next})
    case False{} 0:
      Li.copy(Li.fits(cur, size), enc, f, g, at, size, cur, e, acc,
        f2 => g2 => end => acc2 => again(f2, g2, acc2, end, F.AHead{st, next}))
    case False{} z:
      do IO<Li.R(Q.Packed & U32)>:
        r : File & (File & L.LayerFs.Res(U32 & (U32 & List<&2, U32>))) <- L.LayerFs.small_block(
          f, U.Lu.hi(at), U.Lu.lo(at), U.Lu.lo(size), F.Fill.lo(F.Fill.blocks(size)), g, cur, z)
        Li.small.result(r, e, cur, acc, st, next, again)

def Li.loop.make(+enc: Q.Encoding, over: Bool, es: List<&2, T.Ent>, ops: List<&2, F.Op>, f: File, g: File,
  +cur: U32, acc: Q.Packed, st: T.St, next: N.Size,
  again: File -> File -> Q.Packed -> U32 -> F.Act -> IO(Li.R(Q.Packed & U32))) -> IO(Li.R(Q.Packed & U32)):
  match over es ops:
    case True{} _ _:
      Li.fail(Q.Packed & U32, f, g, "the layer's tar has more than " ++ U32.show(F.Fill.max_ents()) ++ " entries")
    case False{} Con{e, Nil{}} Con{F.OCopy{p, at, +size}, Nil{}}:
      +level = Bool.pick(U32, Li.fits(cur, size), Q.Sqfs.small.level(enc, U.Lu.lo(size)), 0)
      Li.small(N.Size.is_zero(size), level, enc, e, at, size, f, g, cur, acc, st, next, again)
    case False{} entries actions:
      do IO<Li.R(Q.Packed & U32)>:
        q : Li.R(Q.Packed & U32) <- Li.put(enc, entries, actions, f, g, cur, acc)
        Li.loop.made(q, f2 => g2 => acc2 => end => again(f2, g2, acc2, end, F.AHead{st, next}))

# The unpack loop (src/layers/fill.bend) over the tar f, each regular
# file's data stored in the image g from cur: every entry with where
# its data went and its words (reversed), and where the data ends.
def Li.loop(fuel: Nat, +enc: Q.Encoding, a: F.Act, f: File, g: File, acc: Q.Packed, +cur: U32, +seen: U32) ->
  IO(Li.R(Q.Packed & U32)):
  match fuel a:
    case 0n _:
      Li.fail(Q.Packed & U32, f, g, "the layer's tar has too many entries")
    case 1n+k F.AHead{st, +at}:
      do IO<Li.R(Q.Packed & U32)>:
        p : File & L.LayerFs.Res(U32 & List<&2, U32>) <- L.LayerFs.read_padded(f, U.Lu.hi(at), U.Lu.lo(at), 512)
        Li.loop.read(U32 & List<&2, U32>, p, g, f2 => g2 => bs => Li.loop(k, enc, F.Fill.header(st, at, bs, ""), f2, g2, acc, cur, seen))
    case 1n+k F.AExt{st, +at, +n, next}:
      do IO<Li.R(Q.Packed & U32)>:
        p : File & L.LayerFs.Res(List<&2, U32>) <- L.LayerFs.read(f, U.Lu.hi(at), U.Lu.lo(at), n)
        Li.loop.read(List<&2, U32>, p, g, f2 => g2 => bs => Li.loop(k, enc, F.Fill.ext(st, n, next, bs, ""), f2, g2, acc, cur, seen))
    case 1n+k F.AMake{st, +es, ops, next}:
      Li.loop.make(enc, F.Fill.too_many(F.Fill.ents(seen, es)), es, ops, f, g, cur, acc, st, next,
        f2 => g2 => acc2 => cur2 => act => Li.loop(k, enc, act, f2, g2, acc2, cur2, F.Fill.ents(seen, es)))
    case 1n+k F.ADone{}:
      IO.pure(Li.R(Q.Packed & U32), ((f, g), Done{(acc, cur)}))
    case 1n+k F.ABad{why}:
      Li.fail(Q.Packed & U32, f, g, why)

# The image's tables and super block written, then an fsync.
def Li.write.synced(q: File & L.LayerFs.Res(Unit)) -> File & U.Lu.R(Unit):
  match q:
    case (g, Fail{e}):
      (g, Fail{U.Lu.why("syncing the image", e)})
    case (g, Done{u}):
      (g, Done{Unit{}})

def Li.write.sync(q: File & L.LayerFs.Res(Unit)) -> IO(File & U.Lu.R(Unit)):
  match q:
    case (g, Fail{e}):
      IO.pure(File & U.Lu.R(Unit), (g, Fail{U.Lu.why("writing the image's super block", e)}))
    case (g, Done{u}):
      do IO<File & U.Lu.R(Unit)>:
        r : File & L.LayerFs.Res(Unit) <- L.LayerFs.sync_file(g)
        return Li.write.synced(r)

def Li.write.sb(q: File & L.LayerFs.Res(Unit), +sb: +List<U32>) -> IO(File & U.Lu.R(Unit)):
  match q:
    case (g, Fail{e}):
      IO.pure(File & U.Lu.R(Unit), (g, Fail{U.Lu.why("writing the image's tables", e)}))
    case (g, Done{u}):
      do IO<File & U.Lu.R(Unit)>:
        r : File & L.LayerFs.Res(Unit) <- L.LayerFs.put_at(g, 0, 0, sb)
        Li.write.sync(r)

def Li.write(g: File, i: Q.Img, +cur: U32) -> IO(File & U.Lu.R(Unit)):
  match i:
    case Q.Img{tail, +sb, end}:
      do IO<File & U.Lu.R(Unit)>:
        q : File & L.LayerFs.Res(Unit) <- L.LayerFs.put_at(g, 0, cur, tail)
        Li.write.sb(q, sb)

def Li.ents(ps: List<&2, Q.Zput>) -> List<&2, T.Ent>:
  match ps:
    case Nil{}:
      Nil{}
    case Con{Q.Zput{e, s, ws}, t}:
      Con{e, Li.ents(t)}

# What the image held: the regular files' bytes and the inodes.
def Li.use(+puts: List<&2, Q.Zput>) -> F.Use:
  F.Fill.use.of(Li.ents(puts))

def Li.closed(q: File & U.Lu.R(Unit), +use: F.Use) -> IO(U.Lu.R(F.Use)):
  match q:
    case (g, r):
      do IO<U.Lu.R(F.Use)>:
        File.close(g)
        return U.Lu.used(r, use)

def Li.tables.got(+enc: Q.Encoding, p: Q.Packed & U32, g: File) -> IO(U.Lu.R(F.Use)):
  match p:
    case (acc, +cur):
      do IO<U.Lu.R(F.Use)>:
        +puts : List<&2, Q.Zput> = List.reverse(&2, Q.Zput, Q.Sqfs.puts(acc))
        # Keep just the usage counters across the table write. The
        # encoder can now consume the entries as it builds the image.
        use : F.Use = Li.use(puts)
        w : File & U.Lu.R(Unit) <- Li.write(g, Q.Sqfs.encoded(enc, puts, cur), cur)
        Li.closed(w, use)

def Li.tables.res(+enc: Q.Encoding, r: U.Lu.R(Q.Packed & U32), f: File, g: File) -> IO(U.Lu.R(F.Use)):
  match r:
    case Fail{e}:
      do IO<U.Lu.R(F.Use)>:
        File.close(f)
        File.close(g)
        return Fail{e}
    case Done{p}:
      do IO<U.Lu.R(F.Use)>:
        File.close(f)
        Li.tables.got(enc, p, g)

def Li.tables.files(+enc: Q.Encoding, fg: File & File, r: U.Lu.R(Q.Packed & U32)) -> IO(U.Lu.R(F.Use)):
  match fg:
    case (f, g):
      Li.tables.res(enc, r, f, g)

def Li.tables(+enc: Q.Encoding, q: Li.R(Q.Packed & U32)) -> IO(U.Lu.R(F.Use)):
  match q:
    case (fg, r):
      Li.tables.files(enc, fg, r)

def Li.of_tar.open(+enc: Q.Encoding, r: Result<&1, &1, U32 & String, File>, s: L.LayerFs.Res(File), +tar: String) -> IO(U.Lu.R(F.Use)):
  match r s:
    case Fail{e} Fail{x}:
      IO.pure(U.Lu.R(F.Use), Fail{U.Lu.why("opening " ++ tar, e)})
    case Fail{e} Done{g}:
      do IO<U.Lu.R(F.Use)>:
        File.close(g)
        return Fail{U.Lu.why("opening " ++ tar, e)}
    case Done{f} Fail{x}:
      do IO<U.Lu.R(F.Use)>:
        File.close(f)
        return Fail{U.Lu.why("making the layer's image", x)}
    case Done{f} Done{g}:
      do IO<U.Lu.R(F.Use)>:
        q : Li.R(Q.Packed & U32) <- Li.loop(U.Lu.forever(), enc, F.AHead{T.Tar.image_start(), N.Size.zero()}, f, g, Q.Sqfs.packed(), Q.Sqfs.encoding_start(enc), 0)
        Li.tables(enc, q)

def Li.mode(r: Result<&1, &1, U32 & String, String>) -> String:
  match r:
    case Fail{e}:
      ""
    case Done{v}:
      v

# The image of the layer tar at tar, written to a new file at img (made
# here with O_EXCL): what it holds (Fill.use.of), or why not. A failure
# may leave a partial file at img; the caller removes it.
def Li.of_tar.write(enc: Q.Encoding, +tar: String, +img: String) -> IO(U.Lu.R(F.Use)):
  do IO<U.Lu.R(F.Use)>:
    s : L.LayerFs.Res(File) <- L.LayerFs.create(img)
    r : Result<&1, &1, U32 & String, File> <- File.open(tar, "r")
    Li.of_tar.open(enc, r, s, tar)

# Explicit codec for the fallback test, independent of the environment.
def Li.of_tar.codec(zstd: Bool, +tar: String, +img: String) -> IO(U.Lu.R(F.Use)):
  Li.of_tar.write(Q.Sqfs.encoding(False{}, zstd, ""), tar, img)

def Li.probe_xz(requested: Bool) -> IO(U32):
  match requested:
    case True{}:
      L.LayerFs.xz_ready()
    case False{}:
      IO.pure(U32, 0)

def Li.of_tar(+tar: String, +img: String) -> IO(U.Lu.R(F.Use)):
  do IO<U.Lu.R(F.Use)>:
    r : Result<&1, &1, U32 & String, String> <- IO.get_env("VK8S_LAYER_COMPRESSION")
    +mode : String = Li.mode(r)
    xz : U32 <- Li.probe_xz(Q.Sqfs.request_xz(mode))
    zstd : U32 <- L.LayerFs.zstd_ready()
    facts : +List<U32> <- HV.Hvf.path_facts(tar)
    enc : Q.Encoding = Q.Sqfs.encoding(U32.is_eq(xz, 1), U32.is_eq(zstd, 1), mode)
    Li.of_tar.write(Q.Sqfs.for_tar(enc, Q.Sqfs.large_tar(facts)), tar, img)
