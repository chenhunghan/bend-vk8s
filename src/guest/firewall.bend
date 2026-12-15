import Base

# The ARM64 kube-router v2.12.0 release member, before or after
# fetch-assets.sh runs llvm-strip. Older input directories have the former.
# Preserve custom binaries and every guest outside the multicall catalog.
def Firewall.known(digest: String) -> Bool:
  +line = digest
  String.starts_with(line, "819392fc4ad4574ce7239a57756a97473df282f78562f2615f19b2a1ef0a7b41 ")
    || String.starts_with(line, "17a19f5f3cb3ab840918cd9365e2bd8675eb20833e5a48a3d531317478abc324 ")

def Firewall.commit() -> String:
  "6e325beb97be4c653d9a79b04c45c02ed44d84d9"

def Firewall.archive() -> String:
  "4f2dc17552eb95e16d9ce00f64f2db4d88e78874e20f763e0989432f26565567"

def Firewall.command() -> String:
  "e016580249965a7f5d3482059c56bb22704d3e5847a86c781ccb701009710c3b"

def Firewall.output() -> String:
  "7b067ea5d9254ce309cd7175a7f53cdd8f7e06130072d7223c930951845ac5ab"

def Firewall.go() -> String:
  "go1.27.5"

def Firewall.ldflags() -> String:
  +x : String = " -X github.com/cloudnativelabs/kube-router/v2/pkg/version."
  x ++ "Version=v2.12.0" ++ x ++ "BuildDate=2026-11-02T01:03:46Z"

def Firewall.build(env: +List<String>, src: String, exe: String) -> +List<String>:
  List.append(&2, String, env, ["GOOS=linux", "GOARCH=arm64", "CGO_ENABLED=0",
    "go", "-C", src, "build", "-p", "1", "-mod=readonly", "-buildvcs=false", "-trimpath",
    "-ldflags=-s -w" ++ Firewall.ldflags(),
    "-o", exe, "./cmd/kube-router"])

# The source hash fixes the line numbers in pkg/cmd/kube-router.go.
# No controller implementation is changed. Remove the other controllers'
# imports, cleanup, startup and EndpointSlice index. Keep only the three
# caches in netpol.Informers. GetNodeObject still fetches the local node.
def Firewall.omit(+n: U32) -> Bool:
  U32.is_eq(n, 13) || U32.is_eq(n, 15) || U32.is_eq(n, 16) || U32.is_eq(n, 18)
    || U32.is_eq(n, 49) || U32.is_eq(n, 50) || U32.is_eq(n, 52)
    || U32.is_eq(n, 57) || U32.is_eq(n, 58) || U32.is_eq(n, 60)
    || (U32.is_ge(n, 116) && U32.is_le(n, 121))
    || U32.is_eq(n, 131) || U32.is_eq(n, 132)
    || U32.is_eq(n, 157) || U32.is_eq(n, 158) || U32.is_eq(n, 160)
    || (U32.is_ge(n, 165) && U32.is_le(n, 172))
    || (U32.is_ge(n, 237) && U32.is_le(n, 273))
    || (U32.is_ge(n, 301) && U32.is_le(n, 311))

def Firewall.line(n: U32, original: String) -> String:
  match n:
    case 107:
      "// CleanupConfigAndExit cleans the network policy controller's rules."
    case 130:
      "\tif !kr.Config.RunFirewall || kr.Config.RunRouter || kr.Config.RunServiceProxy || kr.Config.RunLoadBalancer || kr.Config.EnableCNI {\n"
        ++ "\t\treturn errors.New(\"vk8s kube-router supports only the network policy controller\")"
    case _:
      original

def Firewall.lines(xs: +List<String>, +n: U32) -> +List<String>:
  match xs:
    case Nil{}:
      []
    case Con{h, t}:
      +rest = Firewall.lines(t, (n + 1 : U32))
      Bool.pick(+List<String>, Firewall.omit(n), rest, Con{Firewall.line(n, h), rest})

def Firewall.adapt(body: String) -> String:
  "// Modified by vk8s for network policy only. See src/guest/firewall.bend.\n"
    ++ String.join(Firewall.lines(String.lines(body), 1), "\n")

# Only the firewall command's dependency closure is added to the
# Kubernetes vendor tree. Use the same client-go and netlink as kubelet.
def Firewall.modules() -> String:
  "# github.com/coreos/go-iptables v0.8.0\n## go 1.16\ngithub.com/coreos/go-iptables/iptables\n"
    ++ "# github.com/hashicorp/go-version v1.9.0\ngithub.com/hashicorp/go-version\n"
    ++ "# github.com/cloudnativelabs/kube-router/v2 v2.12.0\n## go 1.26.0\n"
    ++ "github.com/cloudnativelabs/kube-router/v2/internal/nlretry\n"
    ++ "github.com/cloudnativelabs/kube-router/v2/pkg/cmd\n"
    ++ "github.com/cloudnativelabs/kube-router/v2/pkg/controllers/netpol\n"
    ++ "github.com/cloudnativelabs/kube-router/v2/pkg/healthcheck\n"
    ++ "github.com/cloudnativelabs/kube-router/v2/pkg/metrics\n"
    ++ "github.com/cloudnativelabs/kube-router/v2/pkg/options\n"
    ++ "github.com/cloudnativelabs/kube-router/v2/pkg/svcip\n"
    ++ "github.com/cloudnativelabs/kube-router/v2/pkg/utils\n"
    ++ "github.com/cloudnativelabs/kube-router/v2/pkg/version\n"

def Firewall.iptables() -> String:
  "48d679f4287e901385f1707d83e8e766089feee5ec36d0810b23d3b7ddeec4d1"

def Firewall.version_hash() -> String:
  "b6c05489bf11a28c81cf38119782284c859d6c2d193b811d3f0117592eb31fcb"

def Firewall.entry_hash() -> String:
  "2a24b98deff3e4ddf7bd741ef35ff1f560dcfc73bfac709fa34d4e1e7d1b4d5d"

# Keep the upstream main wrapper, including its nonzero exit on error.
# The Kubernetes packages already register --version. Reset pflag only
# inside the dedicated kube-router process before it installs its flags.
def Firewall.entry_line(+s: String) -> String:
  Bool.pick(String, String.eq(s, "func Main() error {"), "func run() error {\n\tpflag.CommandLine = pflag.NewFlagSet(os.Args[0], pflag.ExitOnError)",
    Bool.pick(String, String.eq(s, "\tif err := Main(); err != nil {"), "\tif err := run(); err != nil {", s))

def Firewall.entry_lines(xs: +List<String>) -> +List<String>:
  match xs:
    case Nil{}:
      []
    case Con{h, t}:
      Con{Firewall.entry_line(h), Firewall.entry_lines(t)}

def Firewall.entry(body: String) -> String:
  String.join(Firewall.entry_lines(String.lines(body)), "\n")
