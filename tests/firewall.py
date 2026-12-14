"""Offline check of the pinned kube-router adaptation and guest cache."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile


def main(builder, archive, original, built):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        inputs = root / "inputs"
        inputs.mkdir()
        router = inputs / "kube-router"
        cache = root / "cache"
        cache.mkdir()
        curl = root / "curl"
        curl.write_text("#!/bin/sh\nexit 1\n")
        curl.chmod(0o755)
        env = dict(os.environ, PATH=tmp + os.pathsep + os.environ["PATH"])

        def run(*args, reject=False):
            p = subprocess.run([builder, *args], env=env, text=True,
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            if reject:
                assert p.returncode and "unexpected SHA-256" in p.stdout, p.stdout
            else:
                assert p.returncode == 0, p.stdout

        run("firewall-source", curl, root / "bad", reject=True)
        src = root / "src"
        run("firewall-source", archive, src)
        command, = src.glob("*/pkg/cmd/kube-router.go")
        body = command.read_text()
        assert body.count(".Informer()") == 3
        for name in ("Pods", "Namespaces", "NetworkPolicies"):
            assert f".{name}().Informer()" in body
        for marker in ("npc.Run(", "npc.Cleanup()", "kr.CacheSyncOrTimeout(",
                       "kr.Config.RunRouter", "supports only the network policy controller"):
            assert marker in body
        with tarfile.open(archive) as tar:
            for member in tar:
                path = src / member.name
                if member.isfile() and path != command:
                    assert tar.extractfile(member).read() == path.read_bytes(), path

        def guest(label, version="v1.36.6", arch="arm64", reject=False):
            work = root / label
            run("guest", version, arch, inputs, cache, work, reject=reject)
            return work / "bin/node/kube-router"

        router.write_bytes(b"custom")
        assert not guest("custom").exists()
        router.unlink()
        router.symlink_to(original)
        assert not guest("link").exists()
        router.unlink()
        shutil.copyfile(original, router)
        assert not guest("version", version="v1.36.5").exists()
        assert not guest("arch", arch="amd64").exists()
        digest = hashlib.sha256(built.read_bytes()).hexdigest()
        entry = cache / ("kube-router-arm64-" + digest)
        entry.write_bytes(b"broken")
        guest("corrupt", reject=True)
        entry.unlink()
        shutil.copy(built, entry)
        assert guest("hit").read_bytes() == built.read_bytes()
    print("PASS firewall source, fallback and verified cache")


if __name__ == "__main__":
    main(*(Path(arg).resolve(strict=True) for arg in sys.argv[1:]))
