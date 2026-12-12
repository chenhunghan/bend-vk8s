"""Install the optional arm64 kernel as a reproducible gzip stream.

Keep kernel.sh's raw Image for QEMU and SHA256SUMS. The VMM inflates
gzip directly into guest RAM. Also accept prepacked kernel directories.
"""
import gzip
import os
from pathlib import Path
import shutil
import sys
import tempfile


def install(source, destination):
    with source.open("rb") as src:
        head = src.read(64)
        src.seek(0)
        packed = head.startswith(b"\x1f\x8b") or head[4:8] == b"zimg"
        if not packed and head[56:60] != b"ARM\x64":
            raise ValueError(f"{source} is not an arm64 Image")
        with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
            image = Path(tmp) / "Image"
            with image.open("wb") as dst:
                if packed:
                    shutil.copyfileobj(src, dst, 128 * 1024)
                else:
                    with gzip.GzipFile(filename="", mode="wb", fileobj=dst,
                                       compresslevel=6, mtime=0) as stream:
                        shutil.copyfileobj(src, stream, 128 * 1024)
            os.replace(image, destination)


if __name__ == "__main__":
    install(Path(sys.argv[1]), Path(sys.argv[2]))
