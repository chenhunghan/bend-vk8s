#!/usr/bin/env python3
"""Offline guest packaging checks using tiny files and one sqfstar worker."""
import gzip
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import tarfile
import tempfile


guest = Path(__file__).resolve().parents[1] / "scripts/guest"
install = runpy.run_path(str(guest / "install-kernel.py"))["install"]


def check_kernel(work):
    raw = work / "raw"
    image = work / "Image"
    raw.write_bytes(bytes(56) + b"ARM\x64" + bytes(256 * 1024))
    install(raw, image)
    packed = image.read_bytes()
    assert gzip.decompress(packed) == raw.read_bytes()
    assert len(packed) < raw.stat().st_size
    install(raw, image)
    assert image.read_bytes() == packed
    for data in (packed, b"abcdzimg" + bytes(64)):
        raw.write_bytes(data)
        install(raw, image)
        assert image.read_bytes() == data
    raw.write_bytes(b"bad")
    before = image.read_bytes()
    try:
        install(raw, image)
    except ValueError:
        pass
    else:
        raise AssertionError("invalid raw image accepted")
    assert image.read_bytes() == before
    print("PASS gzip round trip, reproducibility, prepacked input and failed replacement")


def check_defaults(work):
    kernel = work / "kernel"
    (kernel / "lib/modules/6.18-test").mkdir(parents=True)
    (kernel / "boot").mkdir()
    config = kernel / "boot/config-6.18-test"
    writer = work / "test sqfstar"
    writer.write_text('#!/bin/sh\ntest "$*" = "-help-comp xz" && echo "filters: arm, arm64, x86"\n')
    writer.chmod(0o755)

    def defaults(arch="arm64", base="", role="", tool=writer):
        env = dict(os.environ, ARCH=arch, SQFSTAR=str(tool),
                   VK8S_BASE_COMPRESSION=base, VK8S_ROLE_COMPRESSION=role)
        script = ('set -euo pipefail; . "$1"; guest_compression_defaults "$2"; '
                  'echo "$VK8S_BASE_COMPRESSION $VK8S_ROLE_COMPRESSION"')
        return subprocess.check_output(["bash", "-c", script, "test", guest / "compression.sh",
                                        kernel], env=env, text=True).strip()

    assert defaults() == "zstd zstd"
    config.write_text("CONFIG_SQUASHFS_XZ=y\nCONFIG_XZ_DEC=y\nCONFIG_XZ_DEC_ARM=y\n")
    assert defaults() == "zstd zstd"
    config.write_text(config.read_text() + "CONFIG_XZ_DEC_ARM64=y\n")
    assert defaults() == "xz xz-1m"
    assert defaults(arch="amd64") == "zstd zstd"
    assert defaults(base="zstd") == "zstd xz-1m"
    assert defaults(role="xz-64k") == "xz xz-64k"
    assert defaults(tool="/usr/bin/false") == "zstd zstd"
    writer.write_text('#!/bin/sh\necho "filters: arm, x86"\n')
    assert defaults() == "zstd zstd"
    config.write_text(config.read_text().replace("ARM64", "X86"))
    assert defaults(arch="amd64") == "xz xz-1m"
    assert defaults(arch="amd64", role="zstd") == "xz zstd"
    assert defaults(arch="arm64") == "zstd zstd"
    assert defaults(arch="unknown") == "zstd zstd"
    writer.write_text('#!/bin/sh\necho "filters: arm64, x86_64"\n')
    assert defaults(arch="amd64") == "zstd zstd"
    print("PASS guest compression defaults, overrides and kernel/tool fallback")


def check_roles(work):
    source = work / "all files"
    staged = work / "staged"
    out = work / "sets"
    for tree in (source, staged):
        (tree / "cni/bin").mkdir(parents=True)
        (tree / "cni/bin/link").symlink_to("../../kubelet")
        (tree / "cni/bin/bridge").write_bytes(b"bridge")
        (tree / "kubelet").write_bytes(b"node")
        (tree / "kubelet").chmod(0o755)
    (source / "kubectl").write_bytes(b"control")
    out.mkdir()
    (out / "images.img").touch()
    env = dict(os.environ, SQFSTAR_PROCESSORS="1", VK8S_ROLE_COMPRESSION="zstd",
               VK8S_BASE_COMPRESSION="zstd")
    subprocess.run([guest / "mksets.sh", source, out], env=env, check=True)
    assert sorted(p.name for p in out.iterdir()) == ["control-plane.img", "node.img"]
    reference = work / "reference.img"
    subprocess.run([guest / "mksqfs.sh", reference, staged, "--entries", "kubelet", "cni"], env=env, check=True)
    assert reference.read_bytes() == (out / "node.img").read_bytes()
    assert shutil.which("unsquashfs")
    assert subprocess.check_output(["unsquashfs", "-processors", "1", "-cat",
                                    out / "control-plane.img", "kubectl"]) == b"control"
    print("PASS streamed role matches staged image, separate control plane and stale role cleanup")

    # Exercise XZ on a non-native target too. Use x86 BCJ, available
    # even with squashfs-tools that predate the arm64 filter.
    subprocess.run([guest / "mksqfs.sh", reference, staged], env=env, check=True)
    env.update(ARCH="amd64", VK8S_ROLE_COMPRESSION="xz")
    base = work / "base.img"
    subprocess.run([guest / "mksqfs.sh", base, staged], env=env, check=True)
    assert base.read_bytes() == reference.read_bytes()
    (source / "kubelet").write_bytes(b"node" * 300001)
    build = [guest / "mksets.sh", source, out]
    codecs = (("zstd", 262144, 6), ("xz-64k", 65536, 4), ("xz", 262144, 4), ("xz-1m", 1048576, 4))
    guest_tar = work / "guest.tar"
    with tarfile.open(guest_tar, "w") as archive:
        archive.add(source / "kubelet", arcname="bin/test")
    for codec, size, method in codecs:
        env["VK8S_BASE_COMPRESSION"] = codec
        command = [guest / "mksqfs.sh", base, staged, guest_tar]
        subprocess.run(command, env=env, check=True)
        data = base.read_bytes()
        assert subprocess.check_output(["unsquashfs", "-processors", "1", "-cat",
                                        base, "guest/bin/test"]) == (source / "kubelet").read_bytes()
        assert int.from_bytes(data[12:16], "little") == size
        assert int.from_bytes(data[16:20], "little") > 0  # keep fragments
        assert int.from_bytes(data[20:22], "little") == method
        assert subprocess.check_output(["unsquashfs", "-processors", "1", "-cat",
                                        base, "cni/bin/bridge"]) == b"bridge"
        subprocess.run(command, env=env, check=True)
        assert base.read_bytes() == data
    env["VK8S_BASE_COMPRESSION"] = "invalid"
    assert subprocess.run(command, env=env, stderr=subprocess.PIPE).returncode == 2
    assert base.read_bytes() == data
    env["VK8S_BASE_COMPRESSION"] = "xz"
    broken = dict(env, UNSQUASHFS="false")
    assert subprocess.run(command, env=broken).returncode != 0
    assert base.read_bytes() == data
    assert not list(work.glob("base.img.tmp.*"))
    print("PASS independent base codecs, fragments, reproducibility and read-back failure")

    for codec, size, method in codecs:
        env["VK8S_ROLE_COMPRESSION"] = codec
        subprocess.run(build, env=env, check=True)
        node = out / "node.img"
        header = node.read_bytes()[:96]
        assert int.from_bytes(header[12:16], "little") == size
        assert int.from_bytes(header[16:20], "little") == 0  # no fragments
        assert int.from_bytes(header[20:22], "little") == method
        first = {f.name: f.read_bytes() for f in out.iterdir()}
        subprocess.run(build, env=env, check=True)
        assert first == {f.name: f.read_bytes() for f in out.iterdir()}

    # Fail verification of the second populated role after the first
    # role has changed. Previous images must survive the failed build.
    reader = work / "bad reader"
    reader.write_text("""#!/bin/sh
for arg do
    case "$arg" in */control-plane.img) printf broken!; exit 0 ;; esac
done
exec unsquashfs "$@"
""")
    reader.chmod(0o755)
    (source / "kubelet").write_bytes(b"replacement")
    env["UNSQUASHFS"] = str(reader)
    for codec, _, _ in codecs:
        env["VK8S_ROLE_COMPRESSION"] = codec
        failed = subprocess.run(build, env=env, capture_output=True)
        assert failed.returncode and b"contents differ for kubectl" in failed.stderr, failed.stderr
        assert first == {f.name: f.read_bytes() for f in out.iterdir()}
    print("PASS role round trip, reproducibility and rejection before replacement for Zstd and XZ")


def check_multicall(work):
    # Independent release fixtures. A changed pin must also update this test.
    config = {
        "VERSION": "v1.36.6",
        "COMMANDS": ("kube-apiserver", "kube-controller-manager", "kube-scheduler", "kubectl"),
        "LINUX_ARM64": "5ddf7438152813525d4c8388f6e988a7255819f5987fb47b5b22eff10cb7647b",
        "NODE_COMMANDS": ("kubelet", "kubeadm"),
        "SHARED_LINUX_ARM64": {
            "0.14.1": "6d57d486c1866e96986cd9bc15556443b48a542b8120255e9d8265e9bf78b836",
            "0.17.1": "5b120e2c38a17d7558db748aec37762bdd79d112a1d258444030b1796d8e27cb",
        },
        "NODE_LINUX_ARM64": {
            "0.14.1": "a4c9265083435737891d140139e8f0a891f3672a5eab7144e4bdc143a4ee1af4",
            "0.17.1": "33363ccf5999af23bf57eaddcf9a66d6064eaba738f2b25861dc83d15168719e",
        },
    }
    source, out = work / "control inputs", work / "control sets"
    source.mkdir()
    tools = work / "offline"
    tools.mkdir()
    for tool in ["curl", "go"]:
        (tools / tool).write_text("#!/bin/sh\nexit 99\n")
        (tools / tool).chmod(0o755)
    env = dict(os.environ, ARCH="arm64", SQFSTAR_PROCESSORS="1", VK8S_ROLE_COMPRESSION="zstd",
               PATH=str(tools) + os.pathsep + os.environ["PATH"])
    for name in config["COMMANDS"]:
        (source / name).write_text(name)
    build = [guest / "mksets.sh", source, out]
    subprocess.run(build + ["v1.35.0"], env=env, check=True)
    image = out / "control-plane.img"
    original = image.read_bytes()
    subprocess.run(build + [config["VERSION"]], env=dict(env, ARCH="amd64"), check=True)
    assert image.read_bytes() == original
    cache = out / ".kube-cache"
    assert not cache.exists()
    cache.mkdir()
    bad = cache / f'kube-{config["VERSION"]}-arm64-{config["LINUX_ARM64"]}'
    bad.write_bytes(b"corrupt")
    failed = subprocess.run(build + [config["VERSION"]], env=env, capture_output=True)
    assert failed.returncode and b"unexpected" in failed.stderr, failed.stderr
    assert image.read_bytes() == original
    assert all((source / name).read_text() == name for name in config["COMMANDS"])
    print("PASS version and architecture selection, corrupt cache rejection and input preservation")

    # A worker-only input must never fetch or embed the control plane.
    node = work / "worker"
    node.mkdir()
    for name in config["NODE_COMMANDS"]:
        (node / name).write_text(name)
    pack_node = [guest / "mksets.sh", node, out, config["VERSION"]]
    zig = tools / "zig"
    zig.write_text("#!/bin/sh\necho unknown\n")
    zig.chmod(0o755)
    subprocess.run(pack_node, env=env, check=True)
    node_image = out / "node.img"
    for name in config["NODE_COMMANDS"]:
        assert subprocess.check_output(["unsquashfs", "-processors", "1", "-cat",
                                        node_image, name]) == name.encode()
    previous = node_image.read_bytes()
    for version, digest in config["NODE_LINUX_ARM64"].items():
        zig.write_text(f"#!/bin/sh\necho {version}\n")
        bad = cache / f'kube-{config["VERSION"]}-arm64-{digest}'
        bad.write_bytes(b"corrupt")
        failed = subprocess.run(pack_node, env=env, capture_output=True)
        assert failed.returncode and bad.name.encode() in failed.stderr, failed.stderr
        assert node_image.read_bytes() == previous
    print("PASS worker-only Zig fallback and per-toolchain cache verification")

    # Complete releases place the executable in node. The four control
    # links resolve only when the two sets share the guest bin directory.
    for name in config["NODE_COMMANDS"]:
        (source / name).write_text(name)
    sha = tools / "shasum"
    router = source / "kube-router"
    router.write_text("official-router")
    official_router = "819392fc4ad4574ce7239a57756a97473df282f78562f2615f19b2a1ef0a7b41"
    for version, digest in config["SHARED_LINUX_ARM64"].items():
        zig.write_text(f"#!/bin/sh\necho {version}\n")
        target = cache / f'kube-{config["VERSION"]}-arm64-{digest}'
        target.write_bytes(b"fixture")
        failed = subprocess.run(build + [config["VERSION"]], env=env, capture_output=True)
        assert failed.returncode and target.name.encode() in failed.stderr, failed.stderr
        # Simulate the digest only for the tiny executable fixture.
        sha.write_text(f'''#!/bin/sh
case "$(cat "$3")" in
    fixture) echo "{digest}  $3" ;;
    official-router) echo "{official_router}  $3" ;;
    custom-router) echo "unrecognized  $3" ;;
    *) exit 1 ;;
esac
''')
        sha.chmod(0o755)
        subprocess.run(build + [config["VERSION"]], env=env, check=True)
        root = work / f"merged-{version}"
        for disk in node_image, image:
            subprocess.run(["unsquashfs", "-processors", "1", "-mem", "8M",
                            "-no-progress", "-d", root, disk], check=True)
        assert (root / "vk8s-paired-v1").read_text() == "vk8s-paired-v1\n"
        for name in config["COMMANDS"] + config["NODE_COMMANDS"]:
            assert (root / name).samefile(root / "kubelet")
            assert (source / name).read_text() == name
        assert (root / "kube-router").readlink() == Path("kubelet")
        assert router.read_text() == "official-router"
        router.write_text("custom-router")
        subprocess.run(build + [config["VERSION"]], env=env, check=True)
        assert subprocess.check_output(["unsquashfs", "-processors", "1", "-cat",
                                        node_image, "kube-router"]) == b"custom-router"
        router.write_text("official-router")
        sha.unlink()
    router.unlink()
    print("PASS shared release links, marker and both compiler pins")

    # Keep custom binaries intact. Simulate the pinned release input only
    # for the corrupt-cache check so this test never needs a release download.
    store = work / "store"
    store.mkdir()
    (store / "kine").write_bytes(b"custom")
    (store / "etcdctl").write_bytes(b"custom client")
    pack_store = [guest / "mksets.sh", store, out, config["VERSION"]]
    subprocess.run(pack_store, env=env, check=True)
    assert subprocess.check_output(["unsquashfs", "-processors", "1", "-cat",
                                    image, "kine"]) == b"custom"
    assert subprocess.check_output(["unsquashfs", "-processors", "1", "-cat",
                                    image, "etcdctl"]) == b"custom client"
    (store / "etcdctl").unlink()
    previous = image.read_bytes()
    sha = tools / "shasum"
    sha.write_text("""#!/bin/sh
case "$3" in
  */store/etcdctl) echo "f5d3b165f488b0d3d22e5116764e80ffebe6fa3314d9d85c26b39be80764f087  $3";;
  */store/kine) echo "948e988426883994f3f4602e9c1b1a7afe7acdf49a56325c56a1baf10c0e0a58  $3";;
  *) echo "bad  $3";;
esac
""")
    sha.chmod(0o755)
    for version, digest in [
        ("0.14.1", "b5c6c6de9c6c7b3a57f6253d883ff772550342973f3232f95cdca242a891ed59"),
        ("0.17.1", "e11fe30a8cf4e0b71ace05c6b0348c7f1fcbe4e6b1ae4e0669f1cf731531b5d4"),
    ]:
        zig.write_text(f"#!/bin/sh\necho {version}\n")
        bad = cache / f"kine-arm64-{digest}"
        bad.write_bytes(b"corrupt")
        failed = subprocess.run(pack_store, env=env, capture_output=True)
        assert failed.returncode and bad.name.encode() in failed.stderr, failed.stderr
        assert image.read_bytes() == previous
    client = store / "etcdctl"
    client.write_bytes(b"fixture")
    for version, digest in [
        ("0.14.1", "c658652787cf280051b76c2ab96194165f5c5c5d51c0ad69e03b090ae16cf8d5"),
        ("0.17.1", "15f9deb1bfc017c6bfc2661c9f625f5bb021fd888db11cd54b39d413421a7b67"),
    ]:
        zig.write_text(f"#!/bin/sh\necho {version}\n")
        bad = cache / f"kine-arm64-{digest}"
        bad.write_bytes(b"corrupt")
        failed = subprocess.run(pack_store, env=env, capture_output=True)
        assert failed.returncode and bad.name.encode() in failed.stderr, failed.stderr
        assert image.read_bytes() == previous
    client.unlink()
    client.symlink_to("kine")
    failed = subprocess.run(pack_store, env=env, capture_output=True)
    assert failed.returncode and b"kine-arm64-e11fe30a" in failed.stderr, failed.stderr
    assert image.read_bytes() == previous
    sha.unlink()
    print("PASS custom Kine preservation and per-toolchain cache verification")

    runtime = work / "runtime"
    runtime.mkdir()
    for name in ("containerd", "ctr", "containerd-shim-runc-v2"):
        (runtime / name).write_text(name)
    pack_runtime = [guest / "mksets.sh", runtime, out, config["VERSION"]]
    subprocess.run(pack_runtime, env=env, check=True)
    for command in runtime.iterdir():
        assert subprocess.check_output(["unsquashfs", "-processors", "1", "-cat",
                                        node_image, command.name]) == command.read_bytes()
    previous = node_image.read_bytes()
    # Report the pinned digests for the two inputs only. The staged
    # daemon still has to pass its own verification before installation.
    sha.write_text("""#!/bin/sh
case "$3" in
  */runtime/containerd) digest=3767af0036181088921aefcf99fc3bbef208d88cc697b7a79b8960b6525c2470;;
  */runtime/ctr) digest=a914e8d53d71ac29cb3971e445733af4a3c41db22c0e485e4b220ee8687d5d5c;;
  *) digest=bad;;
esac
echo "$digest  $3"
""")
    sha.chmod(0o755)
    for version, digest in [
        ("0.14.1", "9dc8a9d0f9e5fd7bbc905a6f9b9c5dc90c8f1b626494381dc61c8e973b164c35"),
        ("0.17.1", "21bad93bc1ffcc9af2838577c3729bcdb96fef865818c9f566eedaae73e08eb2"),
    ]:
        zig.write_text(f"#!/bin/sh\necho {version}\n")
        bad = cache / f"containerd-arm64-{digest}"
        bad.write_bytes(b"corrupt")
        failed = subprocess.run(pack_runtime, env=env, capture_output=True)
        assert failed.returncode and bad.name.encode() in failed.stderr, failed.stderr
        assert node_image.read_bytes() == previous
    (runtime / "ctr").unlink()
    (runtime / "ctr").symlink_to("containerd")
    subprocess.run(pack_runtime, env=env, check=True)
    sha.unlink()
    print("PASS custom containerd preservation, symlink fallback and cache rejection")

    network = work / "network"
    plugins = network / "cni/bin"
    plugins.mkdir(parents=True)
    for name in ("bridge", "host-local", "loopback", "portmap"):
        (plugins / name).write_text(name)
    pack_network = [guest / "mksets.sh", network, out, config["VERSION"]]
    subprocess.run(pack_network, env=env, check=True)
    role = out / "node.img"
    for plugin in plugins.iterdir():
        assert subprocess.check_output(["unsquashfs", "-processors", "1", "-cat",
                                        role, plugin.relative_to(network)]) == plugin.read_bytes()
    # Simulate the pinned inputs to exercise the verified cache path offline.
    sha.write_text("""#!/bin/sh
case "$3" in
  */bin/bridge) digest=be7b685275cfea7b073b66e34e2352b1674a07e7c50cd28515d7712adfa4831b;;
  */bin/host-local) digest=12891c124ae2327907151db5fe96b72151d1639cd5394c48c18c9eba9d61df20;;
  */bin/loopback) digest=55daf20bda8cb674cf52eb7da3991b4800f26aa039ac3646683ba1c8762bc546;;
  */bin/portmap) digest=d984cfd1a42483e230f57cd74c62db33204f042fa6eabfdd611c6f08496a4bf9;;
  *) digest=bad;;
esac
echo "$digest  $3"
""")
    sha.chmod(0o755)
    bad = cache / "cni-arm64-bbc712106aff0dd1a997f108b626f865800556a9c91832d08cf14d54cc8bba37"
    bad.write_bytes(b"corrupt")
    previous = role.read_bytes()
    failed = subprocess.run(pack_network, env=env, capture_output=True)
    assert failed.returncode and bad.name.encode() in failed.stderr, failed.stderr
    assert role.read_bytes() == previous
    extra = plugins / ".custom"
    extra.write_bytes(b"custom")
    subprocess.run(pack_network, env=env, check=True)
    assert subprocess.check_output(["unsquashfs", "-processors", "1", "-cat",
                                    role, "cni/bin/.custom"]) == b"custom"
    extra.unlink()
    alias = plugins / "loopback"
    alias.unlink()
    alias.symlink_to("bridge")
    subprocess.run(pack_network, env=env, check=True)
    alias.unlink()
    alias.symlink_to("portmap")
    failed = subprocess.run(["python3", guest / "verify-role.py", role, network, "cni"],
                            capture_output=True)
    assert failed.returncode and b"wrong symlink" in failed.stderr
    sha.unlink()
    print("PASS custom CNI preservation, cache rejection and nested link verification")

    links = work / "commands"
    links.mkdir()
    main, *aliases = config["COMMANDS"]
    (links / main).write_bytes(b"executable")
    for alias in aliases:
        (links / alias).symlink_to(main)
    subprocess.run([guest / "mksqfs.sh", image, links, "--entries", main, *aliases], env=env, check=True)
    (links / aliases[0]).unlink()
    (links / aliases[0]).symlink_to("wrong")
    failed = subprocess.run(["python3", guest / "verify-role.py", image, links, aliases[0]],
                            env=env, capture_output=True)
    assert failed.returncode and b"wrong symlink" in failed.stderr
    print("PASS multicall command links and rejection of a mismatched target")


with tempfile.TemporaryDirectory() as tmp:
    check_kernel(Path(tmp))
    check_defaults(Path(tmp))
    check_roles(Path(tmp))
    check_multicall(Path(tmp))
