#!/usr/bin/env python3
"""Check local host imports against a checkout without compiling a VMM."""
from pathlib import Path
import re
import runpy
import subprocess
import sys
from unittest.mock import patch

root = Path(__file__).resolve().parents[1]
vmm = Path(sys.argv[1] if len(sys.argv) > 1 else root.parent / "bend-vmm").resolve()
compile_host = runpy.run_path(str(root / "scripts/local-vmm.py"))["compile_host"]
original = (root / "host/vk8s.bend").read_text()
pin = re.search(r"^import (0x[0-9a-f]+)/main.bend as V$", original, re.M)[1]


def inspect(args):
    global staged
    assert args[0] == "bend" and args[2:] == ["-o", "output with spaces"]
    staged = Path(args[1]).parent.parent
    seen = set()
    for path in (root / "host").rglob("*.bend"):
        local = staged / path.relative_to(root)
        before = path.read_text().splitlines()
        after = local.read_text().splitlines()
        assert len(before) == len(after)
        for old, new in zip(before, after):
            if old.startswith(f"import {pin}/"):
                seen.add(path.parent)
                expected = vmm / old.split()[1].split("/", 1)[1]
                assert (local.parent / new.split()[1]).samefile(expected)
            else:
                assert old == new
    assert len(seen) > 1
    assert (staged / "host/effs/gsys.c").samefile(root / "host/effs/gsys.c")
    assert (staged / "src").samefile(root / "src")
    # Exercise the actual Bend resolver on one small import.
    line = next(s for s in Path(args[1]).read_text().splitlines() if s.endswith(" as U64"))
    probe = staged / "host/probe.bend"
    probe.write_text(f"import Base\n{line}\n\ndef main() -> IO(Unit):\n"
                     "  IO.print(U32.show(U64.U64.lo(U64.U64.zero())))\n")
    assert subprocess.check_output(["bend", str(probe)]).strip() == b"0"
    return 17


with patch("subprocess.call", inspect):
    assert compile_host(vmm, ["-o", "output with spaces"]) == 17
assert not staged.exists()
assert (root / "host/vk8s.bend").read_text() == original
print("PASS local bend-vmm imports, compiler status and cleanup")
