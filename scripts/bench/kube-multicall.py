#!/usr/bin/env python3
"""Offline build experiment. No downloads, release changes or VM launches."""

import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile


# Pin the source and build metadata together. Never stamp an arbitrary tree
# with the version requested by a caller.
VERSION = "v1.36.6"
COMMIT = "1b2171b110bb2a2542e1322035c6583ec86eb976"
SHA256 = "53f24f30a8d3db882e3965d8296f57552cef170a9972e1c0d5b3f3d363505c68"
GO = "go1.26.10"
COMMANDS = ("kube-apiserver", "kube-controller-manager", "kube-scheduler", "kubectl")


def dispatch(src):
    # Keep upstream's imports (including side effects), signal handling,
    # flag parsing and exit codes. Exactly one Main runs per process.
    cmd = src / "cmd" / "vk8s-probe"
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
        imports.append(f'"k8s.io/kubernetes/cmd/vk8s-probe/{pkg}"')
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help=f"codeload tar.gz of kubernetes/kubernetes {COMMIT}")
    parser.add_argument("output", type=Path, help="new directory for the four commands")
    parser.add_argument("--native", action="store_true", help="build for this host and check CLI startup")
    parser.add_argument("--arch", choices=["arm64", "amd64"], default="arm64", help="Linux target")
    args = parser.parse_args()
    output = args.output.absolute()
    env = dict(os.environ, GOENV="off", GOFLAGS="", GOTOOLCHAIN="local", CGO_ENABLED="0",
               GOPROXY="off", GOMAXPROCS="2", GOMEMLIMIT="1450MiB")
    for key in ["GOOS", "GOARCH", "GOWORK"]:
        env.pop(key, None)
    if not args.native:
        env.update(GOOS="linux", GOARCH=args.arch)
    if subprocess.check_output(["go", "version"], env=env, text=True).split()[2] != GO:
        parser.error(f"use {GO} from PATH to match the release")
    major, minor, _ = VERSION[1:].split(".")
    flags = ["-s", "-w"]
    for pkg in ["k8s.io/client-go/pkg/version", "k8s.io/component-base/version"]:
        for k, v in [("gitVersion", VERSION), ("gitMajor", major), ("gitMinor", minor), ("gitCommit", COMMIT)]:
            flags.extend(["-X", f"{pkg}.{k}={v}"])
    with tempfile.TemporaryDirectory(suffix=".noindex", dir=output.parent) as tmp:
        with args.archive.open("rb") as archive:
            if hashlib.file_digest(archive, "sha256").hexdigest() != SHA256:
                parser.error("unexpected Kubernetes source archive")
            archive.seek(0)
            subprocess.run(["tar", "-xzf", "-", "-C", tmp], stdin=archive, check=True)
        src = Path(tmp) / f"kubernetes-{COMMIT}"
        dispatch(src)
        stage = Path(tmp) / "bin"
        stage.mkdir()
        exe = stage / COMMANDS[0]
        subprocess.run(["go", "build", "-p", "1", "-mod=vendor", "-buildvcs=false", "-trimpath",
                        "-tags=selinux,notest,grpcnotrace", "-ldflags=" + " ".join(flags),
                        "-o", exe, "./cmd/vk8s-probe"], env=env, cwd=src, check=True)
        for name in COMMANDS[1:]:
            (stage / name).symlink_to(exe.name)
        if args.native:
            smoke(stage)
        print(VERSION, exe.stat().st_size, "bytes")
        output.mkdir()
        for name in COMMANDS:
            (stage / name).rename(output / name)


if __name__ == "__main__":
    main()
