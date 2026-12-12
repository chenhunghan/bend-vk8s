#!/usr/bin/env python3
"""Exercise private staging with tiny local archives and a stand-in strip tool."""
import io
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile


guest = Path(__file__).resolve().parents[1] / "scripts/guest"
plugins = ["cni/bin/" + name for name in ("bridge", "host-local", "loopback", "portmap")]


def archive(names, extra=None, mode="w:gz"):
    data = io.BytesIO()
    with tarfile.open(fileobj=data, mode=mode) as tar:
        for name, content in {**{n: b"binary" for n in names}, **(extra or {})}.items():
            entry = tarfile.TarInfo(name)
            entry.mode = 0o755
            entry.size = len(content)
            tar.addfile(entry, io.BytesIO(content))
    return data.getvalue()


def check(work, arch, suffix):
    script = work / "scripts/guest"
    script.mkdir(parents=True)
    shutil.copy(guest / "fetch-assets.sh", script)
    (script / "pins.sh").write_text("INPUTS_MIRROR=offline\npin_ok() { test -f \"$2\"; }\npin_get() { exit 2; }\n")
    strip = work / "strip"
    strip.write_text("""#!/bin/bash
set -eu
[ "$1" = --strip-all ]
shift
for file; do
  [ -x "$file" ]
  echo stripped >> "$file"
done
""")
    strip.chmod(0o755)
    assets = work / "out/assets"
    assets.mkdir(parents=True)
    (assets / f"krouter{suffix}.tgz").write_bytes(archive(["kube-router"]))
    gv = ["runsc", "containerd-shim-runsc-v1", "gvisor-bin/gvisor_sentry",
          "gvisor-bin/runsc-netgofer", "gvisor-bin/checkpointgofer", "gvisor-bin/runsc-metric-server"]
    (assets / f"gvisor{suffix}.tbz").write_bytes(archive(gv, mode="w:bz2"))
    control = "kine etcd etcdctl etcdutl kube-apiserver kube-controller-manager kube-scheduler konnectivity-server"
    node = "kubelet kubeadm kubectl containerd containerd-shim-runc-v2 runc ctr pause-image.tar"
    dest = assets / f"v1.36.6{suffix}/bin"
    (dest / "images").mkdir(parents=True)
    (dest / "images/keep").write_bytes(b"saved")
    env = dict(os.environ, ARCH=arch, K8S="v1.36.6", LLVM_STRIP=str(strip))
    for missing in (False, True):
        inner = archive(["release/" + n for n in node.split() + plugins if not (missing and n == "ctr")])
        full = archive(["release/" + n for n in control.split()],
                       {f"release/kubernetes-v1.36.6-{arch}.tar.gz": inner})
        (assets / f"full{suffix}.tgz").write_bytes(full)
        result = subprocess.run(["bash", script / "fetch-assets.sh"], env=env, capture_output=True)
        assert bool(result.returncode) == missing, result.stderr
        assert (dest / "images/keep").read_bytes() == b"saved"
        for name in plugins + gv[:4] + ["kube-router", "konnectivity-server"]:
            assert (dest / name).read_bytes() == b"binarystripped\n"
        assert (dest / "ctr").read_bytes() == b"binary"
        assert all(not (dest / name).exists() for name in gv[4:])
        assert not list(assets.glob(".fetch-*"))
    print("PASS", arch, "plugin stripping, image preservation and missing-input recovery")


with tempfile.TemporaryDirectory() as tmp:
    for arch, suffix in (("arm64", ""), ("amd64", "-amd64")):
        check(Path(tmp) / arch, arch, suffix)
