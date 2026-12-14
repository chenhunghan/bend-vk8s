# Layer disk: compressed layer images, and an image kept twice

## Reading small files and the next header together, 2026-12-14

For a single regular file of 1–32,767 bytes, the Zstd writer requests
the payload, tar padding and following header in one worker call. The
worker returns the block word and the next header's actual byte count
and nonzero prefix. Bend still validates the header. Empty files need
no data worker. Larger files keep the existing extent comparison.
No on-disk format or compression setting changes.

Nine pairs of native macOS ARM64 runs alternated the writer at c79c9ab
and this change. Each ran one fresh process per verified system layer
tar, compiled with Clang `-Oz`. The table shows medians across the 28
layers per run. CPU and elapsed time are sums and peak RSS is the
largest single writer in each run.

| Writer | CPU, ms | Elapsed, ms | Peak RSS, KiB | Image bytes |
| --- | ---: | ---: | ---: | ---: |
| Separate reads | 893.5 | 949.8 | 17,248 | 83,472,384 |
| Combined reads | 854.2 | 911.6 | 17,088 | 83,472,384 |

Writer CPU fell 4.4%. This excludes download and decompression. All 28
images and usage reports matched byte for byte. All 3,020 regular files
matched the input when decoded with `unsquashfs`. The native writer also
passed `tests/layer_duplicates.py` under AddressSanitizer, including
short payloads, partial headers and a bad checksum in the following
header. See [production measurements](production-footprint.md) for
whole-cluster CPU after startup.

## Assembling metadata once, 2026-12-14

The Bend writer computes usage before encoding so it can release the
input entries during encoding. It counts inode and directory bytes in
parallel, derives the framed lengths from the counts, then joins the
metadata blocks, indexes, extended attributes and padding in one pass.
The image format and compression settings stay unchanged.

On macOS ARM64 we alternated native `tests/layer_image.bend` writers
compiled with Clang `-Oz`, comparing 2192504 and this change. The
system set used seven pairs of runs, each launching a fresh writer per
layer. The large fixture used five pairs and contained 8,000 directories,
each with an empty file, a 100-byte file and a symlink. Values are
medians. CPU sums the writers in each run and peak RSS takes the
largest writer.

| Input | Previous peak KiB | New peak KiB | Previous CPU, ms | New CPU, ms |
| --- | ---: | ---: | ---: | ---: |
| 28 system layers | 18,560 | 17,248 | 897.7 | 891.8 |
| 32,000 entries | 100,624 | 73,936 | 1,547.3 | 1,525.5 |

Peak writer RSS fell 7.1% and 26.5% respectively. The CPU differences
were small. Both builds produced identical images and usage reports
for the system set. All 3,020 regular files matched the tar entries
after decoding. The large fixture produced identical 1,609,728-byte
images. These are transient costs during image creation. See the
[default cluster measurements](production-footprint.md) for idle use.

### Larger data block trial

In a separate experiment, 1 MiB Zstd data blocks on the five largest
layers saved 840 KiB but raised median peak writer RSS by 1,008 KiB.
One fresh default cluster with the experimental host used 1,112 MiB
physical memory and 7.718% of one core over ten awake minutes, up
from 1,077 MiB and 7.286% in the preceding run. A single comparison
cannot isolate the cause. We kept the 512 KiB setting.

## Zstd block size for large layers, 2026-12-14

The default writer chooses the block size once per image, from the
uncompressed tar size. At 16 MiB or more it uses Zstd level 3 and
512 KiB blocks. Smaller tars and unknown file sizes keep level 4 and
128 KiB blocks. This limits the extra buffering to large layers. Dense
Zstd, ARM64 XZ and LZ4 keep their previous settings. An existing image
carries its own block size in its superblock and needs no conversion.

Nine paired macOS ARM64 runs alternated order between the native
`tests/layer_image.bend` writer at 4de6e46 and the new writer. Both
used Clang `-Oz` and the same 28 unpacked system layer tars from
v1.36.6. Each row gives medians over runs of all 28 layers, excluding
downloads, decompression and verification. Peak RSS is the largest
single writer in each run.

| Writer | Image bytes | CPU, ms | Elapsed, ms | Peak RSS, KiB |
| --- | ---: | ---: | ---: | ---: |
| Fixed 128 KiB | 85,573,632 | 912.6 | 971.7 | 18,192 |
| Size selected per layer | 83,472,384 | 863.5 | 921.8 | 18,656 |

Five images used the larger blocks. Across all images the writer used
5.4% less CPU and 2.5% fewer bytes, with a 464 KiB increase in peak RSS.
We decoded all 3,020 regular files with `unsquashfs` and compared each
with its tar entry. The [live run](production-footprint.md) measures the
whole cluster separately.

## Zero padding in layer headers, 2026-12-14

The native layer reader now returns a tar header's original length and
a byte list ending at its last nonzero byte. The host still reads all
512 bytes. The Bend parser checks the actual length before interpreting
the prefix. A short nonempty read fails even if the whole list is empty.
An omitted suffix adds zero to the checksum, ends strings and pads
octal fields. The checksum field itself is counted as eight spaces.
Extended headers and file data use the original untrimmed reads.

For the 28 distinct layer tars from the four v1.36.6 system images, the
writer read 5,454 header blocks including end markers. A separate count
at the IO boundary showed 1,748,622 byte list entries instead of
2,792,448, a 37.4% reduction. This avoids allocating 1,043,826 list
entries over the full run. Those entries were never all live at once.

We compared native macOS ARM64 builds of `tests/layer_image.bend` at
98f4e14 and with this change. Both used Clang `-Oz`, the default Bend
worker count and Zstd level 4. Ten pairs alternated execution order. Each
round launched a fresh writer for each layer and matched all 28 reports
and image SHA-256 hashes. The table shows medians across rounds.

| Metric | 98f4e14 | Trimmed header lists |
| --- | ---: | ---: |
| Writer CPU | 987.65 ms | 949.65 ms |
| Elapsed | 1,044.85 ms | 1,007.55 ms |
| Largest writer peak RSS | 18,184 KiB | 18,184 KiB |
| Image bytes | 85,573,632 | 85,573,632 |

This is a cold layer creation saving. An already populated store
bypasses this work. The experiment excludes the VM and downloads.

## Image path and tar header costs, 2026-12-13

The SquashFS writer now indexes exact guest paths. It uses the same
string for duplicate checks and hard link lookup. There are no host
directory entries to case-fold or rename when building an image.
Ordinary unpacking still maintains its per-directory host names.
Both readers now parse octal fields in one bounded pass, without
copying or reversing the fields. The block size and codec are unchanged.

We compared 8d4aaab and this change on macOS ARM64. Eight pairs of
native `tests/layer_image.bend` runs alternated order. Both writers
used Clang `-Oz`, one Bend thread and the default Zstd level 4. Each
round processed the same 28 verified v1.36.6 system layer tars with
one process per layer. CPU and elapsed time sum the child processes.
Peak RSS is the largest child peak in each round. The table shows
medians over the eight rounds.

| Metric | 8d4aaab | Exact image paths and single-pass numbers | Reduction |
| --- | ---: | ---: | ---: |
| Writer CPU | 1.427 s | 0.957 s | 33.0% |
| Elapsed | 1.117 s | 1.009 s | 9.6% |
| Peak RSS | 16,896 KiB | 14,312 KiB | 15.3% |
| SquashFS images | 85,573,632 bytes | 85,573,632 bytes | 0% |

Every writer report and image SHA-256 matched. The comparison excludes
downloads, decompression, the VM and the idle service. For whole-cluster
measurements see [production defaults](production-footprint.md).

## Layer metadata reads, 2026-12-13

For binary reads with a limit of 1 MiB or less, a single worker job
opens the file, checks its type and size, reads it and closes it. The
snapshotter uses the same operation with text decoding for shared
layer records. It still checks the current file on each poll. A missing
record triggers the existing measurement fallback. The record must be
a regular file and the last path component cannot be a symbolic link.

A native macOS ARM64 benchmark compared 581ff9c with the new reader
using clang `-Oz`. Each process opened and read a
300-byte version 2 layer record 5,000 times and checked the accumulated
length. We alternated order over eight pairs per path. Values are median
process CPU times on a warm local filesystem.

| Path | Previous | Revised | Reduction |
| --- | ---: | ---: | ---: |
| Host binary read, 64 KiB limit | 246.91 ms | 151.33 ms | 38.7% |
| Snapshotter text read, 64 MiB limit | 193.37 ms | 156.78 ms | 18.9% |

The temporary read buffer for this file now requests 301 bytes.
Previously the binary reader requested 1,048,577 bytes and the text
reader requested 4,097. These are allocation requests. Resident memory
and VM idle CPU were outside this test. The snapshotter change requires
a guest release before it reaches installations using pinned assets.

## Default layer writer CPU, 2026-12-13

The layer reader now walks the tar header once for its checksum,
shares list tails between adjacent fields and stops reading names at
the first NUL or field boundary. The Zstd settings are unchanged.

We compared native builds of `tests/layer_image.bend` on macOS ARM64
with clang `-Oz` and the default compressor. Each run
wrote all 28 distinct layer tars from the four v1.36.6 system images.
Eight pairs alternated which build ran first. CPU includes user and
system time in the writer processes. Elapsed time sums the writes,
including process startup. Both columns report medians.

| Measure | Previous reader | Revised reader | Reduction |
| --- | ---: | ---: | ---: |
| Writer CPU | 1.546 s | 1.427 s | 7.7% |
| Elapsed | 1.233 s | 1.107 s | 10.2% |
| Image bytes | 85,573,632 | 85,573,632 | 0% |

SHA-256 hashes and writer reports matched for each layer across all
runs. A separate comparison decoded all 5,426 headers with both readers
and matched every header field. The benchmark excludes downloads, tar
decompression and the VM. It measures the work of creating new layers.
For whole-cluster idle results see [production defaults](production-footprint.md).

## ARM64 XZ layers

Set `VK8S_LAYER_COMPRESSION=xz-arm64` before starting the layer
service or running a standalone fill. Use it only when **every reader
of the store** has SquashFS XZ and the ARM64 BCJ filter in its kernel.
We tested the Alpine arm64 guest. The writer cannot detect the
kernel features of other machines sharing the store.

The host dynamically loads liblzma with the filter parser and ARM64
encoder. On macOS it checks Homebrew under /opt/homebrew and
/usr/local. On Linux it looks for liblzma.so.5. If the library or
filter is unavailable, the writer uses the ordinary Zstd or LZ4
path. Inspect `unsquashfs -s` on a newly filled image to confirm
which compressor was selected. Each 128 KiB block uses a separate XZ
stream with the ARM64 filter, LZMA2 preset 1, a 128 KiB dictionary
and CRC32. Blocks that do not shrink remain raw.

The setting affects only new shared images. A running service keeps
its environment. Unsetting the variable for a new service leaves
existing XZ images in place until normal garbage collection. Use a
separate home when testing with kernels that lack the decoder.

### ARM64 XZ measurements, 2026-12-13

We alternated four pairs of offline writes with the native
`tests/layer_image.bend` executable, clang -O1,
liblzma 5.8.5 and 28 system layer tars. Times are medians for the
whole set, excluding downloads and decompression. CPU covers the
child writer processes. Elapsed time sums the individual writes.

| Mode | Image bytes | Writer CPU | Elapsed |
| --- | ---: | ---: | ---: |
| Default, Zstd 4 | 85,573,632 | 1.399 s | 1.085 s |
| xz-arm64 | 67,395,584 | 5.950 s | 5.642 s |

Every offline image matched the corresponding live image byte for
byte in all four pairs. We compared the SHA-256 of each decoded
`unsquashfs -pf` stream with the previous Zstd store. Contents and
metadata matched for all 28 layers in both modes. We also built the
writer with missing library paths to exercise automatic fallback.

The 21.2% reduction in layer bytes comes with more than four times
the writer CPU. This exceeds the cold-fill budget in docs/GOAL.md
section 11. Keep the default for routine pulls. See the
[live VM comparison](footprint-2026-12-11.md#arm64-xz-shared-layers-2026-12-13)
for the effect on allocated disk and startup time.

## Dense compression for new layers

Set `VK8S_LAYER_COMPRESSION=dense` in the environment of the process
that writes the images, for example when starting `vk8s layers serve`
or running `vk8s layers fill IMAGE`. A running service keeps its own
environment. The setting affects new fills only. Existing layers stay
readable and are reused. It leaves the base and role disks unchanged.

In this earlier trial, the writer used Zstd level 15 for `dense` and
level 4 by default, both with 128 KiB blocks. Without libzstd both
modes use built-in LZ4.

Four paired runs on macOS arm64 alternated which mode went first.
Each run used a native `tests/layer_image.bend` writer built with
`clang -O1` and the same 28 unpacked system layer
tars from the v1.36.6 bundle. Times are medians for writing all 28
images sequentially. They exclude downloads and tar decompression.

| Mode | Image bytes | Writer CPU | Elapsed |
| --- | ---: | ---: | ---: |
| Default | 85,573,632 | 1.397 s | 1.124 s |
| Dense | 75,767,808 | 14.042 s | 13.778 s |

The 9.35 MiB saving costs about ten times the writer CPU, well over
the cold-fill budget in docs/GOAL.md section 11. Keep the default
for routine pulls. The dense option suits a long-lived store where
initial fill time matters less than disk space. These offline results
do not measure whole-cluster disk allocation, idle CPU or memory.

In a separate verification, every default image matched the cached
level 4 image byte for byte. All 28 dense images matched the SHA-256
of the corresponding decoded `unsquashfs -pf` stream, including
metadata. `tests/layer_duplicates.py` checks mode selection, unknown
values, decoding and the forced LZ4 path without a VM.

## Inode table memory, 2026-12-13

The writer now uses the stored block sizes as it emits each regular
file inode. Previously it built raw block lists and replaced them in
a second pass over the table. Files with shared data still look up
the same list by data offset. Only hard link targets need a second
index entry under their host path. Only directories need parent,
listing, subdirectory count and listing size lookups.

We compared b68fb02 and this change on macOS arm64 with the same
native `tests/layer_image.bend` writer, Clang -O1 and
Zstd level 4. Trials alternated execution order. Each system sample
summed process CPU over 28 separate writer invocations and kept the
largest peak RSS. The other input had 8,000 directories, each with
an empty file, a 100-byte file and a symbolic link. Values are
medians across pairs. Every pair produced byte-identical images.

| Input | Pairs | CPU before → after (s) | Peak RSS before → after (MiB) | Output bytes |
| --- | ---: | ---: | ---: | ---: |
| 28 distinct Kubernetes v1.36.6 system layers | 8 | 1.405 → 1.383 | 18.68 → 16.91 | 85,573,632 |
| 32,000 entries | 5 | 2.371 → 2.350 | 112.77 → 98.56 | 1,609,728 |

The memory reduction applies during image creation. These runs
exclude network transfers, tar decompression and the VM. They show
small CPU differences and no change in disk use. Running a separate
parallel pair of map lookups for each directory raised median CPU
time to 4.757 seconds on the larger entry count. The writer keeps
those short operations together.

The offline checks in `tests/layer_duplicates.py` unpack a file with
two hard links, one sorted before its target and one in a different
directory. They verify inode identity and link counts with the
default codec and the LZ4 fallback. A separate comparison with
extended attributes, hard links and file lengths on both sides of
128 KiB boundaries matched the old writer byte for byte for both
codecs.

## Zstd level 4 for new layers, 2026-12-13

Level 4 saved 1,519,616 bytes across the 28 system layers on macOS
arm64. The host writes the same SquashFS format. Existing images stay
in place and hosts without libzstd still use LZ4.

Three sequential cold boots used separate homes, Kubernetes v1.36.6,
two vCPUs, 2048 MiB, GOMAXPROCS=1 and the same Zstd guest disks.
The level 3 host was the a8d6ecc build. Levels 4 and 6 used cfae90e
with the compression change. Both newer builds also include the
942aeae metadata optimization. All three used local bend-vmm 61be8f9.
Each trial started with an empty store.

| Level | Layer service CPU (s) | Layer directory (KiB) | CoreDNS ready (s) | Test pod completed (s) |
| --- | ---: | ---: | ---: | ---: |
| 3 | 1.97 | 85,164 | 34 | 40 |
| 4 | 2.03 | 83,680 | 32 | 37 |
| 6 | 2.84 | 80,948 | 34 | 40 |

CPU is cumulative process time through rollout and the readiness
probe, covering all 28 layers. Times run from create to rollout and
to a fresh pod completing IPv4 and DNS checks, at one-second resolution.
All 28 decoded pseudo-file SHA-256 hashes matched across all three
stores, including metadata and contents. These single runs showed
3% higher layer service CPU for level 4. Level 6 cost 44% more, above
the 10% budget in docs/GOAL.md section 11.

A separate native writer comparison varied only the level. Four pairs
alternated which level ran first using the same verified layer tars.
Median process CPU across all 28 files rose from 1.358 to 1.410 seconds
for creation and from 0.315 to 0.327 seconds for single-worker
`unsquashfs -pf` reads. The earlier [128 KiB block experiment](footprint-2026-12-11.md#shared-layer-compression)
measured a larger peak libzstd context, from 910,360 to 1,565,720 bytes.
The workspace is released after each file. No steady-state VM memory
or CPU improvement was measured in this trial.

## Zero blocks and zstd workspace reuse, 2026-12-12

The zstd writer stores the first block of each nonempty file so that
the offset used by `Sqfs.z.lookup` remains unique except for shared data.
For each subsequent all-zero block, including a partial tail, it emits
a zero block word and skips compression and the write. Multi-block files
reuse one zstd workspace on their IO worker. Each block remains an
independent frame. Missing context functions or a failed allocation
fall back to the original single-call compressor.

Six alternating runs per implementation compared the C worker with
762a670 on macOS arm64. Each input was 8 MiB plus 777 bytes in 65
blocks. The test read the file and copied output into memory. The table
counts data payload only, excluding metadata, filesystem allocation and
sync. Times are median process CPU per file.

| Input | Previous bytes | New bytes | Previous ms | New ms |
| --- | ---: | ---: | ---: | ---: |
| All zero | 1,427 | 22 | 0.858 | 0.594 |
| Start of kubelet v1.36.6 | 3,497,337 | 3,497,337 | 10.182 | 10.227 |

The sparse case avoided 64 writes. The kubelet sample showed no clear
CPU change. No whole-cluster reduction follows from these numbers.
`tests/layer_duplicates.py` checks the inode table offset and reads
the files back with unsquashfs. It passed under AddressSanitizer using
the cached generated test C with the updated native effect. A fresh
Bend compile exceeded the local memory guard.

## Identical file data in a layer, 2026-12-12

The writer can point separate regular-file inodes at one set of
compressed data blocks. The names, permissions, timestamps, attributes
and link counts still come from each tar entry. The layer's recorded
logical size and inode count stay unchanged. Old images remain readable.

A per-layer index has 257 slots keyed by file length modulo 257. It
keeps one candidate per slot, only for files of at least 32 KiB.
A slot hit with a different length is a miss. For equal lengths the
native worker compares both ranges in the immutable input tar. Two
32 KiB buffers keep the comparison off the Bend heap. Only a complete
byte match reuses blocks. A short read, failed comparison or different
byte takes the usual copy path. This bounds the number of comparisons
to one per file, including for a tar full of equal-sized files.

For a real arm64 example, the kube-proxy v1.36.6 layer with digest
`sha256:bb3c11070dc9944f9bd3288eae188ced5844db1cd99261eecd08de838a7ff9af`
contains libraries under both lib and usr/lib. Its zstd image fell
from 11,816 to 10,324 KiB (12.6%). Both writers reported 34,408,639
logical bytes and 1,785 inodes. The 34,535,112-byte pseudo-file exports
from `unsquashfs -pf` matched byte for byte, including case-sensitive
paths that cannot coexist on the test Mac's default filesystem.

Six alternating runs per build on macOS arm64 compared fa757c3 with
the new writer, starting with the local tar. Median CPU rose from
377 to 384 ms, median elapsed time was 234 ms for both and median
peak RSS rose from 18,000 to 18,072 KiB. These numbers include image
creation and sync. They exclude pulling, decompression and guest boot.

Run `python3 tests/layer_duplicates.py PATH_TO_LAYER_IMAGE` with the
native tests/layer_image.bend binary. This exercises the default and
forced LZ4 paths without mounting anything. The test also runs in
tests/layers_sqfs.sh.

## Native zstd writer, 2026-12-12

The first zstd writer used level 1 for new layers when libzstd was
available on the host. The released Zip.blocks supports only LZ4.
LayerFs.compressed_blocks in host/layers/effs/layer_fs.c calls the native
compressor directly on file ranges. This keeps 128 KiB blocks off the
Bend heap, with one result word per block. The source tar offset is
64-bit. A short read fails the fill. If a frame does not fit in the
space of the input or does not shrink it, the writer stores that block
raw. Each image keeps one codec and its own super block. Existing layer
files stay in place.

On macOS arm64, a 216,279,552-byte tar of kubelet, kube-scheduler,
containerd and kube-controller-manager produced 95,145,984 bytes with
LZ4 and 68,771,840 with zstd. The extracted binaries matched the inputs.
Eight runs per compressor alternated which ran first and used the same
native tests/layer_image.bend binary. Each run opened the cached tar
and wrote a new image including fsync. Median process CPU rose from
0.2954 to 0.2979 seconds and elapsed time from 0.303 to 0.324 seconds.
These are writer measurements on one machine, excluding fetch and
decompression of registry blobs.

A VM seeded with 14 LZ4 system layers filled 14 more with zstd. All
system pods ran and a lookup via CoreDNS returned 10.96.0.1 for
kubernetes.default.svc.cluster.local. The guest kernel loop-mounted
both versions of the mixed fixture from tests/layers_sqfs.sh. Hashes
matched for random, repetitive and one-byte data. A separate local
build pointed both macOS library paths at absent files and produced
the same image as the forced LZ4 path. A tar cut at byte 150000 of
that fixture failed with EIO on both paths.

The Linux test writer cross-compiled for amd64 and arm64. In an arm64
guest, a chroot with the guest glibc and libzstd produced a zstd image.
With only glibc and its runtime dependencies, the LZ4 fallback matched
the forced macOS LZ4 output byte for byte. Both images yielded the
fixture's 300,000 bytes of random data. The full Linux overlay suite
was not run here.

## Original experiments, 2026-11-24

Status: measured 2026-11-24 on the Mac (branch feat/layer-disk). Part A
answers docs/GOAL.md section 11, "Compressed layer images, if measured
better"; the product does not change. Part B changes the product: the
image cache no longer keeps a layer's compressed blob for 72 h beside
the layer in the shared layer store.

Where the disk went, one cluster, one nginx pod (private store, vk8s at
ca3ed75):

| | MiB |
|---|---|
| image cache store (`~/.vk8s/cache/store`), compressed blobs | 151 |
| layer store (`~/.vk8s/layers`), uncompressed squashfs images | 445 |

The five images (coredns, flannel, flannel-cni-plugin, kube-proxy,
nginx) are on the host twice, and the bigger copy is uncompressed.

## A. Compressed layer images

### What exists

- The writer (src/layers/sqfs.bend, host/layers/image.bend) stores
  everything raw on purpose (docs/ref/layers-sqfs.md): the super block
  names zlib (id 1) because squashfs wants a valid id, data blocks
  carry the raw bit (1 << 24) and metadata blocks 1 << 15, so the
  writer needs no compressor. File data never becomes a Bend list: it
  goes from the tar to the image in C (LayerFs.copy_at,
  host/layers/effs/layer_fs.c).
- The guest reads every squashfs compressor already. squashfs.ko of the
  Alpine linux-virt 6.18.64 kernel in the initramfs has zlib, lzo, lz4,
  xz and zstd built in and depends on no other module (`depends=` is
  empty; the assets disks are zstd squashfs and mount from the
  initramfs). Nothing changes in the guest for any of them.
- No compressor exists as a Bend effect. Base has none.
  bend-kube-runtime 0.11.0.0 has decompression only: `Unz` (gzip through
  zlib, zstd through libzstd, both opened with dlopen) and the pure-Bend
  `Gz.inflate`. bend-vmm (0x002839320e5a033b05bcedb51711713f) has
  inflate only (gzip kernels, qcow2 clusters). This repository's own C
  (layer_fs.c) copies bytes and compresses nothing.

### What it would take

Under the owner's rule (pure Bend: no new C file or function here, no
shelling out to mksquashfs), compressed blocks need one new effect, in
bend-kube-runtime beside `Unz`, which already loads the two libraries:

    Zip.blocks(kind, level, src: File, off_hi, off_lo, len_hi, len_lo,
               block: U32, dst: File, at_hi, at_lo)
      -> IO(File & (File & Result<U32 & String, List<U32>>))

It reads len bytes of src from off in blocks of `block` bytes,
compresses each block on its own (kind: zstd, zlib or lz4, as the
squashfs ids), writes it at dst's next offset from `at` (a block that
does not shrink is written raw), and answers one word a block: its
stored length, with bit 24 set when raw. That is squashfs's block list
entry, so the pure side is small: src/layers/sqfs.bend takes each
file's block words and stored length from the effect instead of
Sqfs.blist and the file size, the super block names the compressor and
drops the NOD flag, and metadata stays raw (compressing it too saves
0.3%: zstd3 against zstd3-data below). New defs and laws beside the
existing ones; no existing law changes.

Two limits of that effect:

- libzstd is not a macOS system library. `Unz` finds it only where
  Homebrew puts it. A Mac without it has zlib (and Apple's
  libcompression: lz4, zlib, lzfse; no zstd). Linux distributions ship
  libzstd.so.1. So zstd images need a fallback (raw blocks when the
  library is missing; the format allows it block by block) or zlib,
  which costs 8 times the CPU (gzip1 below).
- A compressor written in Bend is not an option at this size. Pure-Bend
  SHA-256 ran at 45 KB/s on this Mac (2026-11-24) and the pure-Bend
  gzip decoder at about 5 MB/s; the file data would also have to become
  Bend lists first. The five images are 441 MiB of file data: at
  5 MB/s that is 90 s of CPU against the 0.5 s the oracle's compressor
  needs, and against a whole fill of nginx that takes 0.94 s of CPU
  today.

So today this item is blocked on a compression effect.

### What it would buy: the oracle

squashfs-tools 4.7.5 (`sqfstar`, one image file per layer from the
layer's tar on stdin, nothing unpacked on the host) wrote each layer of
the five images with the writer's geometry (128 KiB blocks, no
fragments) and one compressor, single-threaded (`-processors 1`). Size
is the sum of the image's layer images; CPU is user + system seconds of
sqfstar alone.

Size, MiB:

| image | registry blobs (gzip) | raw (today) | lz4 | zstd 1 | zstd 3 | zstd 3, data only | gzip 1 | gzip 6 | zstd 15 |
|---|---|---|---|---|---|---|---|---|---|
| coredns (13 layers) | 19.8 | 67.7 | 28.7 | 20.9 | 20.0 | 20.1 | 22.2 | 19.9 | 17.2 |
| nginx (7) | 65.6 | 188.3 | 91.7 | 72.5 | 69.6 | 69.8 | 69.7 | 65.4 | 59.7 |
| flannel-cni-plugin (2) | 5.1 | 11.1 | 6.8 | 5.5 | 5.3 | 5.3 | 5.3 | 5.0 | 4.6 |
| flannel (10) | 32.9 | 99.0 | 44.2 | 34.5 | 33.3 | 33.3 | 34.9 | 32.3 | 29.1 |
| kube-proxy (3) | 25.2 | 74.9 | 33.6 | 25.3 | 24.3 | 24.3 | 25.9 | 23.7 | 21.0 |
| all five | 148.6 | 440.9 | 205.0 | 158.7 | 152.5 | 152.8 | 157.9 | 146.3 | 131.7 |
| against raw | | | -54% | -64% | -65% | -65% | -64% | -67% | -70% |

Host CPU to write them, seconds:

| image | raw | lz4 | zstd 1 | zstd 3 | zstd 3, data only | gzip 1 | gzip 6 | zstd 15 |
|---|---|---|---|---|---|---|---|---|
| coredns | 0.09 | 0.15 | 0.17 | 0.18 | 0.18 | 0.48 | 1.24 | 4.13 |
| nginx | 0.20 | 0.29 | 0.35 | 0.42 | 0.42 | 1.36 | 3.58 | 8.32 |
| flannel-cni-plugin | 0.01 | 0.02 | 0.03 | 0.03 | 0.03 | 0.10 | 0.27 | 0.57 |
| flannel | 0.09 | 0.16 | 0.18 | 0.20 | 0.20 | 0.66 | 1.70 | 4.78 |
| kube-proxy | 0.07 | 0.12 | 0.14 | 0.17 | 0.17 | 0.54 | 1.50 | 4.01 |
| all five | 0.46 | 0.74 | 0.87 | 1.00 | 1.00 | 3.14 | 8.29 | 21.81 |

(kube-router is not an image here: it runs from the node set.) A zstd
image is the size of the registry's gzip blob.

Host CPU per fill. The Bend filler's own cost for nginx, three runs
each:

- `vk8s layers fill` with the blobs already in the cache's store
  (linked, no fetch): 0.94, 0.94, 0.95 s of CPU (0.78 s wall).
- a cold pull in a cluster (`vk8s cache serve` fetching, `vk8s layers
  serve` filling): 0.27 s + 1.18 s = 1.45 s of CPU.

The compressor's cost is the oracle's difference from raw for nginx,
which already counts the bytes it no longer writes:

| | added CPU | against 0.94 s (cache warm) | against 1.45 s (cold) |
|---|---|---|---|
| lz4 | 0.09 s | +10% | +6% |
| zstd 1 | 0.15 s | +16% | +10% |
| zstd 3 | 0.22 s | +23% | +15% |
| gzip 1 (zlib) | 1.16 s | +123% | +80% |

### The guest: time to a running pod and read cost

One 1-node VM cluster (2 vCPUs, 2 GiB), vk8s at ca3ed75, bend-vmm pin
0x002839320e5a033b05bcedb51711713f, the layer store on. The two big
nginx layers (188 of the image's 188.3 MiB) were replaced in a private
store by the oracle's images; the five small layers (one or two files
each) stayed. For each run the nginx pod and image were removed from
the node, the two layer images unmounted, the files swapped on the
host, the guest's page cache dropped; then the pod was started and
timed from `kubectl run` to Ready, and after that every file of its
root file system was read once (`find / -xdev -type f | xargs cat`,
200 MB). Guest CPU is /proc/stat's busy time; VMM CPU is the host CPU
of the node's `vk8s vmm` process (vCPUs and the 9p server). Three
runs each, in turn; the median:

| layer images | on disk, MiB | pod Ready, ms | VMM CPU to Ready, s | read all, ms | guest CPU, s | VMM CPU, s |
|---|---|---|---|---|---|---|
| raw, written by vk8s (today) | 188.9 | 1293 | 1.11 | 5151 | 3.52 | 9.16 |
| raw, written by sqfstar | 188.3 | 1121 | 0.98 | 4845 | 3.34 | 8.91 |
| lz4 | 91.7 | 1135 | 1.00 | 2668 | 1.89 | 4.67 |
| zstd 1 | 72.5 | 1058 | 0.89 | 2117 | 1.52 | 3.51 |
| zstd 3 | 69.6 | 1077 | 0.80 | 1907 | 1.45 | 3.16 |

All runs (variant, ms to Ready, read ms, VMM CPU of the read):
raw/vk8s 1314 4874 9.07, 1293 5270 9.73, 1258 5151 9.16; raw/sqfstar
1121 4845 8.91, 1055 4582 8.47, 1294 5176 9.47; lz4 1135 2929 4.99,
1179 2668 4.67, 1131 2337 4.50; zstd 1 1058 2261 4.28, 1197 2117 3.51,
1019 1973 3.31; zstd 3 1077 1722 2.94, 1085 4044 5.92 (an outlier),
1056 1907 3.16.

A compressed image is not slower in the guest: it is faster. A pod
start reads a few MiB and is the same within the spread (1.06-1.14 s
against 1.12-1.29 s). A full read is 1.8 to 2.5 times faster and takes
half to a third of the CPU, because the cost on this pin is the bytes
that cross the 9p share, not the decompression. bend-vmm's 9p read path
is being made faster separately; the gap will narrow with it, so the
read numbers belong to this pin (bend-vmm 0x2cb44898b57f05c48f38583063e077bf,
whose pin bump was pending when this was measured, already reads a
whole image about twice as fast on macOS, and a layer disk in place of
the share would read at a disk's speed). Once a raw read costs what a
disk read costs, a compressed image saves disk and host page cache but
no longer time: the decompression (about 0.2 s of guest CPU for nginx
at zstd's speed) is then a small cost, not a gain. Guest memory was
not measured.

### Decision under the GOAL's rule

The rule: zstd blocks "only when host CPU per fill and time to a
running pod stay within 10% while disk drops".

- Disk drops: 441 to 153-159 MiB for the five images (-64%, -65%).
- Time to a running pod stays within 10%: against today's images it
  is 12 to 18% lower, against sqfstar's raw ones between 6% lower and
  1% higher, which is the spread of the runs.
- Host CPU per fill does not stay within 10% for zstd: +16% (level 1)
  and +23% (level 3) on a fill from a warm cache, +10% and +15% on a
  cold one. lz4 does (+6 to +10%) and still halves the disk.

So by the rule as written, zstd blocks are not adopted: the filler's
CPU per fill rises by more than 10%. And nothing can be adopted yet:
there is no compression effect, and a Bend compressor is 100 times too
slow.

What the numbers say beyond the rule, for the owner's call: the CPU the
rule guards is small and paid once per layer per host (0.15 s for
nginx at zstd 1), and each cold full read of that image in a node
costs 5.4 s less VMM CPU with it. Counted over the whole cold pull
(cache 0.27 s, filler 1.18 s, the node's VMM about 1 s to Ready)
zstd 1 adds about 6%. The order of work, if this is wanted: (1) `Zip.blocks` in
bend-kube-runtime (the owner's call, a BendHub publish); (2) the v2
writer and its laws here; (3) the same three measurements with the
real writer on the then-current bend-vmm pin, lz4 and zstd 1 side by
side, since lz4 meets the rule as written.

### What was built (2026-11-25)

The user chose lz4 through a small C routine. bend-kube-runtime
0.12.0.0 has it (`Zip.blocks`, LZ4's block format in portable C, no
library) and the filler uses it (Sqfs.image_z, host/layers/image.bend).
Measured with the real filler, raw build against lz4 build, on the Mac:

| | raw | lz4 |
|---|---|---|
| layer store, one node and nginx (36 images) | 450 MiB | 211 MiB |
| nginx's 7 layers | 189 MiB | 93 MiB |
| host CPU, `vk8s layers fill` of nginx, blobs local (3 runs) | 1.00, 0.97, 1.00 s | 1.22, 1.15, 1.14 s |
| first nginx pod, fill and start (median of 4) | 1930 ms | 1935 ms |
| repeat nginx pod (median of 8) | 640 ms | 650 ms |
| pod's root read cold, 200 MB (median of 12) | 1824 ms | 1102 ms |

The fill's CPU is +15%, not the +10% the oracle suggested: the routine
compresses nginx's 202 MB in 0.19 s (1.0 GB/s) where liblz4 takes
0.13 s, and sqfstar's difference from raw had hidden part of the cost.
Everything else is within 2% or better. See docs/STATUS.md.

## B. Do not keep an image twice

### Who reads a cache blob after a fill

Nobody on a node that uses the layer store. Measured with the cache's
sidecars, which record every hit (the cache logs fills, not hits): a
cluster was created, nginx started, the cluster deleted, and a second
cluster created against the warm cache and the warm layer store, nginx
started again (1.26 s). Of the cache's 50 sidecars:

- 15 moved: the index, the manifest and the config of each of the five
  images (673 to 10248 bytes each, 50 KiB together);
- 35 did not: every layer blob (32 bytes to 40.8 MB, 148.6 MiB
  together).

The filler answered 35 asks with "present" and fetched nothing; the
cache fetched nothing. containerd resolves the image through the cache
(index, manifest, config), asks the snapshotter for each layer, and
fetches no blob for a layer the snapshotter says is there.

After a fill a layer blob in the cache is read only by:

1. a node that does not use the layer store (a container or native
   node, a VM node with `VK8S_LAYERS=0`) pulling the same image;
2. a store node whose ask the filler refused (the node then unpacks the
   layer itself, from the blob);
3. a later fill of the same layer after `vk8s layers gc` removed it
   (72 h unused and held by no node).

What the filler copies: nothing since 81c5031 when the cache's store
holds the blob (a hard link at `~/.vk8s/oci`, removed again by an
automatic fill once the layer is published). On a cold pull it streams
the blob from the cache into `~/.vk8s/oci/tmp` while the cache fetches
it, and removes that copy after publishing. Either way `~/.vk8s/oci`
is empty afterwards; the copy that stayed for 72 h was the cache's own.

### The policy

When an automatic fill publishes a layer, it lapses the cache's copy of
that layer's blob: the sidecar's last use is set back to now - 72 h +
10 min (Store.lapse), and nothing else changes.

- The cache's expiry rule is untouched (Store.expired, 72 h since the
  last use), so its hourly sweep removes the blob at the first sweep
  10 minutes later.
- A hit serves an object whatever its age and records its use
  (Store.hit, unchanged). So a node that asks for the blob within the
  grace gets it from the cache and keeps it there for the full 72 h:
  "no node without the store asked for it lately" needs no new record.
- After the sweep the blob is fetched from the registry again when
  someone asks, by the same single-flight fill and digest check as any
  blob that expired. A container or native node pulling later gets it
  from the cache or through it.
- The blob file is never touched by the filler, so a request being
  served, or the filler's own link, is not cut.
- Only published layers: a refused layer's blob (case 2) keeps its
  72 h, and so does every index, manifest and config.
- `vk8s cache prune`, `vk8s layers gc`, the single-flight fill and the
  digest checks run the same code as before. `vk8s layers fill` (by
  hand) lapses nothing, as it keeps its own blob too.

Code: src/oci/store.bend `Store.lapse.grace`, `Store.lapse.at`,
`Store.lapse`, `Store.lapse.sidecar`; host/layers/fill.bend
`Lf.blob.lapse` (called from `Lf.layer.v2.end`, beside `Lf.blob.drop`,
when `Fill.blob.drop.v2` says so). Laws, proposed at the end of
laws/oci_store.bend and proven in proofs/oci_store.bend:
`oci_store.lapse.grace_10min`, `.lapse`, `.lapse.kept_through_grace`,
`.lapse.expires_after_grace`, `.lapse.hit_keeps_72h`,
`.lapse.hit_then_72h`, `.lapse.never_later`, `.lapse.early_clock`,
`.lapse.sidecar`, `.lapse.sidecar_unreadable`, `.lapse.sweep`.
tests/layers_serve.sh checks it end to end on Linux: the blob's
sidecar is lapsed and the manifest's and config's are not, the blob is
still whole, a node that asks gets it with no registry request, and
that use renews it.

### Measured

On the Mac, a private store, one 1-node cluster, the system images and
one nginx pod, everything cold at the start:

| | cache store | layer store | `~/.vk8s/oci` | sum |
|---|---|---|---|---|
| before (ca3ed75), after the pod runs | 151.0 MiB, 100 files | 445.4 MiB | 0 | 596 MiB |
| before, 72 h after the last pull (by the expiry rule, not measured) | 0 | 445.4 MiB | 0 | 445 MiB |
| after, when the pod runs | 151.7 MiB, 100 files | 445.4 MiB | 0 | 597 MiB |
| after, at the cache's first sweep past 10 min | 0.14 MiB, 30 files | 445.4 MiB | 0 | 446 MiB |

- The filler published 35 layers and lapsed 35 sidecars (155,829,013
  bytes of blobs); the 15 indexes, manifests and configs (49,724
  bytes) were not lapsed. `vk8s cache status` went from 148.6 MiB to
  47 KiB. (The sweep was brought on by restarting the cache 10.5
  minutes after the pull, since a cache sweeps when it starts; left
  alone it runs every hour.)
- A pull after the sweep on the store node (nginx removed from the
  node first): Ready in 1.09 s, the cache fetched nothing.
- A node without the layer store after the sweep (a new cluster with
  `VK8S_LAYERS=0`): every pod ran, nginx Ready in 6.2 s; the cache
  fetched the 35 layer blobs from the registries again, and none of
  them was lapsed, so they stay for that node's 72 h (cache store
  151.1 MiB again).

Host file operations per layer fill (docs/ref/layers-sqfs.md counts
about 12): two more for a published layer whose blob the cache holds,
the lapsed sidecar written as a tmp file and renamed over the cache's.
The blob's two removals (blob and sidecar) happen at the sweep after
10 minutes instead of the one after 72 h; their number is the same.

### Mirror refreshes, 2026-12-12

The mirror now schedules an earlier sweep after a fill, allowing one
minute for publishing plus the ten-minute grace. A client hit still
renews the blob's full lifetime.

When a manifest is fetched again, the mirror checks for a locally
cached config of at most 64 KiB. If its SHA-256 matches and its diffIDs
match the layer count, the mirror can derive each chain ID. It probes
up to five corresponding SquashFS paths and skips speculative requests
for nonempty images. For example, a two-layer image whose base remains
in the store needs only the new top layer prefetched. No extra metadata
is stored. Actual GET requests still work independently of these hints,
including after layer GC or when the snapshotter cannot mount an image.

Keeping just the five largest descriptors during selection bounds
the sorted list even for long manifests. Ties keep manifest order.
The new laws in `laws/layers_pull.bend` are proposed.

### New config with shared layers, 2026-12-13

For a manifest with up to 64 layers and a config advertised at up
to 64 KiB, the standard mirror now starts or joins the config fetch
before choosing which layer blobs to prefetch. The mirror keeps one
plan per active config fill, retaining the repository, layer digests
and sizes. When the fill ends, a separate task checks the stored
config and runs the same shared-image probes as for a cache hit.
A failed fill or invalid config falls back to the usual five largest
layers. This adds no persistent index or polling timer.

Real GETs proceed independently. A cold pull may start speculative
layer downloads later by the duration of a config fetch. Custom store
layouts, larger manifests or configs and a second plan for a busy
config use the immediate lookup path. Those paths can still download
a redundant blob and keep it for 72 hours.

In the local TLS registry test, a new manifest referenced an 8 MiB
base with a nonempty file at its published image path and an 11-byte
top layer without one. Before an explicit GET, the 352f05c mirror
requested and cached both blobs. The updated mirror requested only
the top layer in three runs. An explicit GET then returned the
complete base with the expected SHA-256. A separate missing config
still triggered layer prefetch. The fixture exercises the mirror's
file-presence hint with a placeholder at the image path. It measures
avoided registry payload and cache contents only. It supplies no
estimate of cold boot latency or total cluster savings.

### Left

- On a cold pull the blob is still written to the cache's store, linked
  or streamed by the filler, and removed later. Filling straight from
  the registry stream would write it nowhere, at the cost of the
  cache's single fetch shared with nodes that do not use the store.
- `vk8s cache status` does not say how much of the cache duplicates
  the layer store. With the lapse the duplicates leave by themselves;
  reporting them would need a record of which blob made which layer
  (the layer's record has the diffID and the chain ID, not the blob's
  digest).
- A store filled before this change keeps its blobs until 72 h after
  their last use (`vk8s cache prune` frees them now).
- Seen while measuring, not changed: the guest snapshotter never
  unmounts a layer image (a removed image's layers stay loop-mounted
  until the VM stops), and it takes an existing `/mnt/layers/<hex>`
  directory for a mounted layer without checking that it is a mount
  point.
- With both parts, the same five images would take about 153-159 MiB
  on the host (zstd layer images, no blobs) instead of 596.
