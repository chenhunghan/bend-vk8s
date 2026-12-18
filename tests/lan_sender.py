"""Test the connected LAN sender in the emitted, compacted release build."""
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
probe = runpy.run_path(str(root / "tests/pinned_vmm.py"))
host = probe["compiler"]["host_runtime"](probe["xz"])


def section(start, end):
    i = host.index(start)
    return host[i:host.index(end, i)]


with tempfile.TemporaryDirectory() as tmp:
    header = (section("#define HVF_LAN_FRAME ", "// Hvf.lan_open(dir,")
              + section("// A packet to one peer.", "// Hvf.lan_send(name,")
              + section("static uint32_t hvf_lan_piece(", "static Term hvf_lan_read("))
    (Path(tmp) / "sender.h").write_text(header)
    for flags in [["-DMOCK_LAN"]] + ([[]] if sys.platform == "linux" else []):
        subprocess.run(["cc", "-Wall", "-Wextra", "-Werror", "-pthread", *flags,
                        "-I", tmp, root / "tests/lan_sender.c", "-o", "sender"], cwd=tmp, check=True)
        subprocess.run(["./sender"], cwd=tmp, timeout=15, check=True)
