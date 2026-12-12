"""Check layer data sharing on either host without mounts or a VM.

Pass the native tests/layer_image.bend binary. Requires unsquashfs.
"""
import hashlib
import io
from pathlib import Path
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


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as directory:
        check(Path(sys.argv[1]).resolve(), Path(directory))
