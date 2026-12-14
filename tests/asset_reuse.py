"""Cross-release copy-on-write installs with a local release and no VM."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[1]


def fixture(root):
    # Exercise the actual manifest generator without altering the checkout.
    src = root / "assets"
    src.mkdir()
    for name in ("Image", "base.img", "vk8s.cpio", "data.img", "node.img"):
        (src / name).write_bytes(name.encode() * 4096)
    (root / "src/cli").mkdir(parents=True)
    (root / "scripts/guest").mkdir(parents=True)
    for name in ("scripts/release-assets.sh", "scripts/guest/sets.txt",
                 "LICENSE", "NOTICE", "THIRD_PARTY_LICENSES.md"):
        shutil.copy(repo / name, root / name)
    subprocess.run(["bash", "scripts/release-assets.sh", src, "arm64"],
                   cwd=root, check=True, stdout=subprocess.DEVNULL)
    release = root / "out/release/arm64"
    version = (release / "VERSION").read_text().strip()
    directory = root / version
    release.rename(directory)
    generated = (root / "src/cli/manifest_arm64.bend").read_text()
    assert generated.count("A.Member{") == 3
    for name in ("Image", "base.img", "node.img"):
        data = (src / name).read_bytes()
        archive = (directory / (name + ".tgz")).read_bytes()
        assert (f'A.Member{{"{name}.tgz", "{hashlib.sha256(archive).hexdigest()}", '
                f'{len(data)}, "{hashlib.sha256(data).hexdigest()}"}}') in generated
    return src, version, generated


def installers(root, version, generated):
    with tempfile.TemporaryDirectory(dir=repo / "tests") as tmp:
        probe = Path(tmp) / "probe.bend"
        program = generated.replace("./assets.bend", "../../src/cli/assets.bend")
        probe.write_text(program + f"""
def main() -> IO(Unit):
  do IO<Unit>:
    IO.print(A.Assets.fetch_sh.pinned("{version}", "{root.as_uri()}", "{version}", ManifestArm64.files(), ManifestArm64.members()))
    IO.print(A.Assets.fetch_into_sh.pinned("{version}", "{root.as_uri()}", "{version}", A.Assets.set_files(["node"], ManifestArm64.sets()), ManifestArm64.members()))
""")
        return subprocess.check_output(["bend", probe], text=True).splitlines()


def check(root):
    src, version, generated = fixture(root)
    base, role = installers(root, version, generated)
    tools = root / "tools"
    tools.mkdir()
    # Test the failure path even on filesystems supporting native clones.
    (tools / "cp").write_text("""#!/bin/sh
echo cp >>calls
[ "$#" = 3 ] && set -- "" "$@"
case $MODE in
  fail) echo partial > "$4"; exit 1 ;;
  wrong) echo wrong > "$4" ;;
  *) /bin/cp "$3" "$4" ;;
esac
""")
    (tools / "curl").write_text("""#!/bin/sh
for arg; do url=$arg; done
echo "${url##*/}" >>downloads
exec "$CURL" "$@"
""")
    for tool in tools.iterdir():
        tool.chmod(0o755)
    for mode in ("hit", "wrong", "fail", "symlink", "corrupt", "absent", "bad_archive"):
        work = root / ("home " + mode)
        before = work / "v1.36.5-1234abcd"
        before.mkdir(parents=True)
        for file in src.iterdir():
            if mode == "symlink":
                (before / file.name).symlink_to(file)
            elif mode != "absent":
                data = file.read_bytes()
                if mode in ("corrupt", "bad_archive"):
                    data = b"!" + data[1:]
                (before / file.name).write_bytes(data)
        env = dict(os.environ, MODE=mode, CURL=shutil.which("curl"),
                   PATH=str(tools) + os.pathsep + os.environ["PATH"])
        target = work / version
        if mode == "bad_archive":
            (root / version / "Image.tgz").write_bytes(b"bad")
            result = subprocess.run(["sh", "-c", base], cwd=work, env=env, capture_output=True)
            assert result.returncode and not target.exists()
        else:
            for cmd in (base, role, role):
                result = subprocess.run(["sh", "-c", cmd], cwd=work, env=env, capture_output=True)
                assert result.returncode == 0, result.stderr
            for file in src.iterdir():
                assert (target / file.name).read_bytes() == file.read_bytes()
            downloads = (work / "downloads").read_text().splitlines()
            assert len(downloads) == (2 if mode == "hit" else 5), downloads
            if mode == "hit":
                assert sorted(downloads) == ["data.img.tgz", "vk8s.cpio.tgz"]
                (target / "node.img").write_bytes(b"modified")
                assert (before / "node.img").read_bytes() == (src / "node.img").read_bytes()
            if mode in ("symlink", "absent"):
                assert not (work / "calls").exists()
        assert not list(work.rglob(".fetch.*")) and not list(work.rglob(".reuse"))
        print("PASS", mode)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        check(Path(tmp).resolve())
