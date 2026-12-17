import Base
import ./multicall.bend as M

# Keep the separate per-pod shim. Only replace the v2.2.3 daemon
# and client from the same unmodified ARM64 release.
def Containerd.commands() -> +List<String>:
  ["containerd", "ctr"]

def Containerd.known(daemon: String, client: String) -> Bool:
  String.starts_with(daemon, "3767af0036181088921aefcf99fc3bbef208d88cc697b7a79b8960b6525c2470 ")
    && String.starts_with(client, "a914e8d53d71ac29cb3971e445733af4a3c41db22c0e485e4b220ee8687d5d5c ")

def Containerd.commit() -> String:
  "77c84241c7cbdd9b4eca2591793e3d4f4317c590"

def Containerd.source_hash() -> String:
  "0ce440562ff34854017776452abf38c8089fd28009f4c1d9ccd9d8fd8a647c08"

def Containerd.output(+zig: String) -> String:
  Bool.pick(String, String.eq(zig, "0.14.1"),
    "8348711da907d2a6dc6603f7ba71202a14c767dcc32fe4ca3ce623f9c0958f56",
    Bool.pick(String, String.eq(zig, "0.17.1"),
      "195e9280b5e567181fa95f31aef1a83f5300077693854d62c235de8db697a809", ""))

def Containerd.module() -> String:
  "github.com/containerd/containerd/v2"

def Containerd.launcher() -> String:
  M.Multi.simple(Containerd.module(), Containerd.commands())

def Containerd.build(env: +List<String>, src: String, exe: String) -> +List<String>:
  +x = " -X " ++ Containerd.module() ++ "/version."
  flags = "-ldflags=-s -w -bindnow -linkmode=internal" ++ x ++ "Version=v2.2.3"
    ++ x ++ "Revision=" ++ Containerd.commit() ++ x ++ "Package=" ++ Containerd.module() ++ M.Multi.musl_loader()
  args : +List<String> = ["go", "-C", src, "build", "-p", "1", "-buildmode=pie", "-tags=urfave_cli_no_docs"]
  List.append(&2, String, M.Multi.tool_env(env, "arm64", True{}, True{}), List.append(&2, String, args,
    List.append(&2, String, M.Multi.compact_flags(),
      ["-buildvcs=false", "-mod=vendor", "-trimpath", flags, "-o", exe, "."])))

# Both upstream packages install a process-wide cli.VersionPrinter.
# Defer setup until the selected command constructs its app.
def Containerd.setup(lines: +List<String>) -> +List<String>:
  match lines:
    case Nil{}:
      []
    case Con{+h, t}:
      line = Bool.pick(String, String.eq(h, "func init() {"), "func setupCLI() {",
        Bool.pick(String, String.eq(h, "\tapp := cli.NewApp()"), "\tsetupCLI()\n" ++ h, h))
      Con{line, Containerd.setup(t)}

def Containerd.cli(body: String) -> String:
  +lines = String.lines(body)
  inits apps = M.Multi.count(lines, "func init() {") M.Multi.count(lines, "\tapp := cli.NewApp()")
  Bool.pick(String, U32.is_eq(inits, 1) && U32.is_eq(apps, 1),
    String.join(Containerd.setup(lines), "\n"), "")
