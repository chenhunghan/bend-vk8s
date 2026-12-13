#!/usr/bin/env python3
"""Cross-link the guest and Linux host, then verify the CLI without a VM."""
from pathlib import Path
import platform
import runpy
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
compiler = runpy.run_path(str(root / "scripts/compact-bend.py"))
cli = root / "tests/cli.bend"

def cases(source):
    return [line for line in source.splitlines() if line.startswith("  WL_CASE(")]


with tempfile.TemporaryDirectory(prefix="linux build ") as tmp:
    source = Path(tmp) / "cli.c"
    subprocess.run(["bend", cli, "-o", source], check=True)
    expected = subprocess.check_output(["bend", cli])
    assert b"PASS" in expected and b"FAIL" not in expected
    text = source.read_text()
    for kind, count, glibc in (("guest", compiler["GUEST_PARTS"], "2.38"),
                               ("linux_host", compiler["LINUX_PARTS"], "2.36")):
        parts = list(compiler["split"](text, count))
        assert len(parts) == count
        assert "vk8s_codes[]" in compiler["pack_static"](parts[0])
        assert cases(text) == [case for part in parts for case in cases(part)]

        for arch, machine in (("aarch64", 183), ("x86_64", 62)):
            binary = Path(tmp) / arch
            compiler[kind](source, binary, arch + "-linux-gnu." + glibc, verify=True)
            elf = binary.read_bytes()
            assert elf[:6] == b"\x7fELF\x02\x01"
            assert int.from_bytes(elf[18:20], "little") == machine
            assert b"vk8s-linux-" not in elf
            print("PASS", kind, "CLI link", arch)
            if sys.platform == "linux" and platform.machine() == arch:
                assert subprocess.check_output([binary]) == expected
                print("PASS", kind, "CLI output and static table verification", arch)

        binary = Path(tmp) / "native"
        if sys.platform == "darwin":
            compiler["build"](source, binary, verify=True, parts=count)
        elif sys.platform == "linux" and kind == "linux_host":
            compiler[kind](source, binary, "native", verify=True)
        else:
            continue
        assert subprocess.check_output([binary]) == expected
        print("PASS native CLI output and static table verification", count, "parts")
