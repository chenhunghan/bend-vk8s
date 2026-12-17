"""Offline checks for the ARM64 root. No guest or downloads."""
from pathlib import Path
import runpy
import subprocess
import sys
import os
import tarfile
import tempfile
from unittest.mock import patch


module = runpy.run_path(str(Path(__file__).resolve().parents[1] / "scripts/guest/hadron-userspace.py"))
pack = module["pack"]
closure = module["closure"]
files = {
    "usr/bin/cpio": ("", b"gnu cpio"),
    "usr/lib/libgcc_s.so.1": ("", b"libgcc"),
    "usr/lib/ld-musl-aarch64.so.1": ("/usr/lib/libc.so", None),
    "usr/lib/libc.so": ("", b"musl"),
    "usr/lib/libcrypto.so.3": ("", b"crypto"),
    "usr/lib/libssl.so.3": ("", b"ssl"),
    "usr/lib/xtables/libxt_set.so": ("", b"set"),
    "usr/lib/libmnl.so.0": ("libmnl.so.0.2.0", None),
    "usr/lib/libmnl.so.0.2.0": ("", b"mnl"),
    "usr/lib/unused.so": ("", b"unused"),
}


def readelf(command, *, input):
    assert command == ["llvm-readelf", "-d", "-"]
    return b"(NEEDED) Shared library: [libmnl.so.0]" if input == b"set" else b""


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    (root / "cloud0.tgz").write_bytes(b"corrupt")
    first = root / "first.tar"
    try:
        pack(root, first)
    except ValueError as error:
        assert "SHA-256" in str(error)
    else:
        raise AssertionError("accepted unknown layer")
    assert not first.exists()
    print("PASS unknown Cloud layer rejected before packing")

    with patch("subprocess.check_output", readelf), patch.dict(pack.__globals__, inputs=lambda _: files):
        second = root / "second.tar"
        pack(root, first)
        pack(root, second)
        assert first.read_bytes() == second.read_bytes()
        with tarfile.open(first) as archive:
            assert set(archive.getnames()) == files.keys() - {"usr/lib/unused.so"}
            assert archive.getmember("usr/lib/libmnl.so.0").linkname == "libmnl.so.0.2.0"
            assert archive.extractfile("usr/bin/cpio").read() == b"gnu cpio"
        print("PASS deterministic root retains loader, TLS and xtables dependencies")
        initramfs = root / "initramfs"
        initramfs.mkdir()
        links = Path(__file__).resolve().parents[1] / "scripts/guest/links.py"
        subprocess.run([sys.executable, links, first, initramfs, "/assets/guest"], check=True)
        assert os.readlink(initramfs / "var/run") == "../run"
        assert os.readlink(initramfs / "usr/bin/cpio") == "/assets/guest/usr/bin/cpio"
        print("PASS ip netns and runc share /run and cpio comes from the disk")
        incomplete = files.copy()
        del incomplete["usr/lib/libmnl.so.0.2.0"]
        try:
            closure(incomplete)
        except ValueError as error:
            assert "libmnl.so.0.2.0" in str(error)
        else:
            raise AssertionError("missing target accepted")
        print("PASS missing transitive library rejected")

try:
    closure(dict(files, **{"usr/bin/cpio": ("/bin/busybox", None)}))
except ValueError as error:
    assert "GNU cpio" in str(error)
else:
    raise AssertionError("accepted a cpio applet without safe extraction flags")
print("PASS container root requires GNU cpio")
