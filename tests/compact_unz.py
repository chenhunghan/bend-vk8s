#!/usr/bin/env python3
"""Exercise the default host decompressor on real Bend output without a VM."""
import gzip
import hashlib
from pathlib import Path
import random
import re
import runpy
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
compiler = runpy.run_path(str(root / "scripts/compact-bend.py"))
pin = re.search(r"^import (.*?/src/unz\.bend) as Z$",
                (root / "host/layers/unpack.bend").read_text(), re.M)[1]
program = """import Base
import PIN as Z

def report(r: Result<&1, &1, U32 & String, (U32 & U32) & String>) -> String:
  match r:
    case Fail{(c, m)}:
      "FAIL " ++ U32.show(c) ++ " " ++ m
    case Done{((hi, lo), hex)}:
      "OK " ++ U32.show(hi) ++ " " ++ U32.show(lo) ++ " " ++ hex

def restore(r: Result<&1, &1, U32 & String, U32 & U32>) -> String:
  match r:
    case Fail{(c, m)}:
      "FAIL " ++ U32.show(c) ++ " " ++ m
    case Done{(hi, lo)}:
      "OK " ++ U32.show(hi) ++ " " ++ U32.show(lo)

def run(args: List<String>) -> IO(Unit):
  match args:
    case [p, src, dst]:
      do IO<Unit>:
        r : Result<&1, &1, U32 & String, U32 & U32> <- Z.Unz.file(Z.Unz.gzip(), src, dst, 0)
        IO.print(restore(r))
    case [p, kind, src, dst, limit]:
      do IO<Unit>:
        r : Result<&1, &1, U32 & String, (U32 & U32) & String> <- Z.Unz.file_sha256(
          Bool.pick(U32, String.eq(kind, "gzip"), Z.Unz.gzip(), Z.Unz.zstd()), src, dst,
          Bool.pick(U32, String.eq(limit, "limit"), 1, 0))
        IO.print(report(r))
    case _:
      IO.print("bad args")

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    run(args)
""".replace("PIN", pin)


def check(binary, kind, compress):
    blob = binary.parent / "blob"
    output = binary.parent / "decoded"

    def decode(encoded, raw, limit=False):
        blob.write_bytes(encoded)
        result = subprocess.check_output([binary, kind, blob, output,
                                          "limit" if limit else "none"], timeout=10).strip()
        if raw is None:
            assert result.startswith(b"FAIL ") and not output.exists(), result
        else:
            assert result == f"OK 0 {len(raw)} {hashlib.sha256(raw).hexdigest()}".encode(), result
            assert output.read_bytes() == raw
            output.unlink()

    # Exact output capacity, multiple flushes, old capacity, and an
    # incompressible stream spanning several input reads.
    for n in (0, 262143, 262144, 262145, 524288, 4325376):
        raw = b"a" * n
        decode(compress(raw), raw)
    raw = random.Random(42).randbytes(1 << 20)
    encoded = compress(raw)
    decode(encoded, raw, limit=True)
    decode(encoded[:-1], None)
    decode(encoded + compress(b"x"), None, limit=True)
    first = b"b" * 262144
    decode(compress(first) + encoded, first + raw)
    decode(compress(first) + encoded[:-1], None)
    print("PASS", kind, "sizes, hashes, frame boundaries, truncation, limits and cleanup")


with tempfile.TemporaryDirectory() as tmp:
    source = Path(tmp) / "probe.bend"
    source.write_text(program)
    c = source.with_suffix(".c")
    subprocess.run(["bend", source, "-o", c], check=True)
    original = c.read_text()
    patch = compiler["compact_unz"]
    patched = patch(original)
    assert patched != original and patch(patched) == patched
    local = original.replace("0x9e77ca668bf7a778a1520b32b67729c2", "local")
    assert patch(local) == local
    try:
        patch(original.replace("#define UNZ_CHUNK (1u", "#define UNZ_CHUNK (2u"))
    except ValueError:
        pass
    else:
        raise AssertionError("changed decompressor accepted")
    binary = source.with_suffix("")
    if sys.platform == "darwin":
        compiler["build"](c, binary, verify=True)
    else:
        # This probe has too few functions for the full 32-way host split.
        compiler["linux"](c, binary, "native", 5, host=True, verify=True)
    check(binary, "gzip", gzip.compress)
    snapshot = random.Random(12).randbytes(524288)
    blob = Path(tmp) / "snapshot.gz"
    output = Path(tmp) / "snapshot.tar"
    blob.write_bytes(gzip.compress(snapshot))
    assert subprocess.check_output([binary, blob, output],
                                   timeout=10).strip() == b"OK 0 524288"
    assert output.read_bytes() == snapshot
    print("PASS snapshot decompression without hashing")
    if shutil.which("zstd"):
        check(binary, "zstd", lambda raw: subprocess.check_output(
            ["zstd", "-q", "-T1", "-c"], input=raw))
    else:
        print("SKIP zstd CLI unavailable")
