"""Generate the experimental CoreDNS init overlay in an empty scratch directory.

Only for the measured Go 1.26.10, Linux arm64 and Kubernetes 1.36.6 graphs.
Uses private runtime internals. Never install this in GOROOT or a release.
See docs/ref/kube-multicall.md for the guest comparison.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess


def graph(path, digest):
    lines = sorted(path.read_text().splitlines())
    if hashlib.sha256("\n".join(lines).encode()).hexdigest() != digest:
        raise ValueError(f"{path}: unexpected package graph")
    return {name: deps for name, _, *deps in map(str.split, lines)}


def closure(packages):
    # The dispatcher itself and cgo are required in both modes.
    used = {"k8s.io/kubernetes/cmd/vk8s-multicall", "runtime/cgo"}
    todo = ["github.com/coredns/coredns/core/plugin", "github.com/coredns/coredns/coremain",
            "os", "path/filepath"]
    while todo:
        pkg = todo.pop()
        if pkg != "C" and pkg not in used:
            used.add(pkg)
            todo.extend(packages[pkg])
    return used


def symbol(pkg):
    path, slash, tail = pkg.rpartition("/")
    return json.dumps(path + slash + tail.replace(".", "%2e"))


# Read the first init function's package using the layout of initTask
# in the pinned proc.go. Retain the linker's order and doInit1 checks.
FILTER = """
func vkInit(tasks []*initTask) {
 if len(argslice)==0 { doInit(tasks); return }
 name:=argslice[0]
 for i:=len(name)-1; i>=0; i-- {if name[i]=='/' {name=name[i+1:];break}}
 dns:=name=="coredns"
 for _,t:=range tasks {
  if t.state!=0 || t.nfns==0 {doInit1(t);continue}
  ptr:=add(unsafe.Pointer(t), 8)
  fn:=*(*func())(unsafe.Pointer(&ptr))
  pkg:=funcpkgpath(findfunc(abi.FuncPCABIInternal(fn)))
  if vkNeeded(pkg,dns) {doInit1(t)}
 }
}
func vkNeeded(pkg string, dns bool) bool {
 switch pkg {
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("original", "combined", "overlay", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    base = graph(args.original, "6e0d084a3566e3f1cd7d2fbea7f8978a24ad18d911bac94e5e72b2fb862bc1a3")
    both = graph(args.combined, "d88d55ac542e67030fb23fae69b644cffa26cadf916943311adf108902aa8a87")
    dns = closure(both)
    root = Path(subprocess.check_output(["go", "env", "GOROOT"], text=True).strip())
    proc = root / "src/runtime/proc.go"
    if hashlib.sha256(proc.read_bytes()).hexdigest() != "b0ea864c1dd251cd9146644863ae9126ca57761dff05862dc80ab0799925fec6":
        parser.error("unexpected Go runtime")
    source = proc.read_text().replace("\t\tdoInit(m.inittasks)", "\t\tvkInit(m.inittasks)") + FILTER
    for group, test in ((set(base) - dns, "!dns"), (dns - set(base), "dns")):
        source += "case " + ",".join(map(symbol, sorted(group))) + ":return " + test + "\n"
    source += "}\nreturn true\n}\n"
    overlay = json.loads(args.overlay.read_text())
    output = args.output.resolve()
    output.mkdir()
    (output / "proc.go").write_text(source)
    overlay["Replace"][str(proc)] = str(output / "proc.go")
    (output / "split.json").write_text(json.dumps(overlay))


if __name__ == "__main__":
    main()
