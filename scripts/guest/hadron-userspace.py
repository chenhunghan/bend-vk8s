"""Build the ARM64 v1.36.6 root from pinned Hadron Cloud and Alpine inputs.

Read only the selected files from archives. No guest program runs on
the build host. The kernel and stage 0 BusyBox are packed separately.
"""
import argparse
import hashlib
import io
from pathlib import Path
import posixpath
import re
import subprocess
import tarfile


PINS = {
    "cloud0.tgz": "cea6ae9dad0c85bd713fd819e53e8cdc6db72f951d315379496100ab0c4efa1e",
    "cpio-2.15-r0.apk": "4703295a22b5028adf50398ca320ec6adc125c24acb49b04d02a7dc4ecdc776d",
    "iproute2-7.0.0-r0.apk": "fbcfeece6ecf0d8273e946dcfbafc22c5a86982273f6e7763db06a52a329786b",
    "iproute2-minimal-7.0.0-r0.apk": "5ef23a7fd11df32dae739de6f3faca463711809eeab0391c38ad268636ee0b70",
    "iproute2-ss-7.0.0-r0.apk": "aedabd90cdd393d3c90c3dd71d60d25722ab229e6b6e3e112c820f20c9b778dc",
    "iproute2-tc-7.0.0-r0.apk": "748f12e0d0f13503f113e36fe4f8e287541c5d51d8c9c8fae1e2dcf31a7db903",
    "ipset-7.24-r0.apk": "a45b39a598acd795a75ea2803276cbc45a76b1aa1f9abc2444f956b482a658f0",
    "libelf-0.195-r0.apk": "1c108314af454a885ac0b053201db57027470c4f2309412c016897e2a2bf5d0e",
}
CLOUD = re.compile(r"usr/lib/(?:[^/]+\.so[^/]*|xtables/[^/]+\.so)|usr/sbin/(?:xtables-(?:legacy|nft)-multi|conntrack)")


def inputs(directory):
    files = {}
    for name, digest in PINS.items():
        path = directory / name
        with path.open("rb") as stream:
            checksum = hashlib.sha256()
            for chunk in iter(lambda: stream.read(1 << 20), b""):
                checksum.update(chunk)
            if checksum.hexdigest() != digest:
                raise ValueError(f"unexpected SHA-256 for {name}")
            stream.seek(0)
            # APK v2 has separate gzip members for signature, control and data.
            cloud = name == "cloud0.tgz"
            with tarfile.open(fileobj=stream, mode="r:gz", ignore_zeros=not cloud) as archive:
                for member in archive:
                    p = member.name
                    if cloud:
                        if not CLOUD.fullmatch(p):
                            continue
                    elif p in ("sbin/ip", "sbin/tc", "sbin/ss", "sbin/bridge"):
                        p = "usr/" + p
                    elif p not in ("usr/sbin/ipset", "usr/bin/cpio") and not p.startswith(("usr/lib/libipset.so", "usr/lib/libelf")):
                        continue
                    if member.issym():
                        files[p] = (member.linkname, None)
                    elif member.isfile():
                        files[p] = ("", archive.extractfile(member).read())
    files.update({
        "usr/lib/libc.musl-aarch64.so.1": ("libc.so", None),
        "usr/bin/ip": ("../sbin/ip", None),
        "usr/bin/ss": ("../sbin/ss", None),
    })
    return files


def closure(files):
    # The container backend extracts with GNU cpio -D and
    # --no-absolute-filenames. A BusyBox applet lacks those options.
    if not files.get("usr/bin/cpio", ("", None))[1]:
        raise ValueError("missing GNU cpio")
    # Keep libgcc for setup scripts. Other dlopen users include the Bend TLS runtime and the iptables extensions.
    todo = ["usr/lib/" + name for name in ("libc.so", "ld-musl-aarch64.so.1", "libssl.so.3", "libcrypto.so.3", "libgcc_s.so.1")]
    todo.extend(p for p in files if p.startswith(("usr/sbin/", "usr/bin/", "usr/lib/xtables/")))
    selected = {}
    while todo:
        path = todo.pop()
        if path in selected:
            continue
        if path not in files:
            raise ValueError(f"missing dependency {path}")
        target, data = selected[path] = files[path]
        if target:
            linked = posixpath.join(posixpath.dirname(path), target)
            todo.append(posixpath.normpath(linked).lstrip("/"))
        else:
            info = subprocess.check_output(["llvm-readelf", "-d", "-"], input=data).decode()
            todo.extend("usr/lib/" + n for n in re.findall(r"NEEDED.*?\[(.*?)\]", info))
    return selected


def pack(directory, output):
    selected = closure(inputs(directory))
    with tarfile.open(output, "x") as archive:
        for path, (target, data) in sorted(selected.items()):
            member = tarfile.TarInfo(path)
            member.mode = 0o755
            if target:
                member.type = tarfile.SYMTYPE
                member.linkname = target
            else:
                member.size = len(data)
            archive.addfile(member, io.BytesIO(data) if data else None)


if __name__ == "__main__":
    import sys
    if sys.argv[1:] == ["--pins"]:
        for name, digest in PINS.items():
            repo = "community" if name.startswith("cpio-") else "main"
            print(name, digest, "cloud" if name == "cloud0.tgz" else repo)
        sys.exit(0)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("inputs", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    pack(args.inputs, args.output)
