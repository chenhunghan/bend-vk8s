#!/usr/bin/env python3
"""Check managed DNS manifests and fallback with no API server or VM."""
import os
from pathlib import Path
import re
import subprocess
import tempfile


def render(name):
    return subprocess.check_output(["bend", "tests/local_dns.bend", name], text=True)


def tool(path, body):
    path.write_text("#!/bin/sh\nset -eu\n" + body)
    path.chmod(0o700)


stock, local, restore, start, expand = map(render, ("stock", "local", "restore", "start", "expand"))
check = render("check")
before = stock.strip().split("\n---\n")
after = local.strip().split("\n---\n")
assert len(before) == len(after) == 6
assert before[:4] == after[:4] and before[5] == after[5]
assert restore.strip() == before[4]
deployment = after[4]
assert 'image: registry.k8s.io/pause:3.10.2\n          command: ["/coredns"]' in deployment
assert 'imagePullPolicy: Never' in deployment
assert 'runAsNonRoot: true' in deployment and 'runAsUser: 1001' in deployment
assert 'allowPrivilegeEscalation: false' in deployment
assert deployment.count('readOnly: true') == 6
assert deployment.count('hostPath:') == 4
assert 'mountPath: /lib/ld-musl-aarch64.so.1' in deployment
assert 'mountPath: /usr/lib\n' in deployment
for path in ('/var/lib/vcluster/bin/kubelet', '/assets/guest/etc/ssl/certs/ca-certificates.crt',
             '/assets/guest/usr/lib/libc.so',
             '/assets/guest/usr/lib'):
    assert f'path: {path}\n' in deployment
print('PASS only the Deployment changes, with read-only mounts and non-root DNS')

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    for folder in ('run', 'bin', 'var/lib/vcluster/bin', 'etc/vk8s'):
        (root / folder).mkdir(parents=True)
    (root / 'run/vk8s-stock-deployment.yaml').write_text(restore)
    (root / 'run/vk8s-dns.yaml').write_text(local)
    (root / 'etc/vk8s/coredns.yaml').write_text(stock)
    tool(root / 'bin/busybox', 'exec "$@"\n')
    tool(root / 'var/lib/vcluster/bin/kubelet', """
[ "$1" = -version ]
[ "$FAIL" != probe ]
echo "$VERSION"
echo "linux/arm64, go1.26.10, test"
""")
    tool(root / 'var/lib/vcluster/bin/kubectl', """
[ "$1" = --kubeconfig ]
shift 2
case "$*" in
 "apply -f "*) test -s "$3"; step=${3##*/} ;;
 "-n kube-system rollout status deployment/coredns "*) step=ready ;;
 "-n kube-system get deployment coredns "*) echo "$COMMAND"; step=get ;;
 *) exit 99 ;;
esac
echo "$step" >>calls
[ "$step" != "$FAIL" ]
""")
    def run(script, fail="", version="CoreDNS-1.14.2", ok=True, command="/coredns"):
        calls = root / 'calls'
        calls.write_text("")
        shell = re.sub(r"(?<![\w./-])/(?:bin/busybox|var/lib/|etc/|run/)",
                       lambda m: str(root) + m[0], script)
        status = subprocess.run(["sh", "-c", shell], cwd=root, timeout=10,
                                env=dict(os.environ, FAIL=fail, VERSION=version, COMMAND=command))
        assert (status.returncode == 0) == ok
        return calls.read_text().splitlines()

    marker = root / 'run/vk8s-local-dns'
    assert run(start) == ['coredns.yaml']
    assert run(expand) == []
    (root / 'run/vk8s-local-proxy').write_text('v1\n')
    for error, version, expected in [
        ('probe', '', []), ('', 'CoreDNS-1.14.20', []),
        ('vk8s-dns.yaml', 'CoreDNS-1.14.2', ['vk8s-dns.yaml']),
    ]:
        assert run(start, error, version) == expected + ['coredns.yaml']
        assert not marker.exists()
        (root / 'run/coredns').unlink()
    assert run(check) == []
    assert run(start) == ['vk8s-dns.yaml']
    assert run(check) == ['ready']
    assert run(check, 'ready', command='/custom') == ['ready', 'get']
    assert marker.is_file()
    assert run(check, 'ready') == ['ready', 'get', 'vk8s-stock-deployment.yaml']
    assert not marker.exists() and run(check) == []
    (root / 'run/coredns').unlink()
    assert run(start) == ['vk8s-dns.yaml']
    assert marker.is_file()
    restore_dns = start.splitlines()[0] + "\n" + expand
    for error in ('vk8s-stock-deployment.yaml', 'ready'):
        run(restore_dns, error, ok=False)
        assert marker.is_file()
    assert run(restore_dns) == ['vk8s-stock-deployment.yaml', 'ready']
    assert not marker.exists() and run(restore_dns) == []
    assert run(check) == []
    print('PASS version check, rollout fallback and retry before worker expansion')
