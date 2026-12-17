#!/usr/bin/env python3
"""Exercise the guest shell fragments with fake tools in a temporary directory."""
import json
import os
import re
from pathlib import Path
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
manifest = (root / "scripts/guest/flannel.yaml").read_text()
assert 'if [ -s /etc/cni/net.d/05-vk8s.conflist ]' in manifest


def render(mode):
    cmd = ["bend", "tests/local_network.bend", mode]
    return subprocess.check_output(cmd, cwd=root, text=True)


def executable(path, script):
    path.write_text("#!/bin/sh\nset -eu\n" + script)
    path.chmod(0o700)


setup, expand, proxy = render("setup"), render("activate"), render("proxy")
with tempfile.TemporaryDirectory() as tmp:
    base = Path(tmp).resolve()
    for folder in ("etc/cni/net.d", "etc/vk8s", "opt/cni/bin", "var/lib/vk8s-host",
                   "var/lib/vcluster/bin", "usr/sbin", "bin", "run/flannel"):
        (base / folder).mkdir(parents=True, exist_ok=True)
    (base / "etc/vk8s/flannel.yaml").write_text(manifest)
    executable(base / "bin/busybox", """
case "$1" in
 hostname) echo solo ;;
 sleep) exit 0 ;;
 ln|sed|grep|mv|seq|rm) exec "$@" ;;
 *) exit 92 ;;
esac
""")
    for name in ("bridge", "host-local", "portmap"):
        executable(base / "opt/cni/bin" / name, "exit 93\n")
    executable(base / "var/lib/vcluster/bin/kubectl", """
[ "$1" = --kubeconfig ]
shift 2
if [ "$3" = rollout ]; then echo "$6" >>timeouts; fi
case "$*" in
 "wait --for=create --for=jsonpath={.spec.podCIDR} --timeout=30s node/solo")
   [ "$FAIL" != registration ] && touch allocated ;;
 "get nodes "*) test -e allocated || exit 98; echo "$NODES" ;;
 "-n kube-flannel get daemonset "*) echo "$DS" ;;
 "apply -f "*/vk8s-stock-deployment.yaml) echo dns-stock >>calls ;;
 "apply -f "*)
   if grep -q 'nodeSelector: .*vk8s-deferred' "$3"; then
     echo defer >>calls
     [ "$FAIL" != defer ]
   else
     echo stock >>calls
     [ "$FAIL" != stock ]
   fi ;;
 "-n kube-system rollout status deployment/coredns "*) echo dns-ready >>calls; [ "$FAIL" != dns-ready ] ;;
 "-n kube-system rollout status "*) echo proxy-ready >>calls; [ "$FAIL" != proxy-ready ] ;;
 "-n kube-flannel rollout status "*) echo rollout >>calls; [ "$FAIL" != rollout ] ;;
 *) exit 94 ;;
esac
""")
    executable(base / "usr/sbin/iptables", """
echo "nat $*" >>calls
[ "$FAIL" != nat ]
""")
    conf = base / "etc/cni/net.d/05-vk8s.conflist"
    marker = base / "var/lib/vk8s-host/local-pods-v1"
    subnet = base / "run/flannel/subnet.env"

    def run(script, nodes="solo=10.244.0.0/24;", ds="", fail="", success=True):
        calls = base / "calls"
        calls.write_text("")
        (base / "timeouts").write_text("")
        (base / "allocated").unlink(missing_ok=True)
        # Rewrite absolute guest paths once, including nested /assets paths.
        script = re.sub(r"(?<![\w./-])/(?:assets/|bin/busybox|usr/sbin/|var/lib/|etc/|opt/|run/)",
                        lambda m: str(base) + m[0], script)
        proc = subprocess.run(["sh", "-c", script], cwd=base, timeout=10,
                              env=dict(os.environ, NODES=nodes, DS=ds, FAIL=fail))
        assert (proc.returncode == 0) == success, (proc, calls.read_text())
        return calls.read_text().splitlines()

    for nodes in ("", "solo=;", "solo=10.244.1.0/24;", "other=10.244.0.0/24;",
                  "solo=10.244.0.0/24;worker=10.244.1.0/24;"):
        assert run(setup, nodes=nodes) == ["stock"]
    assert run(setup, ds="kube-flannel-ds=") == ["stock"]
    custom = conf.with_name("custom.conf")
    custom.touch()
    assert run(setup) == ["stock"]
    custom.unlink()
    assert run(setup, fail="defer") == ["defer", "stock"]
    assert run(setup, fail="nat")[-1] == "stock"
    assert not marker.exists() and not conf.exists()
    print("PASS unknown topology, active Flannel, custom CNI and setup failure use stock networking")

    for state in ("", "kube-flannel-ds=vk8s-deferred"):
        calls = run(setup, ds=state)
        assert calls == ["defer", "nat -w -t nat -A POSTROUTING -s 10.244.0.0/24 ! -d 10.244.0.0/16 -o eth0 -j MASQUERADE"]
        before = conf.read_bytes()
        net = json.loads(before)
        bridge, portmap = net["plugins"]
        assert net["name"] == "cbr0" and bridge["bridge"] == "cni0"
        assert bridge["ipam"]["ranges"] == [[{"subnet": "10.244.0.0/24"}]]
        assert bridge["ipam"]["type"] == "host-local" and bridge["hairpinMode"]
        assert portmap["capabilities"]["portMappings"]
        assert marker.is_file()
        assert run(expand, fail="stock", success=False) == ["stock"]
        assert run(expand, fail="rollout", success=False) == ["stock", "rollout"]
        assert run(expand, success=False) == ["stock", "rollout"]
        assert marker.is_file()
        subnet.write_text("FLANNEL_SUBNET=10.244.0.1/24\n")
        assert run(expand) == ["stock", "rollout"]
        assert not marker.exists() and before == conf.read_bytes()
        conf.unlink()
        subnet.unlink()
    print("PASS first boot and restart keep the bridge through expansion, failure and retry")

    executable(base / "var/lib/vcluster/bin/kubeadm", """
case "$*" in
 "init phase addon kube-proxy --config $PWD/var/lib/vcluster/kubeadm.yaml --kubeconfig $PWD/var/lib/vcluster/pki/super-admin.conf") ;;
 *) exit 95 ;;
esac
mode=${VK8S_LOCAL_PROXY-stock}
echo "proxy-$mode" >>calls
[ "$FAIL" != "proxy-$mode" ]
""")
    tools = base / "assets/guest/usr/sbin"
    libs = base / "assets/guest/usr/lib/aarch64-linux-gnu"
    tools.mkdir(parents=True)
    (libs / "xtables").mkdir(parents=True)
    executable(tools / "xtables-nft-multi", "exit 97")
    loader = libs / "ld-linux-aarch64.so.1"
    proxy_marker = base / "run/vk8s-local-proxy"
    assert run(proxy, fail="registration") == ["proxy-stock", "stock"]
    assert run(proxy, nodes="") == ["proxy-stock", "stock"]
    assert run(proxy, fail="defer") == ["defer", "proxy-stock", "stock"]
    for version, fail, expected in (
        ("missing-loader", "", ["proxy-stock"]),
        ("v1.37.0", "", ["proxy-stock"]),
        ("v1.36.6", "proxy-v1", ["proxy-v1", "proxy-stock"]),
        ("v1.36.6", "proxy-ready", ["proxy-v1", "proxy-ready", "proxy-stock"]),
        ("v1.36.6", "", ["proxy-v1", "proxy-ready"]),
    ):
        if version != "missing-loader":
            executable(loader, "exit 96")
        executable(base / "var/lib/vcluster/bin/kubelet", f'echo "Kubernetes {version}"')
        assert run(proxy, fail=fail)[2:] == expected
        if expected[-1] == "proxy-ready":
            assert proxy_marker.is_file()
            assert run(expand, fail="proxy-stock", success=False) == ["proxy-stock"]
            assert run(expand, fail="proxy-ready", success=False) == ["proxy-stock", "proxy-ready"]
            assert marker.is_file() and proxy_marker.is_file()
            subnet.write_text("FLANNEL_SUBNET=10.244.0.1/24\n")
            dns_marker = base / "run/vk8s-local-dns"
            dns_marker.write_text("v1\n")
            assert run(expand, fail="dns-ready", success=False) == ["dns-stock", "dns-ready"]
            assert all(p.is_file() for p in (marker, proxy_marker, dns_marker))
            assert run(expand) == ["dns-stock", "dns-ready", "proxy-stock", "proxy-ready", "stock", "rollout"]
            assert (base / "timeouts").read_text().splitlines() == ["--timeout=150s"] * 3
            assert not any(p.exists() for p in (marker, proxy_marker, dns_marker))
            marker.write_text("local-pods-v1\n")
            proxy_marker.write_text("v1\n")
            assert run(expand) == ["proxy-stock", "proxy-ready", "stock", "rollout"]
            assert (base / "timeouts").read_text().splitlines() == ["--timeout=210s"] * 2
            assert not marker.exists()
        assert not proxy_marker.exists()
        conf.unlink()
        marker.unlink(missing_ok=True)
        (base / "run/kube-proxy").unlink(missing_ok=True)
    print("PASS proxy version and library fallback, rollout failure and worker retry")
