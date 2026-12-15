"""Exercise both generated release installers with local single-member archives."""

import hashlib
import io
from pathlib import Path
import subprocess
import tarfile
import tempfile


def installers(repo, boot, host):
    def files(members):
        entries = []
        for name in members:
            archive = repo / (name + ".tgz")
            digest = hashlib.sha256(archive.read_bytes()).hexdigest()
            entries.append(f'A.AssetFile{{"{archive.name}", "{digest}"}}')
        return "[" + ", ".join(entries) + "]"

    with tempfile.TemporaryDirectory(dir=Path(__file__).resolve().parent) as tmp:
        program = Path(tmp) / "probe.bend"
        url = repo.parent.as_uri()
        program.write_text(f"""import Base
import ../../src/cli/assets.bend as A

def main() -> IO(Unit):
  do IO<Unit>:
    IO.print(A.Assets.fetch_sh("base files", "{url}", "{repo.name}", {files(boot)}))
    IO.print(A.Assets.fetch_into_sh("base files/host", "{url}", "{repo.name}", {files(host)}))
""")
        return subprocess.check_output(["bend", program], text=True).splitlines()


def check_boot(root):
    # Derive the reference bytes from the guest's current early boot script.
    stage = Path(__file__).resolve().parents[1] / "scripts/guest/stage0.sh"
    source = stage.read_text()
    block = source[source.index("$bb mkdir -p /sys"):source.index("$bb mount -t tmpfs")]
    cap = "; ".join(line.strip() for line in block.strip().splitlines())
    cap = cap.replace("then; ", "then ").replace("do; ", "do ")
    startup = source[source.index("bb=/bin/busybox"):source.index("# virtio-blk")].encode()
    assert len(startup) == 335 and len(cap) <= 568
    prefix = b"#!/bin/busybox sh\n"
    original = prefix + b"#" * 568 + b"\n" + startup + b"exit 0\n"
    expected = prefix + startup + cap.ljust(568).encode() + b"\nexit 0\n"
    digest = hashlib.sha256(expected).hexdigest()
    with tempfile.TemporaryDirectory(dir=Path(__file__).resolve().parent) as tmp:
        probe = Path(tmp) / "boot.bend"
        probe.write_text(f"""import Base
import ../../src/cli/assets.bend as A

def main() -> IO(Unit):
  do IO<Unit>:
    IO.print(A.Assets.boot_sh({len(prefix)}, "{digest}"))
""")
        patch = subprocess.check_output(["bend", probe], text=True)
    stage_dir = root / "boot files"
    stage_dir.mkdir()
    image = stage_dir / "vk8s.cpio"
    for before, after in [(original, expected), (original + b"x", original + b"x")]:
        image.write_bytes(before)
        subprocess.run(["sh", "-ec", 't="boot files"; ' + patch], cwd=root,
                       check=True, capture_output=True)
        assert image.read_bytes() == after and not (stage_dir / ".boot").exists()

    # Simulate sysfs in the test directory, including a failed mount.
    disks = [(1, 8192, 256), (0, 8192, 8192), (1, 128, 128), ("?", 8192, 8192)]
    for index, (ro, kb, _) in enumerate(disks):
        disk = root / "sys/block" / f"vd{index}"
        (disk / "queue").mkdir(parents=True)
        (disk / "ro").write_text(f"{ro}\n")
        (disk / "queue/read_ahead_kb").write_text(f"{kb}\n")
    for bb in ["false", "true"]:
        subprocess.run(["sh", "-c", f"bb={bb}; " + cap.replace("/sys", "./sys")],
                       cwd=root, check=True)
        for index, (_, kb, limited) in enumerate(disks):
            value = root / f"sys/block/vd{index}/queue/read_ahead_kb"
            assert int(value.read_text()) == (limited if bb == "true" else kb)
    print("PASS early read-ahead cap and checksum fallback")


def check(root):
    repo = root / "v1.36.6-0c159773"
    repo.mkdir()
    boot = ["vk8s.cpio", "data.img", "node.img", "Image"]
    host = ["libcrypto.3.dylib", "libssl.3.dylib"]
    contents = {name: name.encode() * 4096 for name in boot + host}
    for name, data in contents.items():
        with tarfile.open(repo / (name + ".tgz"), "w:gz") as archive:
            member = tarfile.TarInfo(name)
            member.size = len(data)
            archive.addfile(member, io.BytesIO(data))

    base, libs = installers(repo, boot, host)
    for mode in ["native", "linux", "fail", "wrong", "ok", "bad_hash"]:
        work = root / mode
        work.mkdir()
        helper = work / "compress"
        helper.write_text("""#!/bin/sh
[ "$1" = --noclone ] && [ "$2" = --hfsCompression ] || exit 1
basename "$3" >>calls
case "$MODE" in
  fail) exit 1 ;;
  wrong) printf wrong > "$4" ;;
  *) cp "$3" "$4" ;;
esac
""")
        helper.chmod(0o700)

        def run(script):
            if mode != "native":
                platform = "Linux" if mode == "linux" else "Darwin"
                script = script.replace("/usr/bin/ditto", "./compress")
                script = script.replace("$(uname -s)", platform)
            return subprocess.run(["sh", "-c", f"export MODE={mode}\n" + script],
                                  cwd=work, capture_output=True)

        calls = work / "calls"
        dest = work / "base files"
        if mode == "bad_hash":
            (repo / "vk8s.cpio.tgz").write_bytes(b"bad")
            assert run(base).returncode and not calls.exists() and not dest.exists()
        else:
            for script in [base, libs, libs]:
                result = run(script)
                assert result.returncode == 0, result.stderr
            for name in boot + host:
                path = (dest / "host" if name in host else dest) / name
                assert path.read_bytes() == contents[name]
            if mode in ["linux", "native"]:
                assert not calls.exists()
            else:
                assert calls.read_text().splitlines() == ["vk8s.cpio", *host]
        assert not list(work.rglob(".compressed"))
        assert not list(work.rglob(".fetch.*"))
        print("PASS", mode)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        check_boot(Path(tmp).resolve())
        check(Path(tmp).resolve())
