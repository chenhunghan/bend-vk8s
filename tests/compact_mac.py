#!/usr/bin/env python3
"""Exercise the small macOS build against real Bend output without a VM."""
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile


root = Path(__file__).resolve().parents[1]
compiler = runpy.run_path(str(root / "scripts/compact-bend.py"))
cli = root / "tests/cli.bend"

def cases(source):
    return [line for line in source.splitlines() if line.startswith("  WL_CASE(")]


def check_lan_storage():
    split = compiler["split_lan_storage"]
    old = """static struct {
  int      fd;
  int      wake[2];
  char     dir[104];
  unsigned char held[65600];
} hvf_lan = {.fd = -1, .wake = {-1, -1}};
int socket_fd(void) { return hvf_lan.fd; }
int wake_fd(void) { return hvf_lan.wake[0]; }
int first(void) { return hvf_lan.held[0]; }
"""
    new = split(old)
    assert "} hvf_lan_io = {.fd = -1, .wake = {-1, -1}};" in new
    assert "} hvf_lan;" in new and "return hvf_lan.held[0];" in new
    assert "return hvf_lan_io.fd;" in new and "return hvf_lan_io.wake[0];" in new
    assert split(new) == new
    for other in (old.replace("dir[104]", "dir[200]"), old + "take(&hvf_lan);",
                  old.replace(".fd = -1", ".fd = 0")):
        assert split(other) == other
    print("PASS LAN descriptor separation and fallback on layout changes")


check_lan_storage()
with tempfile.TemporaryDirectory(prefix="small build ") as tmp:
    source = Path(tmp) / "cli.c"
    subprocess.run(["bend", cli, "-o", source], check=True)
    text = source.read_text()
    parts = list(compiler["split"](text))
    assert len(parts) == 5
    resize = compiler["small_initial_batches"]
    assert resize(text) != text and resize(resize(text)) == resize(text)
    for part in parts:
        assert part.count("a32_load(a32_at(H, H_BUMP)) < 1024 ? PAGE_LEN : QUANTUM") == 1
    for changed in (text.replace("#define PAGE_BITS 7", "#define PAGE_BITS 6"),
                    text.replace("#define NCLS      8", "#define NCLS      9"),
                    text.replace("KEEP(cls)", "KEEP_OTHER(cls)")):
        assert resize(changed) == changed
    print("PASS initial allocation batches across parts and fallback on layout changes")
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
    # Test the paired character boundary, a standalone string link,
    # an octal literal and a character outside the one-byte encoding.
    header = "#define STAT_LEN 8\nconst u64 STAT_IMG[] = { "
    body = ("0ull, 127ull, 125ull, term_ctr(CID_SCon, STAT_OFF + 0), "
            "term_ctr(CID_SCon, STAT_OFF + 0), 010ull, 42ull, 128ull")
    tail = " };\nmemcpy(H + STAT_OFF, STAT_IMG, STAT_LEN * sizeof(u64));"
    fixture = header + body + tail
    encoded = pack(fixture)
    assert "vk8s_codes[] = { 0, 127, 253, 254, 0, 0, 0, 255, 42, 255 }" in encoded
    assert "vk8s_literals[] = { 010ull, 128ull }" in encoded
    boundary = fixture.replace("125ull", "126ull").replace(" + 0), 010", " + 66051), 010")
    assert "126, 254, 0, 0, 0, 254, 3, 2, 1, 255" in pack(boundary)
    for offset in ("010", "16777216"):
        escaped = pack(boundary.replace("66051", offset))
        assert f"vk8s_literals[] = {{ term_ctr(CID_SCon, STAT_OFF + {offset}), 010ull, 128ull }}" in escaped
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
