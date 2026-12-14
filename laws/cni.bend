import Base
import ../src/guest/cni.bend as C

# Proposed: vk8s packaging of the v1.9.1 plugins in scripts/guest/fetch-assets.sh.
law cni.commands:
  {C.Cni.commands() == ["bridge", "host-local", "loopback", "portmap"] : +List<String>}

law cni.extra:
  {C.Cni.exact("bin\n", "bridge\nhost-local\nloopback\nportmap\ntuning\n") == False{} : Bool}

law cni.unknown:
  {C.Cni.input("flannel") == "" : String}

# Proposed: even a matching plugin digest cannot authorize another name.
law cni.unknown_digest:
  for digest: String
  {C.Cni.known("flannel", digest) == False{} : Bool}
