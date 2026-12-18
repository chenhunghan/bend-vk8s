"""Apply the bend-vmm XZ and connected LAN changes to an isolated copy for the two host builders.

Remove this wrapper and both patches when the BendHub pin includes
direct XZ boot and persistent Mac LAN senders. Keep the import names
so compact-bend can still verify the emitted C effect.
"""
import hashlib
import os
import re
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

pin = "0x2324e729258ea5021b37b97947af4c3f"
files = {
    "host/hvf.bend": ("c8723cb4d983b5a7bf20d3765ec1809fe5e7d65a6c4781a7e3253572bf24ee1e",
                      "b7abc4479ebef3eeac818de9eb08186d742461776348d96d00f11bf745fee1ec"),
    "src/boot/image.bend": ("4aeeeb575661a4888f1f6d5f07aa2cb4055372d08387850b9396a1f4e83b6880",
                            "509c043a7dfa1a0f798e6dd3acd7803d42050e683435328043d598eb20230608"),
    "host/hvf.c": ("e924c960b2e8dbd99117ef625dd6c2a1ecf31782f4f61de59d4c1549f991dee1",
                   "bf43e96b72b3e7b132e18308243403a9a8811a6c622b17c61a6648bb35a15f45"),
}


def verify(directory, stage):
    for name, hashes in files.items():
        if hashlib.sha256((directory / name).read_bytes()).hexdigest() != hashes[stage]:
            raise ValueError(f"unexpected bend-vmm {name}, review the VMM patches")


def compile_host(args):
    cache = Path(os.environ.get("BEND_LIB", Path.home() / ".bend/lib")).resolve()
    source = Path("host/vk8s.bend").read_text()
    if f"import {pin}/main.bend as V" not in source:
        raise ValueError("review the VMM patches for the new VMM pin")
    with tempfile.TemporaryDirectory(prefix="vk8s-bend-") as tmp:
        lib = Path(tmp)
        if not (cache / pin).exists():
            # Ask Bend to fetch and verify the original package on a cold build.
            probe = lib / "fetch.bend"
            probe.write_text(f"import {pin}/src/boot/image.bend as I\n")
            subprocess.run(["bend", str(probe), "--check-only"], check=True)
        # Bend resolves real paths before naming imports. Symlinks out of
        # BEND_LIB turn named packages into invalid relative paths.
        for name in set(re.findall(r"^import ([a-z0-9-]+@[0-9.]+)/", source, re.M)):
            entry = cache / "names" / name
            if not entry.is_file():
                continue  # Bend fetches missing packages into the temporary library.
            package = entry.read_text().strip()
            if not re.fullmatch(r"0x[0-9a-f]{32}", package):
                raise ValueError(f"invalid Bend package hash for {name}")
            (lib / "names").mkdir(exist_ok=True)
            shutil.copyfile(entry, lib / "names" / name)
            if (cache / package).is_dir() and not (lib / package).exists():
                shutil.copytree(cache / package, lib / package)
        vmm = lib / pin
        shutil.copytree(cache / pin, vmm)
        verify(vmm, 0)
        for name in ("kernel-xz.patch", "lan-connected.patch"):
            patch = Path(__file__).with_name("patches") / name
            subprocess.run(["patch", "-s", "-f", "-F", "0", "-p1"], cwd=vmm,
                           input=patch.read_bytes(), check=True)
        verify(vmm, 1)
        return subprocess.call(["bend", *args], env=dict(os.environ, BEND_LIB=str(lib)))


if __name__ == "__main__":
    sys.exit(compile_host(sys.argv[1:]))
