#!/usr/bin/env python3
"""Read back regular files and check top-level command links before install."""
import os
from pathlib import Path
import subprocess
import sys


def verify(image, root, entry):
    source = root / entry
    if source.is_symlink():
        if len(entry.parts) == 1:
            tool = os.environ.get("UNSQUASHFS", "unsquashfs")
            listing = subprocess.check_output(
                [tool, "-processors", "1", "-mem", "8M", "-no-wildcards", "-lln", image, entry],
                text=True)
            suffix = f" squashfs-root/{entry} -> {os.readlink(source)}"
            if not any(line.startswith("l") and line.endswith(suffix) for line in listing.splitlines()):
                raise SystemExit(f"{image}: wrong symlink for {entry}")
        return
    if source.is_dir():
        for name in sorted(os.listdir(source)):
            verify(image, root, entry / name)
        return
    tool = os.environ.get("UNSQUASHFS", "unsquashfs")
    args = [tool, "-processors", "1", "-mem", "8M", "-no-wildcards", "-cat", image, entry]
    with source.open("rb") as original, subprocess.Popen(args, stdout=subprocess.PIPE) as reader:
        while True:
            chunk = original.read(128 * 1024)
            if reader.stdout.read(128 * 1024) != chunk:
                raise SystemExit(f"{image}: contents differ for {entry}")
            if not chunk:
                break
        if reader.wait():
            raise SystemExit(f"{image}: failed to decode {entry}")


if __name__ == "__main__":
    image, root, *entries = sys.argv[1:]
    for entry in entries:
        verify(image, Path(root), Path(entry))
