import Base
import ../src/guest/multicall.bend as M

# Proposed: guest packaging contracts from the ARM64 v1.36.6 build
# (docs/ref/kube-multicall.md, scripts/guest/sets.txt). These commands
# belong to vk8s guest disks and have no counterpart in vcluster.
law multicall.control:
  {M.Multi.commands(False{}) == ["kube-apiserver", "kube-controller-manager", "kube-scheduler", "kubectl"] : +List<String>}

law multicall.worker:
  {M.Multi.commands(True{}) == ["kubelet", "kubeadm"] : +List<String>}

law multicall.pinned:
  {M.Multi.supported("v1.36.6", "arm64") == True{} : Bool}

law multicall.other_version:
  {M.Multi.supported("v1.35.0", "arm64") == False{} : Bool}

law multicall.other_arch:
  {M.Multi.supported("v1.36.6", "amd64") == False{} : Bool}

law multicall.unknown_zig:
  {M.Multi.node_hash("unknown") == "" : String}

# The upstream cmd entry points have exactly one package and main.
law multicall.missing_entry:
  {M.Multi.adapt("package main\n", 0) == "" : String}

law multicall.duplicate_entry:
  {M.Multi.adapt("package main\nfunc main() {\n}\nfunc main() {\n}\n", 0) == "" : String}

# Proposed: the worker overlay must never hide kubectl's resource flags.
law multicall.control_full_cli:
  {M.Multi.overlay_flags(False{}) == [] : +List<String>}

law multicall.worker_cli:
  {M.Multi.overlay_flags(True{}) == ["-overlay=cmd/vk8s-multicall/node.json"] : +List<String>}

# Proposed: one release executable when both complete roles are present.
# Partial builds still have independent downloads and toolchain pins.
law multicall.shared_entries:
  {M.Multi.entries(True{}, True{}) == ["kube-apiserver", "kube-controller-manager", "kube-scheduler", "kubectl", "kubelet", "kubeadm"] : +List<String>}

law multicall.worker_only:
  for +zig: String
  {M.Multi.shared_hash(False{}, True{}, zig) == "" : String}

law multicall.control_only:
  for +zig: String
  {M.Multi.shared_hash(True{}, False{}, zig) == "" : String}

law multicall.shared_unknown:
  {M.Multi.shared_hash(True{}, True{}, "unknown") == "" : String}

# Proposed: independent builds keep the compiler options of their pins.
law multicall.independent_flags:
  for +node: Bool
  {M.Multi.role_flags(node, False{}) == M.Multi.overlay_flags(node) : +List<String>}
