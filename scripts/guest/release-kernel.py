"""Pack verified Linux ARM64 images for direct boot."""
import gzip
import hashlib
import lzma
import os
from pathlib import Path
import struct
import sys

# The EFI image distributed with v1.36.6-0c159773 and its Linux Image.
ZBOOT_SIZE = 10424832
ZBOOT = "5d85fe9961943b49998f4925cc0679eb45b9409d49ddad890952e390dfafa0d1"
IMAGE = "a81de3107a2319246fc1de458264891ab7412912607158eb0ff55e8daf32be68"


def repack(source, destination):
    if source.stat().st_size != ZBOOT_SIZE:
        return
    blob = source.read_bytes()
    if hashlib.sha256(blob).hexdigest() != ZBOOT:
        return
    off, size = struct.unpack_from("<II", blob, 8)
    raw = gzip.decompress(blob[off:off + size])
    if hashlib.sha256(raw).hexdigest() != IMAGE:
        raise ValueError("unexpected Alpine kernel payload")
    pack(source, raw, destination)


def pack(source, raw, destination):
    # No ARM64 BCJ filter. Older Linux hosts may have liblzma before 5.4.
    # Model the four byte positions of ARM64 instructions separately.
    # Two literal context bits keep lc + lp within LZMA2's limit of four.
    filters = [{"id": lzma.FILTER_LZMA2, "preset": 6, "dict_size": 2 << 20,
                "lp": 2, "lc": 2}]
    packed = lzma.compress(raw, check=lzma.CHECK_CRC32, filters=filters)
    # Leave room for decoder state in addition to the dictionary.
    if lzma.decompress(packed, memlimit=3 << 20) != raw:
        raise ValueError("XZ kernel failed read-back")
    destination.write_bytes(packed)
    os.utime(destination, ns=(source.stat().st_atime_ns, source.stat().st_mtime_ns))
    print(f"arm64 kernel {source.stat().st_size} -> {len(packed)} bytes")


if __name__ == "__main__":
    repack(Path(sys.argv[1]), Path(sys.argv[2]))
