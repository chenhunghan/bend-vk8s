"""Map CoreDNS packages from the Go module cache into a private guest build.

The Bend builder resolves the package graph, checks CoreDNS and generates
both entry points before invoking this helper. Never modify the Go cache.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re


def dependencies(cache, listing):
    # Hash module-relative paths to allow any GOMODCACHE.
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
    for name in ("source", "cache", "work"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    src = args.source.resolve()
    out = args.work.resolve()
    vendor = src / "vendor"
    modules = (vendor / "modules.txt").read_text()
    known = set(modules.splitlines())
    extra = {}
    for pkg, path in dependencies(args.cache, out / "packages"):
        if pkg in known or (src / "staging/src" / pkg).is_dir() or pkg == "github.com/coredns/coredns":
            continue
        root = next(part for part in (path, *path.parents) if "@" in part.name)
        name = pkg.removesuffix("/" + str(path.relative_to(root)))
        extra.setdefault((name, root), []).append(pkg)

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

    if hashlib.sha256(modules.encode()).hexdigest() != "5a6f30133e2f4757d69e32ad156325ab6cb9f2d9c95f705c46114eb6089aa163":
        raise ValueError("unexpected combined guest vendor list")
    (vendor / "modules.txt").write_text(modules)
    entry = src / "cmd/vk8s-multicall/main.go"
    run = str(vendor / "github.com/coredns/coredns/coremain/run.go")
    generated = out / "entry"
    overlay[str(entry)] = str(generated / "main.go")
    overlay[run] = str(generated / "run.go")
    (out / "overlay.json").write_text(json.dumps({"Replace": overlay}))


if __name__ == "__main__":
    main()
