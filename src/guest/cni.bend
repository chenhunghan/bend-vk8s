import Base
import ./multicall.bend as M

# The exact v1.9.1 bundle from fetch-assets.sh after llvm-strip.
# Only this set can be replaced as a unit. Names determine argv[0].
def Cni.commands() -> +List<String>:
  ["bridge", "host-local", "loopback", "portmap"]

def Cni.input(name: String) -> String:
  match name:
    case "bridge":
      "be7b685275cfea7b073b66e34e2352b1674a07e7c50cd28515d7712adfa4831b"
    case "host-local":
      "12891c124ae2327907151db5fe96b72151d1639cd5394c48c18c9eba9d61df20"
    case "loopback":
      "55daf20bda8cb674cf52eb7da3991b4800f26aa039ac3646683ba1c8762bc546"
    case "portmap":
      "d984cfd1a42483e230f57cd74c62db33204f042fa6eabfdd611c6f08496a4bf9"
    case _:
      ""

def Cni.commit() -> String:
  "adc3e6b5b581638afbd194cf2e9319ecbb0151a1"

def Cni.source_hash() -> String:
  "3b723ab805f716f03820dfeee4289181d9ade76a34d628f9bb36120e44fe767e"

def Cni.output() -> String:
  "bbc712106aff0dd1a997f108b626f865800556a9c91832d08cf14d54cc8bba37"

# One main followed by its support files. Write fresh packages in the
# extracted tree so test files and dependencies remain untouched.
def Cni.folder(name: String) -> String:
  match name:
    case "portmap":
      "meta/portmap"
    case "host-local":
      "ipam/host-local"
    case n:
      "main/" ++ n

def Cni.files(name: String) -> +List<String>:
  match name:
    case "portmap":
      ["main.go", "chain.go", "portmap_iptables.go", "portmap_nftables.go", "utils.go"]
    case "host-local":
      ["main.go", "dns.go"]
    case n:
      [n ++ ".go"]

def Cni.adapt(text: String, +i: U32, main: Bool) -> String:
  +lines = String.lines(text)
  p f = M.Multi.count(lines, "package main") M.Multi.count(lines, "func main() {")
  Bool.pick(String, U32.is_eq(p, 1) && U32.is_eq(f, Bool.pick(U32, main, 1, 0)),
    String.join(M.Multi.rewrite(lines, M.Multi.entry(i)), "\n"), "")

# The role stager replaces this entire directory. Preserve custom trees.
def Cni.exact(top: String, files: String) -> Bool:
  String.eq(top, "bin\n") && String.eq(files, String.join(Cni.commands(), "\n") ++ "\n")

def Cni.launcher() -> String:
  +names = Cni.commands()
  imports cases = M.Multi.imports("github.com/containernetworking/plugins", names, 0) M.Multi.cases(names, 0)
  "package main\nimport (\n\"os\"\n\"path/filepath\"\n" ++ imports
    ++ ")\nfunc main(){\nswitch filepath.Base(os.Args[0]) {\n" ++ cases
    ++ "default: os.Exit(64)\n}\n}\n"

def Cni.build(env: +List<String>, src: String, exe: String) -> +List<String>:
  List.append(&2, String, M.Multi.tool_env(env, "arm64", False{}),
    ["go", "-C", src, "build", "-p", "1", "-mod=vendor", "-buildvcs=false", "-trimpath",
     "-ldflags=-s -w -X github.com/containernetworking/plugins/pkg/utils/buildversion.BuildVersion=v1.9.1", "-o", exe, "."])
