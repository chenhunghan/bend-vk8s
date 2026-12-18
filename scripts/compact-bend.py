#!/usr/bin/env python3
"""Build a size-optimized CPU-only Bend host or guest in serial compiler jobs."""
import hashlib
from pathlib import Path
import re
import subprocess
import sys
import tempfile


MAC_PARTS = 5
GUEST_PARTS = 20
LINUX_PARTS = 32


def small_initial_batches(head):
    """Grow small CPU heaps one Bend page per size class and worker at a time."""
    # A fresh chain normally touches 32 KiB, even for one object. While
    # the heap is below 1 MiB, use one 1 KiB page. This still holds at
    # least one block of every class below NCLS. Keep recycled lists at
    # their exact KEEP length and amortize bank locks as usual on big heaps.
    original = "u32 n = got ? KEEP(cls) : cls < NCLS ? QUANTUM >> cls : 1;"
    layout = ("#define PAGE_BITS 7", "#define PAGE_LEN  (1ull << PAGE_BITS)",
              "#define NCLS      8", "u32 pages = (n << cls) >> PAGE_BITS;",
              "u32 p     = a32_add(a32_at(H, H_BUMP), pages);", original)
    if any(head.count(line + "\n") != 1 for line in layout):
        return head
    return head.replace(original, """u32 n = got ? KEEP(cls) : cls < NCLS ?
      (a32_load(a32_at(H, H_BUMP)) < 1024 ? PAGE_LEN : QUANTUM) >> cls : 1;""")


def split(source, parts=MAC_PARTS):
    # Bend 2.0.40 emits a table of functions for the CPU and a single
    # switch for the GPU. Only split the former, between complete cases.
    if "\n#define BANGS 0\n" not in source:
        raise ValueError("expected CPU-only Bend C")
    case = "#if !DEVICE\n  WL_CASE("
    start = source.index(case)
    end = source.index("// Monk\n", start)
    head, tail = source[:start], source[end:]
    head = small_initial_batches(head)
    if head.count("#define WL_FN      FAR PRESERVE") != 1:
        raise ValueError("unknown Bend function declaration")
    head = head.replace("#define WL_FN      FAR PRESERVE",
                        "#define WL_FN      __attribute__((noinline)) PRESERVE")
    # These forward declarations refer to the runtime after the segments.
    for decl in ("Term f32_show(", "Term f32_read(", "bool corpus_grow("):
        if head.count("static " + decl) != 1 or tail.count("static " + decl) != 1:
            raise ValueError("unexpected Bend runtime definition for " + decl)
        head = head.replace("static " + decl, decl)
        tail = tail.replace("static " + decl, decl)

    # Every translation unit must see the same allocator, pool, and tables.
    # Only part zero owns storage, runtime entry points and foreign effects.
    begin = head.index("static u64*    CORPUS;")
    stop = head.index("static const char* CLI_HELP", begin)
    globals_c = head[begin:stop]
    tables = re.compile(r"^(?:CONSTV|static const) (\w+ (?:wl_tab|FID_T|CID_T|STAT_IMG)\[\]) = (.*);$", re.M)
    if len(tables.findall(head)) != 4:
        raise ValueError("unknown Bend table layout")
    cuts = [start]
    for i in range(1, parts):
        cuts.append(source.index(case, start + (end - start) * i // parts, end))
    cuts.append(end)
    if len(set(cuts)) != len(cuts):
        raise ValueError("too few Bend segments")
    for n in range(parts):
        shared = re.sub(r"^static (?!const)", "extern " if n else "", globals_c, flags=re.M)
        if n:
            shared = re.sub(r"^(extern [^;=]+?) = .*?;", r"\1;", shared, flags=re.M)
        prefix = tables.sub(r"extern const \1;" if n else r"const \1 = \2;", head)
        yield (prefix[:begin] + shared + prefix[stop:] +
               source[cuts[n]:cuts[n+1]] + ("" if n else tail))


def pack_static(part):
    """Expand common Bend string cells in place at corpus initialization."""
    copy = "memcpy(H + STAT_OFF, STAT_IMG, STAT_LEN * sizeof(u64));"
    image = re.search(r"^const u64 STAT_IMG\[\] = \{ (.*) \};$", part, re.M)
    length = re.search(r"^#define STAT_LEN (\d+)$", part, re.M)
    if not image or not length or part.count(copy) != 1 or part.count("STAT_IMG") != 2:
        return part

    # Only accept a flat list of integer literals or simple macro calls.
    # Preserve all other cells verbatim in a second table for clang to
    # evaluate. In particular we need no knowledge of the pointer layout.
    words = re.findall(r"(?:[A-Za-z_]\w*\([^()]*\)|[0-9]+(?:ull)?)", image[1])
    if len(words) != int(length[1]) or ", ".join(words) != image[1]:
        return part
    codes = bytearray()
    literals = []
    # 0..127 store one word. 128..253 also emit a string link to the
    # previous cell. 254 carries a 24-bit table offset, 255 a literal.
    i = 0
    links = 0
    while i < len(words):
        word = words[i]
        if re.fullmatch(r"(?:0|[1-9][0-9]{0,2})ull", word) and int(word[:-3]) < 128:
            code = int(word[:-3])
            if (code < 126 and 2 <= i < len(words) - 1 and
                    words[i + 1] == f"term_ctr(CID_SCon, STAT_OFF + {i - 2})"):
                code += 128
                links += 1
                i += 1
            codes.append(code)
        elif ((link := re.fullmatch(r"term_ctr\(CID_SCon, STAT_OFF \+ (0|[1-9][0-9]{0,7})\)", word))
              and int(link[1]) < 1 << 24):
            codes.append(254)
            codes.extend(int(link[1]).to_bytes(3, "little"))
            links += 1
        else:
            codes.append(255)
            literals.append(word)
        i += 1
    if not links or len(codes) + 8 * len(literals) >= 8 * len(words):
        return part
    # The original table is available only in the verification build.
    data = f"""#ifdef VK8S_VERIFY_STATIC
{image[0]}
#endif
static const unsigned char vk8s_codes[] = {{ {', '.join(map(str, codes))} }};
static const u64 vk8s_literals[] = {{ {', '.join(literals)} }};"""
    decode = """{
    u64 lit = 0, pos = 0;
    for (u64 i = 0; i < STAT_LEN; ++i) {
      unsigned code = vk8s_codes[pos++];
      if (code < 254) {
        H[STAT_OFF + i] = code & 127;
        if (code >= 128) {
          H[STAT_OFF + i + 1] = term_ctr(CID_SCon, STAT_OFF + i - 2);
          ++i;
        }
      } else if (code == 254) {
        unsigned off = vk8s_codes[pos] | (vk8s_codes[pos + 1] << 8) | (vk8s_codes[pos + 2] << 16);
        pos += 3;
        H[STAT_OFF + i] = term_ctr(CID_SCon, STAT_OFF + off);
      } else {
        H[STAT_OFF + i] = vk8s_literals[lit++];
      }
    }
#ifdef VK8S_VERIFY_STATIC
    if (pos != sizeof vk8s_codes || lit != sizeof vk8s_literals / sizeof(u64)) abort();
    if (memcmp(H + STAT_OFF, STAT_IMG, STAT_LEN * sizeof(u64))) abort();
#endif
  }"""
    return (part[:image.start()] + data + part[image.end():]).replace(copy, decode)


def backport_vmm(source):
    """Backport bend-vmm fixes to the pinned effect emitted by Bend 2.0.40.

    Includes 35bd116 (vCPU waits), ffa28dd and e7e23dc (pause gate), 116e5f6
    (disk IO), 4d4569e (balloon batching), 48ea405 and a187f31
    (settle host writes), and the sparse RAM writer from 327d16d,
    9c7935b and 721ec17. The pack reader also uses macOS and Linux
    cache hints from 4c07f9d for vk8s layer images.

    Remove together with scripts/patches/bend-vmm.patch on the next
    VMM pin that includes these fixes. Never edit the user's Bend cache.
    """
    start = "// bend-vmm host layer: hypervisor effects for Bend on arm64, over\n"
    end = ("  io_eff(CID_0x2324e729258ea5021b37b97947af4c3f_host_hvf_Hvf_inflate_disk, "
           "hvf_inflate_disk_run);\n#endif\n}\n")
    if end not in source:
        return source  # Other pins, development checkouts and CLI tests.
    first = source.index(start)
    last = source.index(end, first) + len(end)
    effect = source[first:last].encode()
    before = "f06e5a1d9a891158b909419903f7d80a01b6c2ab82e85b312bc927f7cab2136e"
    after = "e6c83de39fda5fbc4d67707a7584300111887b0154c64976e4ce9705e10e084c"
    digest = hashlib.sha256(effect).hexdigest()
    # Host builders also apply XZ and connected LAN changes before Bend emits C. The same
    # patch applies to either verified input with zero fuzz.
    xz_before = "d0e9f24d46a85c35c3cfd373e88b65b9160e49a628d2de29dc11c768ab72e88e"
    xz_after = "f06251e87b3e9baa2531d3ec2095cb9d298d6998ac7e6d5537037e06a54b3e21"
    if digest in (after, xz_after):
        return source
    if digest == xz_before:
        after = xz_after
    elif digest != before:
        raise ValueError("unexpected pinned bend-vmm effect, review bend-vmm.patch")
    patch = Path(__file__).with_name("patches") / "bend-vmm.patch"
    with tempfile.TemporaryDirectory(prefix="vk8s-vmm-") as tmp:
        path = Path(tmp) / "hvf.c"
        path.write_bytes(effect)
        # GNU and BSD patch disagree on two hunks after the XZ backport.
        # Require exact context and verify the resulting digest below.
        subprocess.run(["git", "apply", "--no-index", "-p0", "--whitespace=nowarn"], cwd=tmp,
                       input=patch.read_bytes(), check=True)
        result = path.read_bytes()
    if hashlib.sha256(result).hexdigest() != after:
        raise ValueError("unexpected result applying bend-vmm.patch")
    return source[:first] + result.decode() + source[last:]


def split_lan_storage(part):
    """Apply bend-vmm ec27ac4 to the older pinned host effect."""
    # The nonzero descriptor sentinels keep the otherwise empty receive
    # buffers in the file. Only split the known layout with field accesses.
    start = "static struct {\n  int      fd;\n  int      wake[2];\n"
    end = "} hvf_lan = {.fd = -1, .wake = {-1, -1}};"
    if part.count(end) != 1 or "hvf_lan_io" in part:
        return part
    first = part.rfind("static struct {", 0, part.index(end))
    if first < 0 or not part.startswith(start + "  char     dir[104];", first):
        return part
    if len(re.findall(r"\bhvf_lan\b(?!\.)", part)) != 1:
        return part
    split_at = first + len(start)
    descriptors = end.replace("hvf_lan", "hvf_lan_io")
    part = part.replace(end, "} hvf_lan;")
    part = part[:split_at] + descriptors + "\nstatic struct {\n" + part[split_at:]
    return re.sub(r"\bhvf_lan\.(fd|wake)\b", r"hvf_lan_io.\1", part)


def compact_io_wait(part):
    """Keep small select sets on the stack and avoid requeuing idle waiters."""
    first = part.find("static void io_wait(Env e, bool block) {")
    if first < 0:
        return part
    last = part.find("\n}\n", first) + 3
    wait = part[first:last]
    if hashlib.sha256(wait.encode()).hexdigest() != (
            "0cf70a93ae2c92663c5ae612f37d78b1df4642bcb44ede8258f40ba40ff5e9ac"):
        return part  # Other runtime versions keep their own poller.
    wait = wait.replace("u8* set = io_mem(calloc(2, len));", """u64 local[32];
  u8* set = 2 * len <= sizeof local ? memset(local, 0, 2 * len)
                                    : io_mem(calloc(2, len));""")
    wait = wait.replace("u64 tick = io_tick();", "u64 tick = soon && block ? io_tick() : 0;")
    wait = wait.replace("if (select(", "int ready = select(").replace(
        "&tv) < 0) {", "&tv);\n  if (ready < 0) {")
    # The worker pipe is private to the poller. Recheck the earliest
    # deadline after handling its completions, which can run callbacks.
    wait = wait.replace("io_take(e);", "io_take(e);\n    ready--;").replace(
        "u64     now  = io_tick();", """u64 deadline = io_park ? io_park->next->time : 0;
  u64 now = deadline ? io_tick() : 0;
  if (ready <= 0 && (!deadline || deadline > now)) goto cleanup;""")
    wait = wait.replace("  free(set);", "cleanup:\n  if (set != (u8*)local) free(set);")
    return part[:first] + wait + part[last:]


def compact_unz(source):
    """Bound file decompression buffers in the pinned bend-kube-runtime 0.12.0.0."""
    end = ("  io_eff(CID_0x9e77ca668bf7a778a1520b32b67729c2_src_unz_Unz_file_sha256, "
           "unz_file_sha256_run);\n}\n#endif\n")
    if end not in source:
        return source
    first = source.index("// Unz\n// ===\n")
    last = source.index(end, first) + len(end)
    effect = source[first:last]
    before = "6bff0167cd3e4cdc327c044723d0329001880a49cf14f3d66e2bdbeee7b59790"
    after = "8d9284d6067ddbef4fca4dae72187385ea56d97e1d636236cd1c8cc0cb448291"
    digest = hashlib.sha256(effect.encode()).hexdigest()
    if digest == after:
        return source
    if digest != before:
        raise ValueError("unexpected pinned bend-kube-runtime decompressor")

    # Keep the existing 128 KiB of extra room for a full Zstd block.
    effect = effect.replace("#define UNZ_FLUSH (4u << 20)", "#define UNZ_FLUSH (128u << 10)")
    effect = effect.replace("#define UNZ_CHUNK (1u << 20)", "#define UNZ_CHUNK (128u << 10)")
    # A complete frame can fill the buffer exactly. Calling the decoder
    # again with no input would clear 'ended' while waiting for a new frame.
    effect = effect.replace("zin.pos == zin.size && zout.pos < zout.size",
                            "zin.pos == zin.size && (s->ended || zout.pos < zout.size)")
    if hashlib.sha256(effect.encode()).hexdigest() != after:
        raise ValueError("incomplete decompressor transformation")
    return source[:first] + effect + source[last:]


def host_runtime(part):
    part = compact_unz(part)
    return compact_io_wait(split_lan_storage(backport_vmm(pack_static(part))))


def build(source, output, verify=False, parts=MAC_PARTS):
    with tempfile.TemporaryDirectory(prefix="vk8s-clang-") as tmp:
        objects = []
        for n, part in enumerate(split(Path(source).read_text(), parts)):
            path = Path(tmp) / f"part{n}.c"
            path.write_text(host_runtime(part) if n == 0 else part)
            obj = path.with_suffix(".o")
            subprocess.run(["/usr/bin/clang", "-Xclang", "-clear-ast-before-backend",
                            "-Xclang", "-no-disable-free", "-x", "objective-c",
                            "-fobjc-arc", "-fmodules", "-std=c11", "-Oz",
                            *(["-DVK8S_VERIFY_STATIC"] if verify else []),
                            "-c", path, "-o", obj], check=True)
            objects.append(obj)
        # Dispatch functions were static in the single translation unit.
        # Let the usual strip step discard their names after linking.
        subprocess.run(["/usr/bin/clang", "-Wl,-dead_strip,-unexported_symbol,_WL_*",
                        *objects, "-lpthread", "-lm", "-o", output], check=True)


def musl_guest_spawn(head):
    """Replace only Bend 2.0.40's Process.run spawn plan, keeping its pipe pump."""
    start = head.index("  posix_spawn_file_actions_t actions;", head.index("static void process_call("))
    end = head.index("\n", head.index("  posix_spawn_file_actions_destroy(&actions);", start))
    digest = hashlib.sha256(head[start:end].encode()).hexdigest()
    if digest != "39a31c2f4261496ee36219c7aca3f1d59e4efbaa1c9d963bf157d62f7287320c":
        raise ValueError("review Bend Process.run file actions before building the musl guest")
    return (head[:start] + "  p->code = vk_guest_spawn(&child, p->argv, environ, NULL, pipes);"
            + head[end:])


def linux(source, output, target, parts, *, host=False, include=None, verify=False):
    # Zig 0.17.1 maps -Oz to -Os. Forward -Oz to Clang as well.
    # This is generated C without exception handlers. The single-unit
    # build retains the normal unwind tables for debugging.
    cc = ["clang"] if target == "native" else ["zig", "cc", "-target", target]
    flags = ["-Oz", "-Xclang", "-Oz", "-Xclang", "-clear-ast-before-backend",
             "-fno-asynchronous-unwind-tables",
             "-fno-unwind-tables", "-ffunction-sections", "-fdata-sections", "-w"]
    musl = not host and target.endswith("-linux-musl")
    if musl:
        # Compile as PIC even when zig cc defaults to static musl.
        # Avoid copy relocations for libc globals such as environ.
        flags.extend(["-fPIC", "-DVK8S_MUSL_GUEST", "-D_GNU_SOURCE", "-include",
                      str(Path(__file__).resolve().parents[1] / "host/effs/guest_spawn.h")])
    if include:
        flags.extend(["-I", str(Path(include).resolve())])
    if verify:
        flags.append("-DVK8S_VERIFY_STATIC")
    with tempfile.TemporaryDirectory(prefix="vk8s-linux-") as tmp:
        objects = []
        for n, part in enumerate(split(Path(source).read_text(), parts)):
            path = Path(tmp) / f"part{n}.c"
            if n == 0:
                part = host_runtime(part) if host else compact_io_wait(pack_static(part))
                if musl:
                    part = musl_guest_spawn(part)
            path.write_text(part)
            obj = path.with_suffix(".o")
            # Keep __FILE__ independent of the random staging directory.
            subprocess.run([*cc, *flags, "-c", path.name, "-o", obj.name],
                           cwd=tmp, check=True)
            path.unlink()
            objects.append(obj)
        if musl:
            # zig cc 0.14 ignores -dynamic for musl. PID 1 needs a real
            # dynamic loader for dlopen(libssl), on both supported Zigs.
            subprocess.run(["zig", "build-exe", "-target", target, "-dynamic", "-lc",
                            "-O", "ReleaseSmall", "-fstrip", "--gc-sections",
                            *objects, f"-femit-bin={output}"], check=True)
            return
        subprocess.run([*cc, "-Oz", "-s", "-Wl,--gc-sections", *objects,
                        "-lm", "-ldl", "-lpthread", "-o", output], check=True)


def guest(source, output, target, verify=False):
    linux(source, output, target, GUEST_PARTS, verify=verify)


def linux_host(source, output, target, include=None, verify=False):
    linux(source, output, target, LINUX_PARTS, host=True, include=include, verify=verify)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--guest"]:
        guest(*sys.argv[2:])
    elif sys.argv[1:2] == ["--linux"]:
        linux_host(*sys.argv[2:])
    else:
        build(*sys.argv[1:])
