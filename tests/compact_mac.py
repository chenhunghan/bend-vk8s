#!/usr/bin/env python3
"""Exercise the small macOS build against real Bend output without a VM."""
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile


root = Path(__file__).resolve().parents[1]
compiler = runpy.run_path(str(root / "scripts/compact-mac.py"))
cli = root / "tests/cli.bend"

def cases(source):
    return [line for line in source.splitlines() if line.startswith("  WL_CASE(")]


with tempfile.TemporaryDirectory(prefix="small build ") as tmp:
    source = Path(tmp) / "cli.c"
    subprocess.run(["bend", cli, "-o", source], check=True)
    text = source.read_text()
    parts = list(compiler["split"](text))
    assert len(parts) == 3
    assert cases(text) == [case for part in parts for case in cases(part)]
    for definition in ("u64*    CORPUS;", "const WlFn wl_tab[] = { WL_TABLE };",
                       "u32    CUBE_LOG = 7;"):
        assert definition in parts[0].splitlines()
        declaration = "extern " + definition.split(" =")[0].rstrip(";") + ";"
        for other in parts[1:]:
            assert declaration in other.splitlines()
            assert definition not in other.splitlines()
    for unsupported in (text.replace("#define BANGS 0", "#define BANGS 1"),
                        text.replace("static const WlFn wl_tab[]", "static WlFn changed[]")):
        try:
            list(compiler["split"](unsupported))
        except ValueError:
            continue
        raise AssertionError("unexpected runtime layout accepted")
    print("PASS segment order, shared runtime, unsupported input rejection")

    pack = compiler["pack_static"]
    packed = pack(parts[0])
    assert "vk8s_codes[]" in packed and "vk8s_literals[]" in packed
    assert pack(parts[1]) == parts[1]
    unknown = parts[0].replace("#define STAT_LEN ", "#define STAT_LEN (unsigned)")
    assert pack(unknown) == unknown
    # A pointer to a different cell, an octal literal and an out-of-range
    # character must retain their original C representation.
    header = "#define STAT_LEN 8\nconst u64 STAT_IMG[] = { "
    body = ("0ull, 127ull, 128ull, term_ctr(CID_SCon, STAT_OFF + 0), "
            "term_ctr(CID_SCon, STAT_OFF + 0), 010ull, 42ull, 99ull")
    tail = " };\nmemcpy(H + STAT_OFF, STAT_IMG, STAT_LEN * sizeof(u64));"
    fixture = header + body + tail
    encoded = pack(fixture)
    assert "vk8s_codes[] = { 0, 127, 129, 128, 129, 129, 42, 99 }" in encoded
    assert "vk8s_literals[] = { 128ull, term_ctr(CID_SCon, STAT_OFF + 0), 010ull }" in encoded
    for invalid in (fixture.replace("42ull", "f(g(42))"), fixture.replace("LEN 8", "LEN 7"),
                    fixture + "\nread(STAT_IMG);", fixture.replace("memcpy", "copy")):
        assert pack(invalid) == invalid
    print("PASS packed static table, literal escapes and fallback on layout changes")

    if sys.platform == "darwin":
        binary = Path(tmp) / "small"
        compiler["build"](source, binary, verify=True)
        expected = subprocess.check_output(["bend", cli])
        actual = subprocess.check_output([binary])
        assert actual == expected and b"PASS" in actual and b"FAIL" not in actual
        assert b"_WL_" not in subprocess.check_output(["nm", "-gUj", binary])
        print("PASS native CLI output and private dispatch symbols")
