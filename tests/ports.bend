import Base
import ../src/cli/ports.bend as PT

# Tests for src/cli/ports.bend. The values are the design's
# (docs/ref/isolated-instances.md): defaults 15001/32000/16400, settings
# in 32001..32767, the ~/.vk8s/ports and ~/.vk8s/reserved-ports files.

def report(name: String, got: String, want: String, ok: Bool) -> IO(Unit):
  match ok:
    case True{}:
      IO.print("PASS " ++ name)
    case False{}:
      IO.print("FAIL " ++ name ++ ": got " ++ got ++ ", want " ++ want)

def check(name: String, +got: String, +want: String) -> IO(Unit):
  report(name, got, want, String.eq(got, want))

def X.res(r: Result<&2, &2, String, PT.Ports>) -> String:
  match r:
    case Done{p}:
      PT.Ports.show(p)
    case Fail{e}:
      "refused: " ++ e

def X.bool(b: Bool) -> String:
  match b:
    case True{}:
      "yes"
    case False{}:
      "no"

def X.file() -> String:
  "VK8S_CACHE_PORT=32100\nVK8S_LAYERS_PORT=32110\nVK8S_NODEHOST_PORT=32200\n"

def main() -> IO(Unit):
  do IO<Unit>:
    check("no setting", X.res(PT.Ports.of("", "", "")), "VK8S_CACHE_PORT=15001 VK8S_LAYERS_PORT=32000 VK8S_NODEHOST_PORT=16400")
    check("one setting", X.res(PT.Ports.of("", "32110", "")), "VK8S_CACHE_PORT=15001 VK8S_LAYERS_PORT=32110 VK8S_NODEHOST_PORT=16400")
    check("file round trip", X.res(PT.Ports.settle("", "", "", True{}, "/h/.vk8s/ports", PT.Ports.file(PT.Ports{32100, 32110, 32200}))),
      "VK8S_CACHE_PORT=32100 VK8S_LAYERS_PORT=32110 VK8S_NODEHOST_PORT=32200")
    check("file value read", PT.Ports.get(X.file(), "VK8S_LAYERS_PORT"), "32110")
    check("file value absent", PT.Ports.get(X.file(), "VK8S_OTHER"), "")
    check("file out of range", X.res(PT.Ports.settle("", "", "", True{}, "/h/.vk8s/ports", "VK8S_CACHE_PORT=40000\n")),
      "refused: /h/.vk8s/ports: VK8S_CACHE_PORT=40000: a vk8s port setting must lie in 32001..32767 with all its 4 ports (at most 32764), or be unset for the default 15001")
    check("setting repeats file", X.res(PT.Ports.settle("32100", "32110", "32200", True{}, "/h/.vk8s/ports", X.file())),
      "VK8S_CACHE_PORT=32100 VK8S_LAYERS_PORT=32110 VK8S_NODEHOST_PORT=32200")
    check("setting changes file", X.res(PT.Ports.settle("32104", "", "", True{}, "/h/.vk8s/ports", X.file())),
      "refused: this home uses ports VK8S_CACHE_PORT=32100 VK8S_LAYERS_PORT=32110 VK8S_NODEHOST_PORT=32200 (/h/.vk8s/ports); unset VK8S_CACHE_PORT or set it to 32100")
    check("first non-default command writes", X.bool(PT.Ports.write_due(False{}, PT.Ports{15001, 32110, 16400})), "yes")
    check("default home writes nothing", X.bool(PT.Ports.write_due(False{}, PT.Ports{15001, 32000, 16400})), "no")
    check("reserved port taken", X.bool(PT.Ports.taken(False{}, "10443\n11000\n", 11000)), "yes")
    check("unreserved port free", X.bool(PT.Ports.taken(False{}, "10443\n11000\n", 11001)), "no")
    check("no reserved file", X.bool(PT.Ports.taken(False{}, "", 10443)), "no")
