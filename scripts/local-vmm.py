#!/usr/bin/env python3
"""Compile the vk8s host against an explicit local bend-vmm checkout."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def compile_host(checkout, args):
    root = Path(__file__).resolve().parents[1]
    vmm = Path(checkout).resolve(strict=True)
    source = root / "host/vk8s.bend"
    match = re.search(r"^import (0x[0-9a-f]{32})/main\.bend as V$", source.read_text(), re.M)
    if not match:
        sys.exit("cannot identify the bend-vmm pin in host/vk8s.bend")
    pin = match[1]
    if not (vmm / "host/hvf.c").is_file() or not (vmm / "main.bend").is_file():
        sys.exit(f"expected a bend-vmm checkout at {vmm}")

    # Keep one relative import path per library, including from nested
    # modules. Never replace the pin in the checkout or Bend's shared cache.
    with tempfile.TemporaryDirectory(prefix="vk8s-local-") as tmp:
        tree = Path(tmp)
        (tree / "src").symlink_to(root / "src")
        (tree / "vmm").symlink_to(vmm)
        for path in (root / "host").rglob("*"):
            if not path.is_file():
                continue
            target = tree / path.relative_to(root)
            target.parent.mkdir(parents=True, exist_ok=True)
            if path.suffix != ".bend":
                target.symlink_to(path)
                continue
            prefix = "../" * len(target.parent.relative_to(tree).parts)
            text = path.read_text().replace(f"import {pin}/", f"import {prefix}vmm/")
            target.write_text(text)
        print(f"local bend-vmm {vmm} replaces {pin} for this build", file=sys.stderr)
        return subprocess.call(["bend", str(tree / "host/vk8s.bend"), *args])


if __name__ == "__main__":
    sys.exit(compile_host(sys.argv[1], sys.argv[2:]))
