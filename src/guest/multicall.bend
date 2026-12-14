import Base
import ./controller_entry.bend as CE

# The upstream revision, source digest, compiler and output digests move
# together. Each guest role gets an independent executable. The worker
# entry points require cgo and a toolchain-specific ELF pin.
def Multi.major() -> String:
  "1"

def Multi.minor() -> String:
  "36"

def Multi.version() -> String:
  "v" ++ Multi.major() ++ "." ++ Multi.minor() ++ ".6"

def Multi.commit() -> String:
  "1b2171b110bb2a2542e1322035c6583ec86eb976"

def Multi.source_hash() -> String:
  "53f24f30a8d3db882e3965d8296f57552cef170a9972e1c0d5b3f3d363505c68"

def Multi.go() -> String:
  "go1.26.10"

# CurlyRouter uses tokens. Without a colon the pinned template generator
# only emits quoted literals and fixed capture groups. Bound that fast
# path to short, valid UTF-8 expressions. Validate all others eagerly.
def Multi.route_path() -> String:
  "/vendor/github.com/emicklei/go-restful/v3/path_expression.go"

def Multi.route_hash() -> String:
  "e57648399f77c03f3da37b3f5ab6c7cad2d46e49b1f7a3b61c0ee1d1081fdfb6"

def Multi.routes(body: String) -> String:
  +lines = String.lines(body)
  +head tail = List.take(&2, String, lines, 19n) List.drop(&2, String, lines, 34n)
  fields decl = List.take(&2, String, head, 11n) List.drop(&2, String, head, 11n)
  String.join(fields, "\n") ++ "\n\t\"sync\"\n\t\"unicode/utf8\"\n" ++ String.join(decl, "\n")
    ++ "\n\tMatcher routeMatcher\n\tSource string\n\ttokens []string\n}\n\n"
    ++ "type routeMatcher struct {\n\tsource string\n\tonce sync.Once\n\tre *regexp.Regexp\n}\n\n"
    ++ "func (m *routeMatcher) regexp() *regexp.Regexp {\n"
    ++ "\tm.once.Do(func() { if m.re == nil { m.re = regexp.MustCompile(m.source) } })\n\treturn m.re\n}\n\n"
    ++ "func (m *routeMatcher) MatchString(s string) bool { return m.regexp().MatchString(s) }\n"
    ++ "func (m *routeMatcher) FindStringSubmatch(s string) []string { return m.regexp().FindStringSubmatch(s) }\n\n"
    ++ "func newPathExpression(path string) (*pathExpression, error) {\n"
    ++ "\texpr, literals, names, count, tokens := templateToRegularExpression(path)\n"
    ++ "\tvar re *regexp.Regexp\n"
    ++ "\tif len(expr) > 512 || strings.Contains(path, \":\") || !utf8.ValidString(expr) {\n"
    ++ "\t\tvar err error\n\t\tre, err = regexp.Compile(expr)\n\t\tif err != nil { return nil, err }\n\t}\n"
    ++ "\treturn &pathExpression{literals, names, count, routeMatcher{source: expr, re: re}, expr, tokens}, nil\n}\n"
    ++ String.join(tail, "\n")

# These v1.36.6 test helpers have ordinary Go filenames. They initialize
# fake clients in every control-plane process. Kubeadm needs its own
# fake client for dry runs, so keep the worker source tree intact.
def Multi.policy_helper() -> String:
  "/staging/src/k8s.io/apiserver/pkg/admission/plugin/policy/generic/policy_test_context.go"

def Multi.queue_helper() -> String:
  "/pkg/scheduler/backend/queue/testing.go"

def Multi.control_hash() -> String:
  "35e510835cccdc4cd9bb102a445dfb84805e1a279404f07018fc9ce6bd4dd099"

def Multi.node_hash(+zig: String) -> String:
  Bool.pick(String, String.eq(zig, "0.14.1"),
    "a4c9265083435737891d140139e8f0a891f3672a5eab7144e4bdc143a4ee1af4",
    Bool.pick(String, String.eq(zig, "0.17.1"),
      "33363ccf5999af23bf57eaddcf9a66d6064eaba738f2b25861dc83d15168719e", ""))

def Multi.supported(version: String, arch: String) -> Bool:
  String.eq(version, Multi.version()) && String.eq(arch, "arm64")

def Multi.commands(node: Bool) -> +List<String>:
  match node:
    case True{}:
      ["kubelet", "kubeadm"]
    case False{}:
      ["kube-apiserver", "kube-controller-manager", "kube-scheduler", "kubectl"]

def Multi.source(+name: String) -> String:
  Bool.pick(String, String.eq(name, "kube-apiserver"), "apiserver.go",
    Bool.pick(String, String.eq(name, "kube-controller-manager"), "controller-manager.go",
      Bool.pick(String, String.eq(name, "kube-scheduler"), "scheduler.go", name ++ ".go")))

def Multi.entry(i: U32) -> String:
  "entry" ++ U32.show(i)

# Keep all upstream imports, comments and command-specific startup logic.
# Accept exactly one package declaration and one entry point.
def Multi.count(lines: +List<String>, +key: String) -> U32:
  match lines:
    case Nil{}:
      0
    case Con{h, t}:
      (Bool.pick(U32, String.eq(h, key), 1, 0) + Multi.count(t, key) : U32)

def Multi.rewrite(lines: +List<String>, +pkg: String) -> +List<String>:
  match lines:
    case Nil{}:
      []
    case Con{+h, t}:
      line = Bool.pick(String, String.eq(h, "package main"), "package " ++ pkg,
        Bool.pick(String, String.eq(h, "func main() {"), "func Main() {", h))
      Con{line, Multi.rewrite(t, pkg)}

def Multi.adapt(+text: String, i: U32) -> String:
  +lines = String.lines(text)
  p f = Multi.count(lines, "package main") Multi.count(lines, "func main() {")
  Bool.pick(String, U32.is_eq(p, 1) && U32.is_eq(f, 1),
    String.join(Multi.rewrite(lines, Multi.entry(i)), "\n"), "")

# Emit the role's closed dispatch table into the Go main package. No
# argument from the cluster is interpreted as a package or source name.
def Multi.imports(+root: String, names: +List<String>, +i: U32) -> String:
  match names:
    case Nil{}:
      ""
    case Con{h, t}:
      "\"" ++ root ++ "/" ++ Multi.entry(i) ++ "\"\n" ++ Multi.imports(root, t, (i + 1 : U32))

def Multi.cases(names: +List<String>, +i: U32) -> String:
  match names:
    case Nil{}:
      ""
    case Con{h, t}:
      "case \"" ++ h ++ "\": " ++ Multi.entry(i) ++ ".Main()\n" ++ Multi.cases(t, (i + 1 : U32))

def Multi.simple(root: String, +names: +List<String>) -> String:
  imports cases = Multi.imports(root, names, 0) Multi.cases(names, 0)
  "package main\nimport (\n\"os\"\n\"path/filepath\"\n" ++ imports
    ++ ")\nfunc main(){\nswitch filepath.Base(os.Args[0]) {\n" ++ cases
    ++ "default: os.Exit(64)\n}\n}\n"

def Multi.controllers(node: Bool) -> String:
  match node:
    case True{}:
      ""
    case False{}:
      CE.Controller.entry()

def Multi.paired(node: Bool) -> String:
  match node:
    case True{}:
      ""
    case False{}:
      "if filepath.Base(os.Args[0]) == \"kube-controller-manager\" && len(os.Args)>1 && os.Args[1]==\"--vk8s-paired-v1\" { controllers(os.Args[2:]); return }\n"

def Multi.launcher(+node: Bool) -> String:
  +names = Multi.commands(node)
  imports cases = Multi.imports("k8s.io/kubernetes/cmd/vk8s-multicall", names, 0) Multi.cases(names, 0)
  "package main\nimport (\n\"os\"\n\"path/filepath\"\n" ++ imports
    ++ ")\n" ++ Multi.controllers(node) ++ "func main(){\n" ++ Multi.paired(node)
    ++ "switch filepath.Base(os.Args[0]) {\n" ++ cases
    ++ "default: os.Exit(64)\n}\n}\n"

def Multi.metadata(+pkg: String) -> String:
  +x = " -X k8s.io/" ++ pkg ++ "."
  x ++ "gitVersion=" ++ Multi.version() ++ x ++ "gitMajor=" ++ Multi.major() ++ x ++ "gitMinor=" ++ Multi.minor()
    ++ x ++ "gitCommit=" ++ Multi.commit() ++ x ++ "gitTreeState=dirty"
    ++ x ++ "buildDate=2026-10-27T12:02:52Z"

def Multi.ldflags(node: Bool) -> String:
  "-s -w" ++ Bool.pick(String, node, " -linkmode=internal", "")
    ++ Multi.metadata("client-go/pkg/version") ++ Multi.metadata("component-base/version")

def Multi.compile_env(node: Bool) -> +List<String>:
  match node:
    case True{}:
      ["CGO_ENABLED=1", "CC=zig cc -target aarch64-linux-gnu.2.17", "CGO_CFLAGS=-O2 -g0", "CGO_LDFLAGS=-O2 -g0"]
    case False{}:
      ["CGO_ENABLED=0"]

def Multi.role(node: Bool) -> String:
  Bool.pick(String, node, "node", "control-plane")

def Multi.base_env(work: String, +root: String, path: String) -> +List<String>:
  ["-u", "GOOS", "-u", "GOARCH", "-u", "GOWORK", "-u", "GOEXPERIMENT", "-u", "GOARM64", "-u", "GOAMD64",
     "-u", "CGO_CPPFLAGS", "-u", "CGO_CXXFLAGS", "-u", "CGO_FFLAGS",
     "GOENV=off", "GOFLAGS=", "GOTOOLCHAIN=local", "GOMAXPROCS=2", "GOMEMLIMIT=1450MiB",
     "GOROOT=" ++ root, "PATH=" ++ root ++ "/bin:" ++ path, "GOCACHE=" ++ work ++ "/objects"]

def Multi.tool_env(base: +List<String>, +arch: String, node: Bool) -> +List<String>:
  target = Bool.pick(+List<String>, String.eq(arch, "native"), ["GOPROXY=off"], ["GOPROXY=off", "GOOS=linux", "GOARCH=" ++ arch])
  List.append(&2, String, base,
    List.append(&2, String, target, Multi.compile_env(node)))

# kubeadm uses the generic CLI printers. Only the unused builder and
# filename flags pull in cli-runtime/resource and Kustomize. Hide these
# three files from the node build alone. kubectl needs the full package.
def Multi.node_overlay() -> String:
  +dir : String = "\"staging/src/k8s.io/cli-runtime/pkg/genericclioptions/"
  "{\"Replace\":{" ++ dir ++ "builder_flags.go\":\"\","
    ++ dir ++ "builder_flags_fake.go\":\"\"," ++ dir ++ "filename_flags.go\":\"\"}}"

def Multi.overlay_flags(node: Bool) -> +List<String>:
  Bool.pick(+List<String>, node, ["-overlay=cmd/vk8s-multicall/node.json"], [])

def Multi.build(env: +List<String>, src: String, exe: String, +node: Bool) -> +List<String>:
  args : +List<String> = ["go", "-C", src, "build", "-p", "1", "-mod=vendor", "-buildvcs=false", "-trimpath",
    "-tags=selinux,notest,grpcnotrace", "-ldflags=" ++ Multi.ldflags(node)]
  List.append(&2, String, env, List.append(&2, String, args,
    List.append(&2, String, Multi.overlay_flags(node), ["-o", exe, "./cmd/vk8s-multicall"])))

def Multi.cache(cache: String, arch: String, expected: String) -> String:
  cache ++ "/kube-" ++ Multi.version() ++ "-" ++ arch ++ "-" ++ expected

def Multi.path(+cwd: String, +p: String) -> String:
  Bool.pick(String, String.starts_with(p, "/"), p, cwd ++ "/" ++ p)

def Multi.target(+arch: String) -> Bool:
  String.eq(arch, "native") || String.eq(arch, "arm64") || String.eq(arch, "amd64")

def Multi.version_args(name: String) -> +List<String>:
  Bool.pick(+List<String>, String.eq(name, "kubectl"), ["version", "--client"], ["--version"])
