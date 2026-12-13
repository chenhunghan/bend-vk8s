#!/usr/bin/env python3
"""Check both guest targets and run the split CLI without a VM."""
from pathlib import Path
import platform
import runpy
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
compiler = runpy.run_path(str(root / "scripts/compact-bend.py"))
cli = root / "tests/cli.bend"

with tempfile.TemporaryDirectory(prefix="guest build ") as tmp:
    source = Path(tmp) / "cli.c"
    subprocess.run(["bend", cli, "-o", source], check=True)
    expected = subprocess.check_output(["bend", cli])
    assert b"PASS" in expected and b"FAIL" not in expected
    count = compiler["GUEST_PARTS"]
    text = source.read_text()
    parts = list(compiler["split"](text, count))
    assert len(parts) == count
    assert "vk8s_codes[]" in compiler["pack_static"](parts[0])
    cases = lambda s: [ln for ln in s.splitlines() if ln.startswith("  WL_CASE(")]
    assert cases(text) == [case for part in parts for case in cases(part)]

    for arch, machine in (("aarch64", 183), ("x86_64", 62)):
        binary = Path(tmp) / arch
        compiler["guest"](source, binary, arch + "-linux-gnu.2.38", verify=True)
        elf = binary.read_bytes()
        assert elf[:6] == b"\x7fELF\x02\x01"
        assert int.from_bytes(elf[18:20], "little") == machine
        assert b"vk8s-guest-" not in elf
        print("PASS guest CLI link", arch)
        if sys.platform == "linux" and platform.machine() == arch:
            assert subprocess.check_output([binary]) == expected
            print("PASS guest CLI output and static table verification", arch)

    if sys.platform == "darwin":
        binary = Path(tmp) / "native"
        compiler["build"](source, binary, verify=True, parts=count)
        assert subprocess.check_output([binary]) == expected
        print("PASS native CLI output and guest split static table verification")
