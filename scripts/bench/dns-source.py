"""Stage the CoreDNS sharing probe from an adapted eight-command tree.

Build inputs are read from Go's module cache. The output directory must
be new. Only its private copy of Kubernetes receives the extra packages.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil


def dependencies(cache, listing):
    # Hash module-relative paths so the probe can use any GOMODCACHE.
    lines = []
    for line in listing.read_text().splitlines():
        pkg, path = line.split(" ", 1)
        lines.append(pkg + " " + Path(path).relative_to(cache).as_posix())
    digest = hashlib.sha256("\n".join(sorted(lines)).encode()).hexdigest()
    if digest != "be54e517b9bf8407f3f128632c7ebbb919b5d4525132aa97e5d73e9bf0e7fe4b":
        raise ValueError("unexpected CoreDNS dependencies")
    for line in lines:
        pkg, path = line.split(" ", 1)
        yield pkg, cache / path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("source", "cache", "listing", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    src = args.source.resolve()
    out = args.output.resolve()
    if src == out or src in out.parents:
        parser.error("use an output directory outside Kubernetes")
    modules = (src / "vendor/modules.txt").read_text()
    known = set(modules.splitlines())
    extra = {}
    for pkg, path in dependencies(args.cache.resolve(), args.listing):
        if pkg in known or (src / "staging/src" / pkg).is_dir() or pkg == "github.com/coredns/coredns":
            continue
        root = next(part for part in (path, *path.parents) if "@" in part.name)
        name = pkg.removesuffix("/" + str(path.relative_to(root)))
        extra.setdefault((name, root), []).append(pkg)

    out.mkdir()
    tree = out / "kubernetes"
    shutil.copytree(src, tree, symlinks=True)
    vendor = tree / "vendor"
    overlay = {}
    for (name, root), packages in sorted(extra.items()):
        version = root.name.split("@")[1]
        mod = root / "go.mod"
        go = re.search(r"(?m)^go ([\d.]+)", mod.read_text()) if mod.exists() else None
        modules += f"# {name} {version}\n"
        if go:
            modules += f"## go {go[1]}\n"
        modules += "\n".join(sorted(packages)) + "\n"
        for pkg in packages:
            # Go's assembler needs a real working directory even with -overlay.
            dest = vendor / pkg
            dest.mkdir(parents=True, exist_ok=True)
            for path in (root / pkg.removeprefix(name).lstrip("/")).iterdir():
                if path.is_file() and not path.name.endswith(("_test.go", ".mod", ".sum")):
                    overlay[str(dest / path.name)] = str(path)

    (vendor / "modules.txt").write_text(modules)
    entry = tree / "cmd/vk8s-multicall/main.go"
    code = entry.read_text().replace("import (", 'import (\n_ "github.com/coredns/coredns/core/plugin"\n'
                                    '"github.com/coredns/coredns/coremain"', 1)
    code = code.replace('case "kube-proxy":', 'case "coredns": coremain.Run()\ncase "kube-proxy":')
    (out / "main.go").write_text(code)
    overlay[str(entry)] = str(out / "main.go")
    run = str(vendor / "github.com/coredns/coredns/coremain/run.go")
    code = Path(overlay[run]).read_text().replace(
        "func init() {", 'func init() {\n if filepath.Base(os.Args[0])!="coredns" {return}')
    (out / "run.go").write_text(code)
    overlay[run] = str(out / "run.go")
    (out / "overlay.json").write_text(json.dumps({"Replace": overlay}))


if __name__ == "__main__":
    main()
