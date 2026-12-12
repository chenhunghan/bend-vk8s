#!/usr/bin/env python3
"""Offline guest packaging checks using tiny files and one sqfstar worker."""
import gzip
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile


guest = Path(__file__).resolve().parents[1] / "scripts/guest"
install = runpy.run_path(str(guest / "install-kernel.py"))["install"]


def check_kernel(work):
    raw = work / "raw"
    image = work / "Image"
    raw.write_bytes(bytes(56) + b"ARM\x64" + bytes(256 * 1024))
    install(raw, image)
    packed = image.read_bytes()
    assert gzip.decompress(packed) == raw.read_bytes()
    assert len(packed) < raw.stat().st_size
    install(raw, image)
    assert image.read_bytes() == packed
    for data in (packed, b"abcdzimg" + bytes(64)):
        raw.write_bytes(data)
        install(raw, image)
        assert image.read_bytes() == data
    raw.write_bytes(b"bad")
    before = image.read_bytes()
    try:
        install(raw, image)
    except ValueError:
        pass
    else:
        raise AssertionError("invalid raw image accepted")
    assert image.read_bytes() == before
    print("PASS gzip round trip, reproducibility, prepacked input and failed replacement")


def check_roles(work):
    source = work / "all files"
    staged = work / "staged"
    out = work / "sets"
    for tree in (source, staged):
        (tree / "cni/bin").mkdir(parents=True)
        (tree / "cni/bin/link").symlink_to("../../kubelet")
        (tree / "cni/bin/bridge").write_bytes(b"bridge")
        (tree / "kubelet").write_bytes(b"node")
        (tree / "kubelet").chmod(0o755)
    (source / "kubectl").write_bytes(b"control")
    out.mkdir()
    (out / "images.img").touch()
    env = dict(os.environ, SQFSTAR_PROCESSORS="1")
    subprocess.run([guest / "mksets.sh", source, out], env=env, check=True)
    assert sorted(p.name for p in out.iterdir()) == ["control-plane.img", "node.img"]
    reference = work / "reference.img"
    subprocess.run([guest / "mksqfs.sh", reference, staged], env=env, check=True)
    assert reference.read_bytes() == (out / "node.img").read_bytes()
    assert shutil.which("unsquashfs")
    assert subprocess.check_output(["unsquashfs", "-processors", "1", "-cat",
                                    out / "control-plane.img", "kubectl"]) == b"control"
    print("PASS streamed role matches staged image, separate control plane and stale role cleanup")


with tempfile.TemporaryDirectory() as tmp:
    check_kernel(Path(tmp))
    check_roles(Path(tmp))
