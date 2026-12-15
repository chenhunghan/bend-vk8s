import Base
import ../guest/plan.bend as P

# Where vk8s finds its guest assets (kernel, initramfs, the read-only
# assets disk, the data disk template), and how it fetches them: from the
# GitHub release named by the manifest's version, each archive checked
# against its pinned SHA-256 before it is unpacked. VK8S_ASSETS (a local
# build) bypasses all of it.

# An archive of a release and the SHA-256 it must have.
type AssetFile is Data:
  AssetFile{name: String, sum: String}

def Assets.default_base() -> String:
  "https://github.com/chenhunghan/bend-vk8s/releases/download"

def Assets.dir(+home: String, +ver: String) -> String:
  home ++ "/.vk8s/assets/" ++ ver

def Assets.url(+base: String, +ver: String, +file: String) -> String:
  base ++ "/" ++ ver ++ "/" ++ file

# The four files a cluster needs, as `test -f` arguments.
def Assets.have_sh(+dir: String) -> String:
  "test -f " ++ P.Plan.sh_quote(dir ++ "/Image") ++ " -a -f " ++ P.Plan.sh_quote(dir ++ "/vk8s.cpio")
    ++ " -a -f " ++ P.Plan.sh_quote(dir ++ "/assets.img") ++ " -a -f " ++ P.Plan.sh_quote(dir ++ "/data.img")

def Assets.fetch_one(+base: String, +ver: String, f: AssetFile) -> String:
  match f:
    case AssetFile{+name, sum}:
      "curl -fL --retry 3 --progress-bar -o \"$t/" ++ name ++ "\" " ++ P.Plan.sh_quote(Assets.url(base, ver, name))
        ++ " && echo " ++ P.Plan.sh_quote(sum ++ "  " ++ name) ++ " | (cd \"$t\" && shasum -a 256 -c -s)"
        ++ " || { echo " ++ P.Plan.sh_quote("vk8s: " ++ name ++ ": download failed or SHA-256 mismatch") ++ " >&2; rm -rf \"$t\"; exit 1; }"
        ++ "; tar -xzSf \"$t/" ++ name ++ "\" -C \"$t\" && rm -f \"$t/" ++ name ++ "\" || { rm -rf \"$t\"; exit 1; }; "

# A SHA-256 check of "SUM  NAME" lines on stdin (docs/ref/explore-linux-
# hosts.md, Phase 1): shasum where present (macOS, as before), else GNU
# coreutils' sha256sum for Linux hosts without Perl's shasum.
def Assets.sha256_check() -> String:
  "if command -v shasum >/dev/null 2>&1; then shasum -a 256 -c -s; else sha256sum -c --status; fi"

# Only these release members are plain files worth compressing. The
# kernel and SquashFS images are compressed already. Copying the sparse
# data template as an ordinary file could allocate its entire capacity.
def Assets.compressible(+member: String) -> Bool:
  String.eq(member, "vk8s.cpio") || String.eq(member, "libssl.3.dylib") || String.eq(member, "libcrypto.3.dylib")

# Work inside the private staging directory after verification. APFS
# clones keep the source layout, so ask ditto for a fresh copy. A host
# without filesystem compression can keep the verified original.
def Assets.compress_sh(+member: String) -> String:
  Bool.pick(String, Assets.compressible(member),
    "if [ -x /usr/bin/ditto ] && [ \"$(uname -s)\" = Darwin ]; then src=\"$t\"/" ++ P.Plan.sh_quote(member)
      ++ "; dst=\"$t/.compressed\"; /usr/bin/ditto --noclone --hfsCompression \"$src\" \"$dst\" 2>/dev/null"
      ++ " && /usr/bin/cmp -s \"$src\" \"$dst\" && mv -f \"$dst\" \"$src\" || rm -f \"$dst\"; fi; ", "")

# The two published initramfs files predate the read-ahead cap in
# scripts/guest/stage0.sh. Remove this backport with the next asset pins.
# Reuse the 569 bytes of comments after the shebang. Move the following
# 335 bytes (module loading and the disk wait) ahead of the cap. The
# newc file length, mode, alignment and every other member stay intact.
def Assets.readahead() -> String:
  "$bb mkdir -p /sys; if $bb mount -t sysfs sysfs /sys; then for disk in /sys/block/vd*; do "
    ++ "[ -r \"$disk/ro\" ] && read -r ro < \"$disk/ro\" && [ \"$ro\" = 1 ] || continue; "
    ++ "read -r kb < \"$disk/queue/read_ahead_kb\" && [ \"$kb\" -gt 256 ] || continue; "
    ++ "echo 256 > \"$disk/queue/read_ahead_kb\"; done; $bb umount /sys; fi"

# Work on a private copy only after archive verification. Require the
# exact result too. Missing tools or any failure keep the original file.
def Assets.boot_sh(+offset: U32, digest: String) -> String:
  "(cd \"$t\" && cp vk8s.cpio .boot && { dd if=vk8s.cpio bs=1 skip=" ++ U32.show((offset + 569 : U32))
    ++ " count=335 2>/dev/null && printf '%-568s\\n' " ++ P.Plan.sh_quote(Assets.readahead())
    ++ "; } | dd of=.boot bs=1 seek=" ++ U32.show(offset) ++ " conv=notrunc 2>/dev/null"
    ++ " && echo " ++ P.Plan.sh_quote(digest ++ "  .boot") ++ " | (" ++ Assets.sha256_check()
    ++ ") && mv -f .boot vk8s.cpio) || rm -f \"$t/.boot\"; "

def Assets.boot.select(cpio: Bool, arm: Bool, amd: Bool) -> String:
  match cpio arm amd:
    case True{} True{} False{}:
      Assets.boot_sh(1357390, "924154b7ce90bba5b7a57953d739158d9feb130cdd44646e571cf98b60f75eda")
    case True{} False{} True{}:
      Assets.boot_sh(1324746, "2594cf72939744cf26294db697a41b17bda98b5e7dccd4a3440045315c70f795")
    case _ _ _:
      ""

def Assets.boot_patch(member: String, +ver: String, +sum: String) -> String:
  Assets.boot.select(String.eq(member, "vk8s.cpio"),
    String.eq(ver, "v1.36.6-0c159773") && String.eq(sum, "b0f209442e0ac7b403362802124fae2e07d778b76d7a9ddab4eebf29a0cababc"),
    String.eq(ver, "v1.36.6-fe20fbe1") && String.eq(sum, "c6bc500128101c70fa2d48ff5a3f5bbe573071b424042ff5cbc2764e64773c02"))

# Older hosts share these published directories and expect a raw disk.
def Assets.packed_template(+ver: String) -> Bool:
  Bool.not(String.eq(ver, "v1.36.6-0c159773") || String.eq(ver, "v1.36.6-fe20fbe1"))

def Assets.template_sum(fs: List<&2, AssetFile>) -> String:
  match fs:
    case Nil{}:
      ""
    case Con{AssetFile{name, sum}, rest}:
      Bool.pick(String, String.eq(name, "data.img.tgz"), sum, Assets.template_sum(rest))

# Recheck a private copy against the compiled pin before expanding it.
# Link the finished sparse file into place without replacing a live disk.
def Assets.template_sh(+dir: String, +dst: String, digest: String) -> String:
  +source +target = P.Plan.sh_quote(dir ++ "/data.img.tgz") P.Plan.sh_quote(dst)
  "set -eu; umask 077; src=" ++ source ++ "; dst=" ++ target
    ++ "; [ -f \"$src\" ] && [ ! -L \"$src\" ] && [ ! -e \"$dst\" ] && [ ! -L \"$dst\" ] || exit 1"
    ++ "; t=$(mktemp -d \"$dst.new.XXXXXX\"); trap 'rm -rf \"$t\"' EXIT"
    ++ "; cp -P \"$src\" \"$t/data.img.tgz\"; [ ! -L \"$t/data.img.tgz\" ]"
    ++ "; (cd \"$t\"; echo " ++ P.Plan.sh_quote(digest ++ "  data.img.tgz") ++ " | (" ++ Assets.sha256_check() ++ "))"
    ++ "; tar -xzSf \"$t/data.img.tgz\" -C \"$t\" data.img; chmod 600 \"$t/data.img\"; ln \"$t/data.img\" \"$dst\""

# One archive, strictly (security review F7): downloaded into this run's
# own staging directory, checked against its SHA-256, then listed: it must
# hold exactly one regular file, named as the archive without ".tgz",
# before it is unpacked.
def Assets.fetch_one_strict(+base: String, +ver: String, f: AssetFile) -> String:
  match f:
    case AssetFile{+name, +sum}:
      +member = String.take(name, Nat.sub(String.length(name), 4n))
      "curl -fL --retry 3 --progress-bar -o \"$t/" ++ name ++ "\" " ++ P.Plan.sh_quote(Assets.url(base, ver, name))
        ++ " && echo " ++ P.Plan.sh_quote(sum ++ "  " ++ name) ++ " | (cd \"$t\" && " ++ Assets.sha256_check() ++ ")"
        ++ " || { echo " ++ P.Plan.sh_quote("vk8s: " ++ name ++ ": download failed or SHA-256 mismatch") ++ " >&2; rm -rf \"$t\"; exit 1; }"
        ++ "; l=$(tar -tvzf \"$t/" ++ name ++ "\") && [ \"$(printf '%s\\n' \"$l\" | wc -l | tr -d ' ')\" = 1 ] && case \"$l\" in -*\" " ++ member ++ "\") ;; *) false ;; esac"
        ++ " || { echo " ++ P.Plan.sh_quote("vk8s: " ++ name ++ ": unexpected archive members") ++ " >&2; rm -rf \"$t\"; exit 1; }"
        ++ Bool.pick(String, String.eq(name, "data.img.tgz") && Assets.packed_template(ver), "; ",
          "; tar -xzSf \"$t/" ++ name ++ "\" -C \"$t\" " ++ P.Plan.sh_quote(member) ++ " && rm -f \"$t/" ++ name ++ "\" || { rm -rf \"$t\"; exit 1; }; "
            ++ Assets.boot_patch(member, ver, sum) ++ Assets.compress_sh(member))

# Each entry binds a member digest and length to a specific archive
# pin. No cache index or previous release manifest is trusted.
type Member is Data:
  Member{archive: String, sum: String, bytes: U32, digest: String}

def Assets.member(+name: String, +sum: String, pins: List<&2, Member>) -> Maybe<&2, Member>:
  match pins:
    case Nil{}:
      None{}
    case Con{+p, rest}:
      match p:
        case Member{+file, +sha, bytes, digest}:
          Bool.pick(Maybe<&2, Member>, String.eq(sha, sum) && String.eq(file, name),
            Some{p}, Assets.member(name, sum, rest))

# Staging is beside the release for boot files, inside the release for
# roles and inside its host directory for the two Darwin libraries.
def Assets.reuse_path(+name: String) -> String:
  +boot = String.eq(name, "Image.tgz") || String.eq(name, "base.img.tgz")
  +host = String.eq(name, "libssl.3.dylib.tgz") || String.eq(name, "libcrypto.3.dylib.tgz")
  +up = Bool.pick(String, boot, "..", Bool.pick(String, host, "../../..", "../.."))
  "\"$t\"/" ++ up ++ "/v*.*.*-????????/" ++ Bool.pick(String, host, "host/", "")
    ++ P.Plan.sh_quote(String.take(name, Nat.sub(String.length(name), 4n)))

# Clone before checking the digest so a concurrent prune or replacement
# cannot change the bytes we install. Use a private inode, never a hard
# link. A size check skips hashing large role images that changed.
def Assets.reuse(pin: Maybe<&2, Member>, download: String) -> String:
  match pin:
    case None{}:
      download
    case Some{Member{+name, sum, +bytes, +digest}}:
      +member = String.take(name, Nat.sub(String.length(name), 4n))
      "if ! (for prev in " ++ Assets.reuse_path(name) ++ "; do "
        ++ "[ -f \"$prev\" ] && [ ! -L \"$prev\" ] || continue; "
        ++ "case $(uname -s) in Darwin) size=$(stat -f %z \"$prev\") && set -- -cP ;; "
        ++ "Linux) size=$(stat -c %s \"$prev\") && set -- --reflink=always -P ;; *) break ;; esac || continue; "
        ++ "[ \"$size\" = " ++ U32.show(bytes) ++ " ] || continue; "
        ++ "cp \"$@\" \"$prev\" \"$t/.reuse\" && [ -f \"$t/.reuse\" ] && [ ! -L \"$t/.reuse\" ]"
        ++ " && chmod 600 \"$t/.reuse\" && echo " ++ P.Plan.sh_quote(digest ++ "  .reuse")
        ++ " | (cd \"$t\" && " ++ Assets.sha256_check() ++ ")"
        ++ " && mv \"$t/.reuse\" \"$t\"/" ++ P.Plan.sh_quote(member) ++ " && exit 0; "
        ++ "rm -f \"$t/.reuse\" || break; done; exit 1) 2>/dev/null; then " ++ download ++ "fi; "

# Neither the sparse writable template nor the boot script backport
# may be satisfied by an unpacked member, even with an erroneous pin.
def Assets.reusable(+name: String) -> Bool:
  Bool.not(String.eq(name, "data.img.tgz") || String.eq(name, "vk8s.cpio.tgz"))

def Assets.install(+base: String, +ver: String, +f: AssetFile, pins: List<&2, Member>) -> String:
  match f:
    case AssetFile{+name, sum}:
      pin = Bool.pick(Maybe<&2, Member>, Assets.reusable(name), Assets.member(name, sum, pins), None{})
      Assets.reuse(pin, Assets.fetch_one_strict(base, ver, f))

def Assets.fetch_all(+base: String, +ver: String, fs: List<&2, AssetFile>, +pins: List<&2, Member>) -> String:
  match fs:
    case Nil{}:
      ""
    case Con{f, rest}:
      Assets.install(base, ver, f, pins) ++ Assets.fetch_all(base, ver, rest, pins)

# Download into a fresh, private staging directory beside the target
# (mktemp, mode 0700, unique per run), verify, unpack, then rename it into
# place unless another run finished first: no run deletes another's work,
# and vk8s never sees a partial asset set.
def Assets.fetch_sh.pinned(+dir: String, +base: String, +ver: String, fs: List<&2, AssetFile>, +pins: List<&2, Member>) -> String:
  "umask 077; mkdir -p \"$(dirname " ++ P.Plan.sh_quote(dir) ++ ")\" && t=$(mktemp -d \"$(dirname " ++ P.Plan.sh_quote(dir) ++ ")/.fetch.XXXXXX\") || exit 1; "
    ++ Assets.fetch_all(base, ver, fs, pins) ++ "chmod 755 \"$t\"; if [ -e " ++ P.Plan.sh_quote(dir) ++ " ]; then rm -rf \"$t\"; else mv \"$t\" " ++ P.Plan.sh_quote(dir) ++ "; fi"

def Assets.fetch_sh(+dir: String, +base: String, +ver: String, fs: List<&2, AssetFile>) -> String:
  Assets.fetch_sh.pinned(dir, base, ver, fs, [])

# Whether every archive is pinned by a 64-character SHA-256 hex digest.
def Assets.pinned(fs: List<&2, AssetFile>) -> Bool:
  match fs:
    case Nil{}:
      True{}
    case Con{AssetFile{n, +sum}, t}:
      Bool.and(Nat.is_eq(String.length(sum), 64n), Assets.pinned(t))

# --- Per-role asset sets (docs/GOAL.md section 9; docs/ref/footprint-
# decisions.md D1). Every VM boots the base files (Image, vk8s.cpio,
# base.img, data.img); each attaches one read-only squashfs disk per set of
# its role, <set>.img, which a release pins as <set>.img.tgz.

# A role set's archive.
type SetFile is Data:
  SetFile{set: String, file: AssetFile}

def Assets.has(xs: +List<String>, +x: String) -> Bool:
  match xs:
    case Nil{}:
      False{}
    case Con{y, t}:
      String.eq(x, y) || Assets.has(t, x)

# images (the preloaded add-on tars) only where the image cache does not
# run: with it, kubelet pulls the add-ons through the cache (A3).
def Assets.images_unless(cached: Bool) -> +List<String>:
  match cached:
    case True{}:
      Nil{}
    case False{}:
      ["images"]

def Assets.role_sets.pick(sa: Bool, cl: Bool, wk: Bool, ca: Bool, cached: Bool) -> +List<String>:
  match sa cl wk ca:
    case True{} _ _ _:
      Con{"node", Con{"control-plane", Assets.images_unless(cached)}}
    case False{} True{} _ _:
      ["node", "control-plane", "classic"]
    case False{} False{} True{} _:
      Con{"node", Assets.images_unless(cached)}
    case False{} False{} False{} True{}:
      ["cache"]
    case False{} False{} False{} False{}:
      Nil{}

# The sets a VM of this role mounts, in disk order: a standalone control
# plane (also a node) node and control-plane; a classic one (its pods run
# on the host cluster; kubeadm, in node, makes its PKI) node, control-plane
# and classic; a worker node; the image cache cache. images joins the
# standalone control plane and the worker unless the cache runs (cached).
def Assets.role_sets(+role: String, cached: Bool) -> +List<String>:
  Assets.role_sets.pick(String.eq(role, "standalone"), String.eq(role, "classic"), String.eq(role, "worker"),
    String.eq(role, "cache"), cached)

def Assets.set_files.keep(hit: Bool, f: AssetFile, rest: List<&2, AssetFile>) -> List<&2, AssetFile>:
  match hit:
    case True{}:
      Con{f, rest}
    case False{}:
      rest

# The archives of these sets, in the manifest's order.
def Assets.set_files(+sets: +List<String>, fs: List<&2, SetFile>) -> List<&2, AssetFile>:
  match fs:
    case Nil{}:
      Nil{}
    case Con{SetFile{+s, f}, t}:
      Assets.set_files.keep(Assets.has(sets, s), f, Assets.set_files(sets, t))

def Assets.files_of(fs: List<&2, SetFile>) -> List<&2, AssetFile>:
  match fs:
    case Nil{}:
      Nil{}
    case Con{SetFile{s, f}, t}:
      Con{f, Assets.files_of(t)}

# Whether each set's archive is named <set>.img.tgz (the host looks for
# <set>.img in the assets dir).
def Assets.sets_named(fs: List<&2, SetFile>) -> Bool:
  match fs:
    case Nil{}:
      True{}
    case Con{SetFile{s, AssetFile{n, sum}}, t}:
      Bool.and(String.eq(n, s ++ ".img.tgz"), Assets.sets_named(t))

# The disk files of these sets in an assets dir.
def Assets.set_paths(+dir: String, sets: +List<String>) -> +List<String>:
  match sets:
    case Nil{}:
      Nil{}
    case Con{s, t}:
      Con{dir ++ "/" ++ s ++ ".img", Assets.set_paths(dir, t)}

# The files these archives unpack to (each holds one, named as the
# archive without ".tgz").
def Assets.paths(+dir: String, +packed: Bool, fs: List<&2, AssetFile>) -> +List<String>:
  match fs:
    case Nil{}:
      Nil{}
    case Con{AssetFile{+name, sum}, t}:
      member = Bool.pick(String, packed && String.eq(name, "data.img.tgz"), name, String.take(name, Nat.sub(String.length(name), 4n)))
      Con{dir ++ "/" ++ member, Assets.paths(dir, packed, t)}

def Assets.file_paths(+dir: String, fs: List<&2, AssetFile>) -> +List<String>:
  Assets.paths(dir, False{}, fs)

def Assets.fetch_missing(+dir: String, +base: String, +ver: String, fs: List<&2, AssetFile>, +pins: List<&2, Member>) -> String:
  match fs:
    case Nil{}:
      ""
    case Con{AssetFile{+name, +sum}, rest}:
      "if [ ! -f " ++ P.Plan.sh_quote(dir ++ "/" ++ String.take(name, Nat.sub(String.length(name), 4n))) ++ " ]; then "
        ++ Assets.install(base, ver, AssetFile{name, sum}, pins) ++ "fi; " ++ Assets.fetch_missing(dir, base, ver, rest, pins)

# Fetch the archives whose file the assets dir lacks into a fresh,
# private staging dir inside it (Assets.fetch_one_strict: checksum, one
# member), then move each file into place unless another run placed it
# first: the base files' dir gains a set without being replaced.
def Assets.fetch_into_sh.pinned(+dir: String, +base: String, +ver: String, fs: List<&2, AssetFile>, +pins: List<&2, Member>) -> String:
  +d = P.Plan.sh_quote(dir)
  "umask 077; mkdir -p " ++ d ++ " && t=$(mktemp -d " ++ d ++ "/.fetch.XXXXXX) || exit 1; "
    ++ Assets.fetch_missing(dir, base, ver, fs, pins)
    ++ "for f in \"$t\"/*; do [ -f \"$f\" ] || continue; n=${f##*/}; [ -e " ++ d ++ "/\"$n\" ] || mv \"$f\" " ++ d ++ "/\"$n\"; done; rm -rf \"$t\""

def Assets.fetch_into_sh(+dir: String, +base: String, +ver: String, fs: List<&2, AssetFile>) -> String:
  Assets.fetch_into_sh.pinned(dir, base, ver, fs, [])

# --- Optional sets (docs/ref/review-bend-vk8s-pr-48.md #3). The build
# makes images only after scripts/guest/images.sh ran, and a release pins
# only the sets it has; the image cache is not fatal either. So images and
# cache are optional: a VM boots without them (kubelet then pulls the
# add-ons from the registries; the cache VM does not start, and containerd
# pulls directly). Every other set is required.
def Assets.optional(+s: String) -> Bool:
  String.eq(s, "images") || String.eq(s, "cache")

def Assets.sets_with.keep(keep: Bool, +s: String, +rest: +List<String>) -> +List<String>:
  match keep:
    case True{}:
      s <> rest
    case False{}:
      rest

# The sets whose disk the assets dir holds; have holds one Bool per set,
# in the same order (Vk8s.have_each of Assets.set_paths).
def Assets.present(sets: +List<String>, have: +List<Bool>) -> +List<String>:
  match sets have:
    case Nil{} _:
      Nil{}
    case Con{s, t} Nil{}:
      Nil{}
    case Con{+s, t} Con{h, u}:
      Assets.sets_with.keep(h, s, Assets.present(t, u))

# The sets whose disk the assets dir lacks.
def Assets.absent(sets: +List<String>, have: +List<Bool>) -> +List<String>:
  match sets have:
    case Nil{} _:
      Nil{}
    case Con{+s, t} Nil{}:
      s <> Assets.absent(t, Nil{})
    case Con{+s, t} Con{h, u}:
      Assets.sets_with.keep(Bool.not(h), s, Assets.absent(t, u))

# The absent sets a VM cannot boot without: vk8s stops with an error.
def Assets.missing_required.go(+s: String) -> Bool:
  Bool.not(Assets.optional(s))

def Assets.missing_required.pick(sets: +List<String>) -> +List<String>:
  match sets:
    case Nil{}:
      Nil{}
    case Con{+s, t}:
      Assets.sets_with.keep(Assets.missing_required.go(s), s, Assets.missing_required.pick(t))

def Assets.missing_required(sets: +List<String>, have: +List<Bool>) -> +List<String>:
  Assets.missing_required.pick(Assets.absent(sets, have))

# The absent optional sets: vk8s warns and goes on without them.
def Assets.missing_optional.pick(sets: +List<String>) -> +List<String>:
  match sets:
    case Nil{}:
      Nil{}
    case Con{+s, t}:
      Assets.sets_with.keep(Assets.optional(s), s, Assets.missing_optional.pick(t))

def Assets.missing_optional(sets: +List<String>, have: +List<Bool>) -> +List<String>:
  Assets.missing_optional.pick(Assets.absent(sets, have))

# --- The macOS host's OpenSSL 3 (docs/ref/macos-tls.md). macOS ships no
# OpenSSL 3, and every TLS path of the host dlopens one. The arm64
# release pins libssl.3.dylib.tgz and libcrypto.3.dylib.tgz (each one
# file; scripts/host-openssl.sh makes them) beside the guest assets; a
# Mac fetches them once, with the same checks, into host/ of its assets
# dir.

def Assets.host_dir.pick(local: Bool, +env: String, +home: String, +ver: String) -> String:
  match local:
    case True{}:
      env ++ "/host"
    case False{}:
      Assets.dir(home, ver) ++ "/host"

# host/ of VK8S_ASSETS (env) when it is set, else of the pinned release's
# assets dir.
def Assets.host_dir(+env: String, +home: String, +ver: String) -> String:
  Assets.host_dir.pick(Bool.not(String.is_empty(env)), env, home, ver)

# Whether to fetch the host's OpenSSL: the release pins it, the host is
# macOS, and host/ lacks a file of it.
def Assets.host_fetch(fs: List<&2, AssetFile>, mac: Bool, have: Bool) -> Bool:
  Bool.not(List.is_empty(&2, AssetFile, fs)) && mac && Bool.not(have)

# --- Optional sets fetched on demand (docs/GOAL.md section 11). gvisor
# (runsc, its containerd shim, gvisor-bin/) and etcd (etcd, etcdutl) left
# node and control-plane for sets of their own (scripts/guest/sets.txt):
# a VM attaches gvisor only when its cluster was made with --gvisor, and
# etcd only when it was made with --backing-store etcd. Once asked for,
# they are required (Assets.optional stays False for them).

# The sets split off node and control-plane.
def Assets.split(+s: String) -> Bool:
  String.eq(s, "gvisor") || String.eq(s, "etcd")

def Assets.gvisor_if(on: Bool) -> +List<String>:
  match on:
    case True{}:
      ["gvisor"]
    case False{}:
      Nil{}

def Assets.etcd_if(on: Bool) -> +List<String>:
  match on:
    case True{}:
      ["etcd"]
    case False{}:
      Nil{}

# The optional sets of a role: gvisor on a node (a standalone control
# plane, a worker) with gVisor on, etcd on a control plane (standalone or
# classic) with the etcd backing store. Off, none, whatever the role.
def Assets.extra_sets(gvisor: Bool, etcd: Bool, +role: String) -> +List<String>:
  match gvisor etcd:
    case False{} False{}:
      Nil{}
    case _ _:
      List.append(&2, String,
        Assets.etcd_if(etcd && (String.eq(role, "standalone") || String.eq(role, "classic"))),
        Assets.gvisor_if(gvisor && (String.eq(role, "standalone") || String.eq(role, "worker"))))

# xs, then ys (xs itself when ys is empty).
def Assets.add_sets(xs: +List<String>, ys: +List<String>) -> +List<String>:
  match ys:
    case Nil{}:
      xs
    case Con{+y, +t}:
      List.append(&2, String, xs, Con{y, t})

# Assets.role_sets with the optional sets after the role's own, in disk
# order: etcd, then gvisor.
def Assets.role_sets.v2(+role: String, cached: Bool, gvisor: Bool, etcd: Bool) -> +List<String>:
  Assets.add_sets(Assets.role_sets(role, cached), Assets.extra_sets(gvisor, etcd, role))

# Whether a release pins this set.
def Assets.pins_set(+s: String, fs: List<&2, SetFile>) -> Bool:
  Bool.not(List.is_empty(&2, AssetFile, Assets.set_files([s], fs)))

def Assets.unsplit.keep(drop: Bool, +s: String, +rest: +List<String>) -> +List<String>:
  match drop:
    case True{}:
      rest
    case False{}:
      s <> rest

# A release made before the split pins no gvisor or etcd set: its node and
# control-plane sets hold runsc and etcd. From that release's assets dir
# (released), a split set it does not pin is left out: the VM finds the
# binaries in node and control-plane. A local build (VK8S_ASSETS) keeps
# every set: there, a split set is required.
def Assets.unsplit(sets: +List<String>, +fs: List<&2, SetFile>, +released: Bool) -> +List<String>:
  match sets:
    case Nil{}:
      Nil{}
    case Con{+s, t}:
      Assets.unsplit.keep(released && Assets.split(s) && Bool.not(Assets.pins_set(s, fs)), s,
        Assets.unsplit(t, fs, released))

# The sets of want that have does not hold.
def Assets.not_in(want: +List<String>, +have: +List<String>) -> +List<String>:
  match want:
    case Nil{}:
      Nil{}
    case Con{+s, t}:
      Assets.sets_with.keep(Bool.not(Assets.has(have, s)), s, Assets.not_in(t, have))
