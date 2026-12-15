import Base
import ../src/guest/supervise.bend as S

def T.check(+name: String, ok: Bool) -> IO(Unit):
  match ok:
    case True{}:
      IO.print("PASS " ++ name)
    case False{}:
      IO.print("FAIL " ++ name)

def main() -> IO(Unit):
  do IO<Unit>:
    T.check("one pass after startup", S.Sup.asset_due(True{}, 120)
      && Bool.not(S.Sup.asset_due(True{}, 119)) && Bool.not(S.Sup.asset_due(True{}, 240)))
    T.check("container nodes leave the shared cache alone", Bool.not(S.Sup.asset_due(False{}, 120)))
    +svcs : +List<S.Svc> = [
      S.Svc{"kine", "/bin/kine", [], "", 11, 0, 0n},
      S.Svc{"down", "/bin/down", [], "", 0, 1, 200n},
      S.Svc{"sibling", "/bin-old/kine", [], "", 12, 0, 0n},
      S.Svc{"other", "/bin/../other", [], "", 13, 0, 0n},
      S.Svc{"outside", "/tmp/tool", ["/bin/other"], "", 14, 0, 0n},
      S.Svc{"kubelet", "/bin/kubelet", [], "", 15, 1, 0n}]
    T.check("only running programs under the asset directory",
      String.eq(String.join(S.Sup.assets(svcs, "/bin"), "|"), "/bin/kine|/bin/kubelet"))
    T.check("only add runtime tools for a running bundled containerd",
      String.eq(String.join(S.Sup.assets.runtime(["/bin/kine", "/bin/containerd"], "/bin"), "|"),
        "/bin/runc|/bin/containerd-shim-runc-v2|/bin/kine|/bin/containerd"))
    T.check("no match on similar names or external paths",
      String.eq(String.join(S.Sup.assets.runtime(["/bin/containerd-old", "/other/containerd"], "/bin"), "|"),
        "/bin/containerd-old|/other/containerd"))
    T.check("stopped containerd leaves no hints",
      String.is_empty(String.join(S.Sup.assets.runtime(S.Sup.assets([
        S.Svc{"containerd", "/bin/containerd", [], "", 0, 1, 200n}], "/bin"), "/bin"), "|")))
    T.check("classic includes the multicall target even without a kubelet daemon",
      String.eq(String.join(S.Sup.assets.boot(["/bin/kube-apiserver"], "/bin"), "|"),
        "/bin/kubeadm|/bin/kubectl|/bin/kubelet|/bin/kube-apiserver"))
    T.check("standalone hints the shared file once",
      String.eq(String.join(S.Sup.assets.boot(["/bin/kube-apiserver", "/bin/kubelet"], "/bin"), "|"),
        "/bin/kubeadm|/bin/kubectl|/bin/kube-apiserver|/bin/kubelet"))
    T.check("worker includes read-only plugin sources and import tools",
      String.eq(String.join(S.Sup.assets.boot(["/bin/containerd"], "/bin"), "|"),
        "/bin/kubeadm|/bin/ctr|/bin/pause-image.tar|/bin/cni/bin/bridge|/bin/cni/bin/host-local|/bin/cni/bin/loopback|/bin/cni/bin/portmap|/bin/runc|/bin/containerd-shim-runc-v2|/bin/containerd"))
    T.check("other services add no startup files",
      String.eq(String.join(S.Sup.assets.boot(["/bin/containerd-old", "/else/kube-apiserver"], "/bin"), "|"),
        "/bin/containerd-old|/else/kube-apiserver"))
