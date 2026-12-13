#!/usr/bin/env python3
"""Build four Kubernetes commands from pinned source in a temporary tree."""

import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


# Pin the source and build metadata together. Never stamp an arbitrary tree
# with the version requested by a caller.
VERSION = "v1.36.6"
COMMIT = "1b2171b110bb2a2542e1322035c6583ec86eb976"
SHA256 = "53f24f30a8d3db882e3965d8296f57552cef170a9972e1c0d5b3f3d363505c68"
GO = "go1.26.10"
LINUX_ARM64 = "3bd1866d1c706c813bc49a7c34ed8e227067217351f8cab9c0f0d95e9472d2f7"
COMMANDS = ("kube-apiserver", "kube-controller-manager", "kube-scheduler", "kubectl")


def dispatch(src):
    # Keep upstream's imports (including side effects), signal handling,
    # flag parsing and exit codes. Exactly one Main runs per process.
    cmd = src / "cmd" / "vk8s-multicall"
    cmd.mkdir()
    imports = ['"os"', '"path/filepath"']
    cases = []
    for i, name in enumerate(COMMANDS):
        pkg = f"entry{i}"
        (cmd / pkg).mkdir()
        path, = [p for p in (src / "cmd" / name).glob("*.go")
                 if not p.name.endswith("_test.go")]
        data = path.read_text()
        if data.count("package main\n") != 1 or data.count("func main() {") != 1:
            raise ValueError(f"review changed upstream entry point {name}")
        adapted = data.replace("package main\n", f"package {pkg}\n")
        (cmd / pkg / "entry.go").write_text(adapted.replace("func main() {", "func Main() {"))
        imports.append(f'"k8s.io/kubernetes/cmd/vk8s-multicall/{pkg}"')
        cases.append(f'case "{name}": {pkg}.Main()')
    (cmd / "main.go").write_text(
        "package main\nimport (\n" + "\n".join(imports) +
        "\n)\nfunc main(){\nswitch filepath.Base(os.Args[0]) {\n" +
        "\n".join(cases) + "\ndefault: os.Exit(64)\n}\n}\n")


def smoke(directory):
    for name in COMMANDS:
        exe = directory / name
        version = ["version", "--client"] if name == "kubectl" else ["--version"]
        for args, expected in [(version, VERSION), (["--help"], name)]:
            out = subprocess.check_output([exe, *args], text=True, timeout=15,
                                          env={"HOME": str(directory), "PATH": "/usr/bin:/bin"})
            if expected not in out:
                raise RuntimeError(f"unexpected {name} {args} response")
            print("PASS", name, *args)


def sha256(stream):
    digest = hashlib.sha256()
    for chunk in iter(lambda: stream.read(128 * 1024), b""):
        digest.update(chunk)
    return digest.hexdigest()


def build(archive_path, output, arch, native, build_env):
    env = dict(build_env, GOENV="off", GOFLAGS="", GOTOOLCHAIN="local", CGO_ENABLED="0",
               GOPROXY="off", GOMAXPROCS="2", GOMEMLIMIT="1450MiB")
    for key in ["GOOS", "GOARCH", "GOWORK", "GOEXPERIMENT", "GOARM64", "GOAMD64"]:
        env.pop(key, None)
    if not native:
        env.update(GOOS="linux", GOARCH=arch)
    if subprocess.check_output(["go", "version"], env=env, text=True).split()[2] != GO:
        raise SystemExit(f"use {GO} from PATH to match the release")
    major, minor, _ = VERSION[1:].split(".")
    # The entry points are adapted. Stamp the pinned source date for reproducibility.
    flags = ["-s", "-w"]
    for pkg in ["k8s.io/client-go/pkg/version", "k8s.io/component-base/version"]:
        for k, v in [("gitVersion", VERSION), ("gitMajor", major), ("gitMinor", minor), ("gitCommit", COMMIT),
                     ("gitTreeState", "dirty"), ("buildDate", "2026-10-27T12:02:52Z")]:
            flags.extend(["-X", f"{pkg}.{k}={v}"])
    with tempfile.TemporaryDirectory(suffix=".noindex", dir=output.parent) as tmp:
        with archive_path.open("rb") as archive:
            if sha256(archive) != SHA256:
                raise SystemExit("unexpected Kubernetes source archive")
            archive.seek(0)
            subprocess.run(["tar", "-xzf", "-", "-C", tmp], stdin=archive, check=True)
        src = Path(tmp) / f"kubernetes-{COMMIT}"
        dispatch(src)
        stage = Path(tmp) / "bin"
        stage.mkdir()
        exe = stage / COMMANDS[0]
        subprocess.run(["go", "build", "-p", "1", "-mod=vendor", "-buildvcs=false", "-trimpath",
                        "-tags=selinux,notest,grpcnotrace", "-ldflags=" + " ".join(flags),
                        "-o", exe, "./cmd/vk8s-multicall"], env=env, cwd=src, check=True)
        for name in COMMANDS[1:]:
            (stage / name).symlink_to(exe.name)
        if native:
            smoke(stage)
        print(VERSION, exe.stat().st_size, "bytes")
        output.mkdir()
        for name in COMMANDS:
            (stage / name).rename(output / name)


def guest(cache, output, version, arch):
    # Other versions and targets use their original release executables.
    if (version, arch) != (VERSION, "arm64"):
        return
    cache.mkdir(parents=True, exist_ok=True)
    binary = cache / f"kube-{version}-{arch}-{LINUX_ARM64}"
    with tempfile.TemporaryDirectory(dir=cache, suffix=".noindex") as tmp:
        work = Path(tmp)
        if not binary.is_file():
            archive = work / "src.tgz"
            url = f"https://codeload.github.com/kubernetes/kubernetes/tar.gz/{COMMIT}"
            subprocess.run(["curl", "-fsSL", "--retry", "3", "-o", archive, url], check=True)
            # Allow the Go launcher to select the pinned compiler. Build
            # offline with that exact compiler and a disposable object cache.
            env = dict(os.environ, GOENV="off", GOWORK="off", GOTOOLCHAIN=GO)
            root = subprocess.check_output(["go", "env", "GOROOT"], cwd=work, env=env, text=True).strip()
            env.update(GOROOT=root, PATH=os.path.join(root, "bin") + os.pathsep + env["PATH"],
                       GOCACHE=str(work / "objects"))
            build(archive, work / "bin", arch, False, env)
            candidate = work / "bin" / COMMANDS[0]
        else:
            candidate = binary
        # Always verify the bytes sent to the packer, including cache hits.
        output.mkdir()
        target = output / COMMANDS[0]
        shutil.copyfile(candidate, target)
        with target.open("rb") as stream:
            if sha256(stream) != LINUX_ARM64:
                raise SystemExit(f"unexpected {version} {arch} executable from {candidate}")
        target.chmod(0o755)
        for name in COMMANDS[1:]:
            (output / name).symlink_to(target.name)
        if candidate != binary:
            candidate.replace(binary)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="source tar.gz, or build cache directory with --guest")
    parser.add_argument("output", type=Path, help="new directory for the four commands")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--guest", metavar="VERSION", help="prepare a pinned role for mksets.sh")
    mode.add_argument("--native", action="store_true", help="build for this host and check CLI startup")
    parser.add_argument("--arch", choices=["arm64", "amd64"], default="arm64", help="Linux target")
    args = parser.parse_args()
    output = args.output.absolute()
    if args.guest is not None:
        guest(args.source.absolute(), output, args.guest, args.arch)
    else:
        build(args.source, output, args.arch, args.native, os.environ)


if __name__ == "__main__":
    main()
