"""Emit and verify the host builds' pinned C effect without creating a VM."""
import re
import runpy
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
compiler = runpy.run_path(str(root / "scripts/compact-bend.py"))
pin = re.search(r"^import (0x[0-9a-f]{32})/main\.bend as V$",
                (root / "host/vk8s.bend").read_text(), re.M)[1]

# Referencing one harmless file operation emits the same C effect as
# vk8s. No VM is created and neither the pin nor Bend's cache is changed.
with tempfile.TemporaryDirectory() as tmp:
    program = Path(tmp) / "probe.bend"
    program.write_text(f"""import Base
import {pin}/host/hvf.bend as H
import bend-kube-runtime@0.12.0.0/src/json.bend as J

def main() -> IO(Unit):
  do IO<Unit>:
    ws : +List<U32> <- H.Hvf.path_facts("LICENSE")
    IO.print(U32.show(Maybe.default(&2, U32, List.head(&2, U32, ws), 0)))
""")
    generated = program.with_suffix(".c")
    subprocess.run(["bend", program, "-o", generated], check=True)
    original = generated.read_text()
    patch = compiler["backport_vmm"]
    patched = patch(original)
    assert patched != original and patch(patched) == patched
    local = original.replace(pin, "local")
    assert patch(local) == local
    try:
        patch(original.replace("#define HVF_SPIN_NS 40000", "#define HVF_SPIN_NS 1000"))
    except ValueError:
        pass
    else:
        raise AssertionError("changed effect accepted")
    source = compiler["host_runtime"](original)
    assert "hvf_lan_io" in source
    print("PASS pinned effect identity, local checkout and LAN storage")


    builder = root / "scripts/pinned-vmm.py"
    subprocess.run([sys.executable, builder, program, "-o", generated], cwd=root, check=True)
    xz = generated.read_text()
    assert "hvf_unxz" in xz and "hvf_unxz" not in original
    assert "hvf_tx_peer" in xz and "hvf_tx_peer" not in original
    updated = patch(xz)
    assert updated != xz and patch(updated) == updated
    assert "hvf_lan_io" in compiler["host_runtime"](xz)
    subprocess.run(["bend", program, "-o", generated], check=True)
    assert generated.read_text() == original
    print("PASS isolated XZ backport, compact host patches and unchanged cache")
