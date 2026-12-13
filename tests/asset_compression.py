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


def check(root):
    repo = root / "release"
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
        check(Path(tmp).resolve())
