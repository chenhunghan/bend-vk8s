import Base
import ../src/guest/multicall.bend as M

# The caller owns a new private work directory and its cleanup. Commands
# run with literal argv entries. No shell evaluates paths or Go source.
def MC.argv(xs: +List<String>) -> List<String>:
  match xs:
    case Nil{}:
      []
    case Con{h, t}:
      Con{h, MC.argv(t)}

def MC.result(prog: String, r: U32 & (String & String)) -> IO(String):
  match r:
    case (0, (out, err)):
      IO.pure(String, out)
    case (st, (out, err)):
      IO.die(String, 1, prog ++ " failed (" ++ U32.show(st) ++ "): " ++ err ++ out)

def MC.run(+prog: String, args: +List<String>) -> IO(String):
  do IO<String>:
    r : U32 & (String & String) <- IO.try(U32 & (String & String), Process.run(prog, MC.argv(args), "", 1048576, 3600000))
    MC.result(prog, r)

def MC.optional.got(r: Result<&1, &1, U32 & String, U32 & (String & String)>) -> Maybe<&2, String>:
  match r:
    case Done{(0, (out, err))}:
      Some{String.trim(out)}
    case _:
      None{}

def MC.optional(prog: String, args: +List<String>) -> IO(Maybe<&2, String>):
  do IO<Maybe<&2, String>>:
    r : Result<&1, &1, U32 & String, U32 & (String & String)> <- Process.run(prog, MC.argv(args), "", 65536, 30000)
    return MC.optional.got(r)

def MC.exists(path: String) -> IO(Bool):
  do IO<Bool>:
    r : Maybe<&2, String> <- MC.optional("test", ["-f", path])
    return Maybe.is_some(&2, String, r)

def MC.check(ok: Bool, why: String) -> IO(Unit):
  match ok:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      IO.die(Unit, 1, why)

def MC.digest(r: Maybe<&2, String>, file: String) -> IO(String):
  match r:
    case Some{hash}:
      IO.pure(String, hash)
    case None{}:
      MC.run("sha256sum", [file])

def MC.verify(+file: String, +expected: String, label: String) -> IO(Unit):
  do IO<Unit>:
    r : Maybe<&2, String> <- MC.optional("shasum", ["-a", "256", file])
    +hash : String <- MC.digest(r, file)
    MC.check(String.starts_with(hash, expected ++ " "), "unexpected SHA-256 for " ++ label ++ ", expected " ++ expected ++ ", got " ++ hash)

def MC.close(pair: File & Result<&1, &1, U32 & String, Unit>) -> IO(Unit):
  (g, r) = pair
  do IO<Unit>:
    File.close(g)
    IO.pass(Unit, r)

def MC.write(path: String, text: String) -> IO(Unit):
  do IO<Unit>:
    f : File <- IO.try(File, File.open(path, "w"))
    pair : File & Result<&1, &1, U32 & String, Unit> <- File.write(f, text)
    MC.close(pair)

def MC.entries(names: +List<String>, +i: U32, +src: String, +cmd: String) -> IO(Unit):
  match names:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Con{+name, t}:
      do IO<Unit>:
        +dest : String = cmd ++ "/" ++ M.Multi.entry(i)
        +file : String = src ++ "/cmd/" ++ name ++ "/" ++ M.Multi.source(name)
        body : String <- MC.run("cat", [file])
        +entry : String = M.Multi.adapt(body, i)
        MC.check(Bool.not(String.is_empty(entry)), "review changed upstream entry point " ++ file)
        _ : String <- MC.run("mkdir", [dest])
        MC.write(dest ++ "/entry.go", entry)
        MC.entries(t, (i + 1 : U32), src, cmd)

def MC.source(have: Bool, +archive: String) -> IO(Unit):
  match have:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      do IO<Unit>:
        _ : String <- MC.run("curl", ["-fsSL", "--retry", "3", "-o", archive,
          "https://codeload.github.com/kubernetes/kubernetes/tar.gz/" ++ M.Multi.commit()])
        IO.pure(Unit, Unit{})

def MC.extract(done: Bool, +work: String, +archive: String) -> IO(Unit):
  match done:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      do IO<Unit>:
        MC.verify(archive, M.Multi.source_hash(), archive)
        _ : String <- MC.run("tar", ["-xzf", archive, "-C", work])
        IO.pure(Unit, Unit{})

def MC.build(+work: String, +archive: String, +arch: String, +node: Bool, +exe: String) -> IO(Unit):
  do IO<Unit>:
    +src : String = work ++ "/kubernetes-" ++ M.Multi.commit()
    +cmd : String = src ++ "/cmd/vk8s-multicall"
    extracted : Bool <- MC.exists(src ++ "/go.mod")
    MC.extract(extracted, work, archive)
    _ : String <- MC.run("mkdir", [cmd])
    MC.entries(M.Multi.commands(node), 0, src, cmd)
    MC.write(cmd ++ "/main.go", M.Multi.launcher(node))
    path : String <- IO.try(String, IO.get_env("PATH"))
    goroot : String <- MC.run("env", ["GOENV=off", "GOWORK=off", "GOTOOLCHAIN=" ++ M.Multi.go(), "go", "env", "GOROOT"])
    +env : +List<String> = M.Multi.tool_env(work, String.trim(goroot), path, arch, node)
    +ver : String <- MC.run("env", List.append(&2, String, env, ["go", "version"]))
    MC.check(String.starts_with(ver, "go version " ++ M.Multi.go() ++ " "), "unexpected compiler " ++ ver)
    _ : String <- MC.run("env", M.Multi.build(env, src, exe, node))
    _ : String <- MC.run("mv", [cmd, work ++ "/entry-" ++ M.Multi.role(node)])
    IO.pure(Unit, Unit{})

def MC.links(names: +List<String>, +dir: String, +first: String) -> IO(Unit):
  match names:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Con{name, t}:
      do IO<Unit>:
        _ : String <- MC.run("ln", ["-s", first, dir ++ "/" ++ name])
        MC.links(t, dir, first)

def MC.stage(names: +List<String>, +binary: String, +dir: String, expected: String) -> IO(Unit):
  match names:
    case Nil{}:
      IO.die(Unit, 1, "empty command set")
    case Con{+name, t}:
      do IO<Unit>:
        +dest : String = dir ++ "/" ++ name
        _ : String <- MC.run("mkdir", [dir])
        _ : String <- MC.run("cp", [binary, dest])
        MC.verify(dest, expected, binary)
        _ : String <- MC.run("chmod", ["755", dest])
        MC.links(t, dir, name)

def MC.prepare(hit: Bool, +work: String, +node: Bool, +bin: String, hash: String) -> IO(Unit):
  match hit:
    case True{}:
      MC.stage(M.Multi.commands(node), bin, work ++ "/bin/" ++ M.Multi.role(node), hash)
    case False{}:
      do IO<Unit>:
        +archive : String = work ++ "/src.tgz"
        have : Bool <- MC.exists(archive)
        MC.source(have, archive)
        +exe : String = work ++ "/" ++ M.Multi.role(node) ++ ".exe"
        MC.build(work, archive, "arm64", node, exe)
        MC.stage(M.Multi.commands(node), exe, work ++ "/bin/" ++ M.Multi.role(node), hash)
        _ : String <- MC.run("mv", [exe, bin])
        IO.pure(Unit, Unit{})

def MC.all(names: +List<String>, +root: String) -> IO(Bool):
  match names:
    case Nil{}:
      IO.pure(Bool, True{})
    case Con{name, t}:
      do IO<Bool>:
        ok : Bool <- MC.exists(root ++ "/" ++ name)
        rest : Bool <- MC.all(t, root)
        return ok && rest

def MC.pin(node: Bool) -> IO(String):
  match node:
    case False{}:
      IO.pure(String, M.Multi.control_hash())
    case True{}:
      do IO<String>:
        zig : Maybe<&2, String> <- MC.optional("zig", ["version"])
        return M.Multi.node_hash(Maybe.default(&2, String, zig, ""))

def MC.pinned(skip: Bool, node: Bool, cache: String, work: String, +hash: String) -> IO(Unit):
  match skip:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      do IO<Unit>:
        +bin : String = M.Multi.cache(cache, "arm64", hash)
        hit : Bool <- MC.exists(bin)
        MC.prepare(hit, work, node, bin, hash)

def MC.role(ready: Bool, +node: Bool, cache: String, work: String) -> IO(Unit):
  match ready:
    case False{}:
      IO.pure(Unit, Unit{})
    case True{}:
      do IO<Unit>:
        +hash : String <- MC.pin(node)
        MC.pinned(String.is_empty(hash), node, cache, work, hash)

def MC.guest(ok: Bool, +inputs: String, +cache: String, +work: String) -> IO(Unit):
  match ok:
    case False{}:
      IO.pure(Unit, Unit{})
    case True{}:
      do IO<Unit>:
        _ : String <- MC.run("mkdir", [work, work ++ "/bin"])
        _ : String <- MC.run("mkdir", ["-p", cache])
        control : Bool <- MC.all(M.Multi.commands(False{}), inputs)
        MC.role(control, False{}, cache, work)
        node : Bool <- MC.all(M.Multi.commands(True{}), inputs)
        MC.role(node, True{}, cache, work)

def MC.probe(+dir: String, +name: String, args: +List<String>, +expected: String) -> IO(Unit):
  do IO<Unit>:
    argv : +List<String> = List.append(&2, String, ["-i", "HOME=" ++ dir, "PATH=/usr/bin:/bin", dir ++ "/" ++ name], args)
    r : U32 & (String & String) <- IO.try(U32 & (String & String), Process.run("env", MC.argv(argv), "", 1048576, 15000))
    out : String <- MC.result(name, r)
    MC.check(String.contains(out, expected), "unexpected " ++ name ++ " response, expected " ++ expected)

def MC.smoke(names: +List<String>, +dir: String) -> IO(Unit):
  match names:
    case Nil{}:
      IO.pure(Unit, Unit{})
    case Con{+name, t}:
      do IO<Unit>:
        MC.probe(dir, name, M.Multi.version_args(name), M.Multi.version())
        MC.probe(dir, name, ["--help"], name)
        IO.print("PASS " ++ name ++ " version and help")
        MC.smoke(t, dir)

def MC.standalone(names: +List<String>, +arch: String, archive: String, +work: String) -> IO(Unit):
  match names:
    case Nil{}:
      IO.die(Unit, 1, "empty command set")
    case Con{+name, +t}:
      do IO<Unit>:
        MC.check(M.Multi.target(arch), "expected native, arm64 or amd64")
        +dir : String = work ++ "/bin"
        _ : String <- MC.run("mkdir", [work, dir])
        MC.build(work, archive, arch, False{}, dir ++ "/" ++ name)
        MC.links(t, dir, name)
        MC.smoke(Bool.pick(+List<String>, String.eq(arch, "native"), Con{name, t}, []), dir)

def MC.main(args: List<String>, +cwd: String) -> IO(Unit):
  match args:
    case [p, "guest", version, arch, inputs, cache, work]:
      MC.guest(M.Multi.supported(version, arch), M.Multi.path(cwd, inputs), M.Multi.path(cwd, cache), M.Multi.path(cwd, work))
    case [p, "build", arch, archive, work]:
      MC.standalone(M.Multi.commands(False{}), arch, M.Multi.path(cwd, archive), M.Multi.path(cwd, work))
    case _:
      IO.die(Unit, 1, "usage: guest VERSION ARCH INPUTS CACHE WORK | build ARCH ARCHIVE WORK")

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    cwd : String <- MC.run("pwd", [])
    MC.main(args, String.trim(cwd))
