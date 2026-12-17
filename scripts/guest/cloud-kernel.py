"""Check the Cloud kernel artifact before staging it for direct XZ boot."""
import argparse
import hashlib
import os
from pathlib import Path
import runpy
import tempfile
import zlib

RELEASE = "7.3.0-vk8s-hadron"
HERE = Path(__file__).resolve().parent
FRAGMENT = HERE / "hadron-arm64.config"


def validate(root):
    modules = root / "lib/modules" / RELEASE
    if list(modules.parent.iterdir()) != [modules]:
        raise ValueError(f"expected only {RELEASE} modules")
    config = root / "boot" / f"config-{RELEASE}"
    raw = (root / "Image").read_bytes()
    start = raw.find(b"IKCFG_ST\x1f\x8b")
    if raw[56:60] != b"ARM\x64" or start < 0:
        raise ValueError("expected an ARM64 Image with embedded configuration")
    if zlib.decompress(raw[start + 8:], 31) != config.read_bytes():
        raise ValueError("kernel and configuration do not match")
    settings = dict(line.split("=", 1) for line in config.read_text().splitlines()
                    if line.startswith("CONFIG_"))
    required = ["CONFIG_ARM64_4K_PAGES=y", "CONFIG_PAGE_REPORTING=y", "CONFIG_VIRTIO_BALLOON=m",
                "CONFIG_SQUASHFS_XZ=y", "CONFIG_XZ_DEC_ARM64=y", "CONFIG_MODULE_SIG_ALL=y"]
    for line in required + FRAGMENT.read_text().splitlines():
        if line.startswith("CONFIG_"):
            key, value = line.split("=", 1)
            if settings.get(key, "n") != value:
                raise ValueError(f"kernel requires {line}")
    # Cover all files consumed by modules.py, including the dependency order.
    files = [root / "Image", config, modules / "modules.builtin", modules / "modules.dep"]
    drivers = sorted(modules.rglob("*.ko"))
    if not drivers:
        raise ValueError("no kernel modules")
    return "".join(f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.relative_to(root)}\n"
                   for p in files + drivers)


def install(root, destination):
    if validate(root) != (root / "SHA256SUMS").read_text():
        raise ValueError("Cloud kernel artifact checksum mismatch")
    pack = runpy.run_path(str(HERE / "release-kernel.py"))["pack"]
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        packed = Path(tmp) / "Image"
        pack(root / "Image", (root / "Image").read_bytes(), packed)
        os.replace(packed, destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["seal", "install"])
    parser.add_argument("root", type=Path)
    parser.add_argument("destination", type=Path, nargs="?")
    args = parser.parse_args()
    if args.action == "seal":
        (args.root / "SHA256SUMS").write_text(validate(args.root))
    elif args.destination is None:
        parser.error("install requires a destination")
    else:
        install(args.root, args.destination)
