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
    cap = block
    # Even the previous releases' exact archive checksums no longer
    # select a byte patch. Stage 0 is now the sole read-ahead policy.
    with tempfile.TemporaryDirectory(dir=Path(__file__).resolve().parent) as tmp:
        probe = Path(tmp) / "boot.bend"
        probe.write_text("""import Base
import ../../src/cli/assets.bend as A

def main() -> IO(Unit):
  do IO<Unit>:
    IO.print(A.Assets.boot_patch("vk8s.cpio", "v1.36.6-0c159773", "b0f209442e0ac7b403362802124fae2e07d778b76d7a9ddab4eebf29a0cababc"))
    IO.print(A.Assets.boot_patch("vk8s.cpio", "v1.36.6-fe20fbe1", "c6bc500128101c70fa2d48ff5a3f5bbe573071b424042ff5cbc2764e64773c02"))
""")
        assert subprocess.check_output(["bend", probe], text=True).splitlines() == ["", ""]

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
    print("PASS stage 0 read-ahead cap and unchanged legacy initramfs")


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
