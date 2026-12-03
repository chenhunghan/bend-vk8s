import Base
import ../src/guest/sysop.bend as Y

# What PID 1 prints on the console (src/guest/sysop.bend, the console
# section), run. The token shape is kubeadm's BootstrapTokenPattern
# (k8s.io/cluster-bootstrap/token/api/types.go:
# ^([a-z0-9]{6})\.([a-z0-9]{16})$); the line is the one
# `kubeadm init phase bootstrap-token` prints
# (cmd/kubeadm/app/cmd/phases/init/bootstraptoken.go:
# "[bootstrap-token] Using token: %s\n"); the time prefix follows the
# kernel's printk ("[%5lu.%06lu]", kernel/printk/printk.c print_time)
# with one decimal.

def T.report(+name: String, +got: String, +want: String, ok: Bool) -> IO(Unit):
  match ok:
    case True{}:
      IO.print("PASS " ++ name)
    case False{}:
      IO.print("FAIL " ++ name ++ ": got " ++ got ++ ", want " ++ want)

def T.check(+name: String, +got: String, +want: String) -> IO(Unit):
  T.report(name, got, want, String.eq(got, want))

def main() -> IO(Unit):
  do IO<Unit>:
    T.check("redact: kubeadm's Using token line",
      Y.Sysop.redact("[bootstrap-token] Using token: abcdef.0123456789abcdef\n"),
      "[bootstrap-token] Using token: abcdef.<redacted>\n")
    T.check("redact: every token of a text, the rest kept",
      Y.Sysop.redact("[bootstrap-token] Configured RBAC rules\n[bootstrap-token] Using token: 7x9k2q.p4mz8w1v6c3n0b5y\nkubeadm join 10.10.0.2:6443 --token 7x9k2q.p4mz8w1v6c3n0b5y --discovery-token-ca-cert-hash sha256:00ff\n"),
      "[bootstrap-token] Configured RBAC rules\n[bootstrap-token] Using token: 7x9k2q.<redacted>\nkubeadm join 10.10.0.2:6443 --token 7x9k2q.<redacted> --discovery-token-ca-cert-hash sha256:00ff\n")
    T.check("redact: a token at the very start and end", Y.Sysop.redact("abcdef.0123456789abcdef"), "abcdef.<redacted>")
    T.check("redact: no token, unchanged", Y.Sysop.redact("[addons] Applied essential addon: kube-proxy\n"),
      "[addons] Applied essential addon: kube-proxy\n")
    T.check("redact: not a token shape (upper case, too long, too short, a longer word)",
      Y.Sysop.redact("ABCDEF.0123456789ABCDEF abcdef.0123456789abcdef0 abcdef.0123456789abcde xabcdef.0123456789abcdef"),
      "ABCDEF.0123456789ABCDEF abcdef.0123456789abcdef0 abcdef.0123456789abcde xabcdef.0123456789abcdef")
    T.check("redact: empty", Y.Sysop.redact(""), "")
    T.check("stamp: boot", Y.Sysop.stamp(0), "[    0.0] ")
    T.check("stamp: 12.3 s", Y.Sysop.stamp(123), "[   12.3] ")
    T.check("stamp: past the width", Y.Sysop.stamp(1234567), "[123456.7] ")
    T.check("since: a VM's PID 1 counts from the kernel's boot", U32.show(Y.Sysop.since(1, 4, 123)), "123")
    T.check("since: another process counts from its own start", U32.show(Y.Sysop.since(4242, 4, 123)), "119")
    T.check("since: PID 1 that started late (a container) counts from its start", U32.show(Y.Sysop.since(1, 86400, 86523)), "123")
    T.check("captured: kubeadm", Bool.show(Y.Sysop.captured("/var/lib/vcluster/bin/kubeadm")), "True")
    T.check("captured: not another program", Bool.show(Y.Sysop.captured("/var/lib/vcluster/bin/kubectl")), "False")
    T.check("captured: not a name that ends in kubeadm", Bool.show(Y.Sysop.captured("/bin/notkubeadm")), "False")
