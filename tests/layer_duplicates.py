"""Check layer data sharing and metadata framing on either host without mounts or a VM.

Pass the native tests/layer_image.bend binary. Requires unsquashfs.
"""
import hashlib
import io
import os
from pathlib import Path
import struct
import subprocess
import sys
import tarfile
import tempfile


def fixture(path, entries):
    with tarfile.open(path, 'w') as archive:
        for name, mode, data in entries:
            entry = tarfile.TarInfo(name)
            entry.mode = mode
            entry.size = len(data)
            archive.addfile(entry, io.BytesIO(data))


def check(writer, work):
    # Three blocks, including a partial tail. The second file differs
    # only in mode, the third in its last byte. The fourth collides
    # with the third's size slot and must not reuse its prefix.
    data = b''.join(hashlib.sha256(str(i).encode()).digest() for i in range(9375))
    other = data[:-1] + bytes([data[-1] ^ 1])
    entries = [('first', 0o644, data), ('second', 0o755, data),
               ('last-byte', 0o600, other), ('shorter', 0o644, other[:-257])]
    tar = work / 'files.tar'
    fixture(tar, entries)
    cut = work / 'cut.tar'
    with tarfile.open(tar) as archive:
        last = archive.getmember('second')
        cut.write_bytes(tar.read_bytes()[:last.offset_data + last.size - 1])
    for name, opts in [('default', []), ('lz4', ['--lz4'])]:
        image = work / (name + '.sqfs')
        tree = work / name
        reply = subprocess.check_output([writer, *opts, tar, image], text=True)
        assert reply.strip() == 'OK 1199743 5', reply
        assert image.stat().st_size < 910000, image.stat().st_size
        subprocess.run(['unsquashfs', '-processors', '1', '-no-progress',
                        '-d', tree, image], check=True, stdout=subprocess.DEVNULL)
        for path, mode, contents in entries:
            file = tree / path
            assert file.read_bytes() == contents, path
            assert file.stat().st_mode & 0o777 == mode, path
            assert file.stat().st_nlink == 1, path
        assert not (tree / 'first').samefile(tree / 'second')
        result = subprocess.run([writer, *opts, cut, work / (name + '.cut')],
                                stdout=subprocess.PIPE, text=True)
        assert result.stdout.startswith('FAIL storing a file'), result.stdout
        print('PASS', name, 'shared data, distinct inodes, size collision and short read')


def check_large(writer, work):
    # A partial last block, shared extent, holes and a following inode.
    # The same archived bytes must decode with both block sizes.
    block = bytes(524288)
    data = b'a' + block[1:] + block * 15 + b'end'
    tar = work / 'large.tar'
    entries = [('first', 0o755, data), ('second', 0o644, data),
               ('third', 0o600, b'after')]
    fixture(tar, entries)
    for mode in ('default', 'dense'):
        image = work / f'large-{mode}.sqfs'
        env = os.environ.copy()
        env.pop('VK8S_LAYER_COMPRESSION', None)
        if mode == 'dense':
            env['VK8S_LAYER_COMPRESSION'] = mode
        reply = subprocess.check_output([writer, tar, image], env=env)
        assert reply.startswith(b'OK '), reply
        with image.open('rb') as f:
            size, _, codec, log = struct.unpack_from('<IIHH', f.read(24), 12)
        expected = 19 if codec == 6 and mode == 'default' else 17
        assert (size, log) == (1 << expected, expected)
        tree = work / f'large-{mode}'
        subprocess.run(['unsquashfs', '-processors', '1', '-no-progress',
                        '-d', tree, image], check=True, stdout=subprocess.DEVNULL)
        for name, perm, contents in entries:
            assert (tree / name).read_bytes() == contents
            assert (tree / name).stat().st_mode & 0o777 == perm
        print('PASS', mode, size, 'byte blocks on large tar')


def check_holes(writer, work):
    # Keep one stored block per nonempty file. A zero tail must not
    # consume any bytes between the data and the inode table.
    block = bytes(131072)
    offsets = []
    for count in (1, 4):
        entries = [('zeros', 0o644, block * count),
                   ('mixed', 0o600, b'x' + block[1:] + block * count + b'y'),
                   ('next', 0o755, b'after'),
                   ('tail', 0o644, b'z' + block[1:] + bytes(count))]
        tar = work / f'holes-{count}.tar'
        image = work / f'holes-{count}.img'
        fixture(tar, entries)
        reply = subprocess.check_output([writer, tar, image], text=True)
        assert reply.startswith('OK '), reply
        with image.open('rb') as f:
            header = f.read(96)
        codec = {4: 'xz', 6: 'zstd'}.get(struct.unpack_from('<H', header, 20)[0])
        if not codec:
            print('SKIP sparse blocks (LZ4 fallback)')
            return
        offsets.append(struct.unpack_from('<Q', header, 64)[0])
        for path, _, contents in entries:
            got = subprocess.check_output(['unsquashfs', '-processors', '1',
                                           '-cat', image, path])
            assert got == contents, path
    assert offsets[0] == offsets[1], offsets
    print('PASS', codec, 'zero blocks, partial tails and following data')


def check_following_header(writer, work):
    # Both raw and shrinking blocks, the 512-byte rounding boundary,
    # and the handoff to the duplicate detector at 32 KiB.
    sizes = [1, 511, 512, 513, 32767, 32768, 0]
    entries = [(str(n), 0o644, b'a' * n) for n in sizes]
    tar = work / 'next.tar'
    fixture(tar, entries)
    for mode in [None, 'dense']:
        env = os.environ.copy()
        env.pop('VK8S_LAYER_COMPRESSION', None)
        if mode:
            env['VK8S_LAYER_COMPRESSION'] = mode
        image = work / f'next-{mode}.img'
        reply = subprocess.check_output([writer, tar, image], env=env)
        assert reply.startswith(b'OK '), reply
        tree = work / f'next-{mode}'
        subprocess.run(['unsquashfs', '-processors', '1', '-no-progress',
                        '-d', tree, image], check=True, stdout=subprocess.DEVNULL)
        for name, _, data in entries:
            assert (tree / name).read_bytes() == data

    # Short data, EOF after padding, and a short or corrupt next header
    # are distinct cases even when served by a single pread.
    data = tar.read_bytes()
    for cut, expected in [(512, b'FAIL storing a file'),
                          (1024, b'OK '),
                          (1535, b'FAIL tar: unexpected end of archive'),
                          (1536, b'FAIL tar: invalid header checksum')]:
        tar.write_bytes(data[:cut] if cut != 1536 else data[:1535] + b'x')
        reply = subprocess.check_output([writer, tar, work / f'cut-{cut}.img'])
        assert reply.startswith(expected), (cut, reply)
    print('PASS small payloads and following headers')


def check_padded_headers(writer, work):
    # A full block with trailing zeros still covers all 512 bytes.
    header = tarfile.TarInfo('entry').tobuf(format=tarfile.USTAR_FORMAT)
    assert len(header) == 512 and header[-1] == 0
    cases = [
        (header, b'OK '),
        (header + bytes(512), b'OK '),
        (header[:-1], b'FAIL tar: unexpected end of archive'),
        (header + bytes(511), b'FAIL tar: unexpected end of archive'),
        (header[:-1] + b'x', b'FAIL tar: invalid header checksum'),
        (bytes(511) + b'x', b'FAIL tar: invalid header checksum'),
    ]
    for i, (data, expected) in enumerate(cases):
        tar = work / 'header.tar'
        tar.write_bytes(data)
        reply = subprocess.check_output([writer, tar, work / f'header-{i}.img'])
        assert reply.startswith(expected), (i, reply)
    print('PASS padded headers, short reads and checksum coverage through byte 512')


def check_image_paths(writer, work):
    # Extract by name so a case-insensitive host filesystem cannot merge
    # entries. Include a directory created implicitly and a link to a link.
    tar = work / 'names.tar'
    files = ['Lib/Tool', 'lib/tool', 'Lib/tool', '.bend-meta', 'café']
    links = [('alias', 'Lib/tool'), ('chain', 'alias'), ('other', 'lib/tool'),
             ('reserved', '.bend-meta'), ('unicode', 'café')]
    with tarfile.open(tar, 'w', format=tarfile.PAX_FORMAT) as archive:
        for name in files:
            entry = tarfile.TarInfo(name)
            entry.size = len(name.encode())
            archive.addfile(entry, io.BytesIO(name.encode()))
        for name, target in links:
            entry = tarfile.TarInfo(name)
            entry.type = tarfile.LNKTYPE
            entry.linkname = target
            archive.addfile(entry)
    image = work / 'names.img'
    reply = subprocess.check_output([writer, tar, image])
    assert reply.startswith(b'OK '), reply
    expected = {name: name.encode() for name in files}
    for name, target in links:
        expected[name] = expected[target]
    for name, data in expected.items():
        assert subprocess.check_output(['unsquashfs', '-processors', '1',
                                        '-cat', image, name]) == data, name
    # Hard link targets must match exactly. A symlink cannot be a parent.
    for i, (name, kind, target) in enumerate([
            ('alias', tarfile.LNKTYPE, 'Tool'), ('tool/sub', tarfile.REGTYPE, ''),
            ('tool', tarfile.REGTYPE, '')]):
        with tarfile.open(tar, 'w') as archive:
            sym = tarfile.TarInfo('tool')
            sym.type, sym.linkname = tarfile.SYMTYPE, 'elsewhere'
            archive.addfile(sym)
            entry = tarfile.TarInfo(name)
            entry.type, entry.linkname = kind, target
            archive.addfile(entry)
        reply = subprocess.check_output([writer, tar, work / f'bad-{i}.img'])
        assert reply.startswith(b'FAIL '), reply
    print('PASS case-sensitive image names, hard links and path checks')


def check_hardlinks(writer, work):
    # The target comes first in the tar. One link sorts before it in
    # the directory table and another follows it in a different directory.
    tar = work / 'hard.tar'
    with tarfile.open(tar, 'w', format=tarfile.USTAR_FORMAT) as archive:
        for directory in ('bin', 'other'):
            entry = tarfile.TarInfo(directory)
            entry.type = tarfile.DIRTYPE
            entry.mode = 0o755
            archive.addfile(entry)
        for name in ('bin/tool', 'other/tool'):
            entry = tarfile.TarInfo(name)
            entry.size = len(name)
            archive.addfile(entry, io.BytesIO(name.encode()))
        for name in ('bin/alias', 'other/z'):
            entry = tarfile.TarInfo(name)
            entry.type = tarfile.LNKTYPE
            entry.linkname = 'bin/tool'
            archive.addfile(entry)
    for codec, args in [('default', []), ('lz4', ['--lz4'])]:
        image = work / f'hard-{codec}.img'
        reply = subprocess.check_output([writer, *args, tar, image], text=True)
        assert reply.startswith('OK '), reply
        root = work / f'out-{codec}'
        subprocess.run(['unsquashfs', '-processors', '1', '-no-xattrs', '-d',
                        root, image], stdout=subprocess.DEVNULL, check=True)
        target = root / 'bin/tool'
        assert target.read_bytes() == b'bin/tool'
        assert target.stat().st_nlink == 3
        assert target.samefile(root / 'bin/alias')
        assert target.samefile(root / 'other/z')
        assert (root / 'other/tool').read_bytes() == b'other/tool'
        assert (root / 'other/tool').stat().st_nlink == 1
        print(f'PASS {codec} hard links across directory listings')


def check_compression(writer, work):
    data = b''.join(f'/var/lib/{i % 137}/objects/{i:08d}/config\n'.encode()
                    for i in range(9000))
    tar = work / 'compression.tar'
    fixture(tar, [('records', 0o644, data)])

    def encode(name, mode, *opts):
        image = work / (name + '.img')
        env = os.environ.copy()
        env.pop('VK8S_LAYER_COMPRESSION', None)
        if mode is not None:
            env['VK8S_LAYER_COMPRESSION'] = mode
        reply = subprocess.check_output([writer, *opts, tar, image], env=env)
        assert reply.startswith(b'OK '), reply
        assert subprocess.check_output(['unsquashfs', '-processors', '1',
                                        '-cat', image, 'records']) == data
        return image.read_bytes()

    normal = encode('normal', None)
    dense = encode('dense', 'dense')
    assert normal == encode('unknown', 'unknown')
    if struct.unpack_from('<H', normal, 20)[0] == 6:
        assert struct.unpack_from('<H', dense, 20)[0] == 6
        assert dense != normal
    else:
        assert dense == normal
    assert encode('fallback', None, '--lz4') == encode('forced', 'dense', '--lz4')
    xz = encode('xz', 'xz-arm64')
    if struct.unpack_from('<H', xz, 20)[0] == 4:
        # First block starts after the superblock. The header names
        # XZ with CRC32, which the Linux kernel decoder understands.
        assert xz[96:104] == b'\xfd7zXZ\x00\x00\x01'
        print('PASS ARM64 XZ streams and multi-block decode')
    else:
        assert xz == normal
        print('PASS missing ARM64 XZ support falls back to default')
    assert encode('forced-xz', 'xz-arm64', '--lz4') == encode('lz4-default', None, '--lz4')
    print('PASS layer compression selection, decode and LZ4 fallback')


def check_frames(writer, work):
    # The root and each empty file use 32-byte basic inodes. Check the
    # last complete metadata block and a one-inode tail separately.
    for count in (511, 512):
        tar = work / f'empty-{count}.tar'
        image = work / f'empty-{count}.img'
        fixture(tar, [(f'f{i}', 0o644, b'') for i in range(count)])
        reply = subprocess.check_output([writer, tar, image], text=True)
        assert reply.strip() == f'OK 0 {count + 1}', reply
        data = image.read_bytes()
        pos, end = struct.unpack_from('<QQ', data, 64)
        for size in ([8192, 8192] if count == 511 else [8192, 8192, 32]):
            assert struct.unpack_from('<H', data, pos)[0] == (0x8000 | size)
            pos += 2 + size
        assert pos == end, (pos, end)
    print('PASS exact metadata blocks and a partial final block')


def check_id_index(writer, work):
    # Each table starts a fresh metadata block. With 2,049 unique IDs
    # the second ID index entry must point to a single 4-byte ID.
    tar = work / 'ids.tar'
    image = work / 'ids.img'
    with tarfile.open(tar, 'w') as archive:
        for uid in range(1, 2049):
            entry = tarfile.TarInfo(f'user-{uid}')
            entry.uid = uid
            archive.addfile(entry)
    reply = subprocess.check_output([writer, tar, image])
    assert reply.startswith(b'OK '), reply
    data = image.read_bytes()
    assert struct.unpack_from('<H', data, 26)[0] == 2049
    index = struct.unpack_from('<Q', data, 48)[0]
    first, last = struct.unpack_from('<QQ', data, index)
    assert first + 8194 == last and last + 6 == index
    assert struct.unpack_from('<H', data, first)[0] == 0xa000
    assert struct.unpack_from('<H', data, last)[0] == 0x8004
    ids = struct.unpack_from('<2048I', data, first + 2)
    assert set(ids + struct.unpack_from('<I', data, last + 2)) == set(range(2049))
    print('PASS ID table following multi-block inode and directory tables')


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as directory:
        check(Path(sys.argv[1]).resolve(), Path(directory))
        check_large(Path(sys.argv[1]).resolve(), Path(directory))
        check_holes(Path(sys.argv[1]).resolve(), Path(directory))
        check_frames(Path(sys.argv[1]).resolve(), Path(directory))
        check_id_index(Path(sys.argv[1]).resolve(), Path(directory))
        check_following_header(Path(sys.argv[1]).resolve(), Path(directory))
        check_padded_headers(Path(sys.argv[1]).resolve(), Path(directory))
        check_image_paths(Path(sys.argv[1]).resolve(), Path(directory))
        check_hardlinks(Path(sys.argv[1]).resolve(), Path(directory))
        check_compression(Path(sys.argv[1]).resolve(), Path(directory))
