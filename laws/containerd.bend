import Base
import ../src/guest/containerd.bend as D

# Proposed: vk8s packaging of containerd v2.2.3 cmd/containerd/main.go
# and cmd/ctr/main.go. Keep the separately invoked shim unchanged.
law containerd.commands:
  {D.Containerd.commands() == ["containerd", "ctr"] : +List<String>}

law containerd.custom_daemon:
  for +client: String
  {D.Containerd.known("custom", client) == False{} : Bool}

law containerd.no_zig:
  {D.Containerd.output("") == "" : String}
