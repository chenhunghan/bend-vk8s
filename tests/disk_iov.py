#!/usr/bin/env python3
"""Exercise the VMM file and disk transfer helpers without a VM."""
# Adapted from bend-vmm scripts/disk-iov-test.py at 116e5f6 and 4c07f9d.
# Copyright (c) 2026 Hung-Han (Henry) Chen, MIT (scripts/patches/bend-vmm.LICENSE).
import os
import runpy
from pathlib import Path
import subprocess
import tempfile

source = runpy.run_path(str(Path(__file__).with_name("pinned_vmm.py")))["source"]
start = source.index("// Join only consecutive pieces")
helpers = source[start:source.index("// A pack's files", start)]
pack = source[source.index("// A pack's files", start):source.index("// Hvf.disk_copy(disk", start)]
layer = (Path(__file__).resolve().parents[1] / "host/layers/effs/layer_fs.c").read_text()
create = (layer[layer.index("static __attribute__((unused)) int lfs_create("):layer.index("// LayerFs.read\n")] +
          layer[layer.index("static void lfs_create_call("):layer.index("static Term lfs_create_pack(")])
disk = source[source.index("// Shared read-only source for disk"):source.index("// Disk images by layout")]
sync = (layer[layer.index("static __attribute__((unused)) u32 lfs_sync("):layer.index("// Writes all n bytes:")] +
        layer[layer.index("static void lfs_sync_file_call("):layer.index("static Term lfs_sync_file_pack(")])
prelude = r"""
#define _GNU_SOURCE
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <unistd.h>

#ifdef MOCK_CACHE
static int reads, advice, failure;
static ssize_t hinted(int fd, const struct iovec* v, int n, off_t off, int flags) {
  assert(flags == 0x80);
  reads++;
  if (failure) { errno = failure; return -1; }
  return preadv(fd, v, n, off);
}
#define HVF_PREADV2 hinted
#endif

// Exercise the macOS write tracking on either build host.
#ifndef __APPLE__
#define SIMULATED_APPLE
#define __APPLE__ 1
#endif
typedef uint64_t u64, Term;
typedef uint32_t u32;
typedef int Env;
typedef struct { void* data; } IoWork;
#define HVF_MAX_IOVS 1024
#define HVF_MAX_DISKS 1
#define HVF_ERR UINT32_MAX
#define CID_Con 0
static int fd0, hvf_ndisks = 1, hvf_disks_direct[1];
static struct { u32 moved[1], err[1]; } hvf_dshort;
static u64 cap = UINT64_MAX;
static u64 hvf_short_cap(void) { return cap; }
static int hvf_disk(Term d) { return d ? -1 : fd0; }
static u64 hvf_u64(Term hi, Term lo) { return hi << 32 | lo; }

enum { block = 4096, pages = 32, size = pages * block };
static uint8_t ram[size], data[size], marks[size];
static int calls;
#ifdef SEEK_DATA
static int seek_calls, seek_error;
static off_t seek_data(int fd, off_t off, int kind) {
  assert(kind == SEEK_DATA);
  seek_calls++;
  if (seek_error) { errno = seek_error; return -1; }
  return lseek(fd, off, kind);
}
#define lseek seek_data
#endif
static void hvf_wrote(const uint8_t* p, u64 n) {
  assert(p >= ram && p + n <= ram + size);
  if (n) calls++;
  memset(marks + (p - ram), 1, n);
}
static char* io_cbuf(Env e, Term t, u64* nb, int cid) {
  (void)e; (void)t; (void)cid;
  *nb = pages;
  return NULL;
}
static int hvf_iovs(const char* b, u64 nb, uint8_t** addr, u64* len, int max) {
  (void)b;
  assert(nb <= (u64)max);
  for (int i = 0; i < (int)nb; i++) {
    addr[i] = ram + block * i;
    len[i] = block;
  }
  return (int)nb;
}
"""
pack_support = r"""
#ifdef SIMULATED_APPLE
#undef __APPLE__
#endif
typedef struct { char* path; int dst; u32 code; } LfsJob;
static char* io_cstr(Env e, Term t, u64* n) { *n = 5; return strdup("layer"); }
static Term hvf_words(Env e, uint32_t* words, u64 n) { return words[0]; }
#if defined(__APPLE__) && defined(F_NODIRECT)
static int hints, reject;
static int cache_hint(int fd, int cmd, int value) {
  hints++;
  if (reject == cmd) { errno = ENOTSUP; return -1; }
  return fcntl(fd, cmd, value);
}
#define fcntl cache_hint
#endif
"""
sync_support = r"""
#ifdef MOCK_CACHE
#ifndef POSIX_FADV_DONTNEED
#define POSIX_FADV_DONTNEED 4
#endif
#ifndef __linux__
#define __linux__ 1
#define SIMULATED_LINUX
#endif
static int advise(int fd, off_t offset, off_t len, int flag) {
  assert(fd >= 0 && !offset && !len && flag == POSIX_FADV_DONTNEED);
  advice++;
  return ENOTSUP;
}
#define posix_fadvise advise
#endif
"""
test = r"""
#ifdef SIMULATED_LINUX
#undef __linux__
#endif
static void check_layer(void) {
  LfsJob j = {.path = "layer"};
  IoWork w = {.data = &j};
  lfs_create_call(&w);
  assert(!j.code && j.dst >= 0);
  assert(pwrite(j.dst, data + 97, size - 97, 97) == size - 97);
  assert(pwrite(j.dst, data, 97, 0) == 97);
#ifdef MOCK_CACHE
  advice = reads = 0;
#endif
  lfs_sync_file_call(&w);
  assert(!j.code && !close(j.dst));
  j.dst = -1;
  lfs_sync_file_call(&w);
  assert(j.code == EBADF);
#ifdef MOCK_CACHE
  assert(advice == 1);
#endif
  Term args[] = {0, 1, 0, 5, 0};
  assert(!hvf_pack_open_run(0, args, NULL));
  args[3] = 0;
  for (int i = 0; i < 2; i++) {
    memset(ram, 0xaa, size);
    assert(hvf_pack_read_run(0, args, NULL) == size);
    assert(!memcmp(data, ram, size));
  }
#ifdef MOCK_CACHE
  assert(reads == (failure ? 1 : 2));
#endif
  assert(!hvf_pack_close_run(0, args, NULL));
  assert(!unlink("layer"));
}
static void reset(void) {
  memset(marks, 0, size);
  memset(ram, 0xaa, size);
  calls = 0;
}
static void check_prefix(size_t n) {
  for (size_t i = 0; i < size; i++) {
    assert(marks[i] == (i < n));
    assert(ram[i] == (i < n ? data[i] : 0xaa));
  }
}
static void check_sparse(void) {
  Term args[] = {0, 1, 0, 0, 0};
  fd0 = open("sparse", O_CREAT | O_EXCL | O_RDWR, 0600);
  assert(fd0 >= 0 && !ftruncate(fd0, size));
  memset(ram, 0, size);
  struct stat st;
  assert(!hvf_disk_copy_run(0, args, NULL));
  assert(!fstat(fd0, &st) && st.st_size == size);
  struct iovec pieces[] = {{ram, block}, {ram + block, size - block}};
#ifdef SEEK_DATA
  assert(seek_calls == 1);
  seek_error = EINVAL;
  assert(!hvf_disk_copy_run(0, args, NULL));
  assert(seek_calls == 2);
  // Model a filesystem reporting a hole through EOF.
  seek_error = ENXIO;
  assert(hvf_sparse_write(fd0, 0, pieces, 2, size));
  assert(!hvf_sparse_write(fd0, 0, pieces, 1, block));
  assert(!hvf_sparse_write(fd0, block, pieces, 2, size));
  seek_error = 0;
#endif
  // A nonzero byte inside a later piece, then zeros over existing data.
  ram[size - 7] = 3;
  assert(!hvf_sparse_write(fd0, 0, pieces, 2, size));
  assert(!hvf_disk_copy_run(0, args, NULL));
  uint8_t byte;
  assert(pread(fd0, &byte, 1, size - 7) == 1 && byte == 3);
  ram[size - 7] = 0;
  assert(!hvf_disk_copy_run(0, args, NULL));
  assert(pread(fd0, &byte, 1, size - 7) == 1 && !byte);

  // A write past EOF must extend the file, even for zeros. Preserve
  // short transfers and read-only errors on an otherwise empty file.
  args[3] = size;
  assert(!hvf_disk_copy_run(0, args, NULL));
  assert(!fstat(fd0, &st) && st.st_size == 2 * size);
  assert(!ftruncate(fd0, 0) && !ftruncate(fd0, 2 * size));
  cap = block;
  assert(hvf_disk_copy_run(0, args, NULL) == HVF_ERR);
  assert(hvf_dshort.moved[0] == block);
  cap = UINT64_MAX;
  assert(!close(fd0));
  fd0 = open("sparse", O_RDONLY);
  args[3] = 0;
  assert(fd0 >= 0 && hvf_disk_copy_run(0, args, NULL) == HVF_ERR);
  assert(hvf_dshort.err[0] == EBADF);
  assert(!close(fd0) && !unlink("sparse"));
  puts("PASS zero writes, data replacement, EOF, unsupported seek and read-only disks");
}
int main(void) {
  check_sparse();
  fd0 = open("image", O_CREAT | O_EXCL | O_RDWR, 0600);
  assert(fd0 >= 0);
  for (size_t i = 0; i < size; i++) data[i] = i % 251;
  assert(write(fd0, data, size) == size);
  Term args[5] = {0};
  reset();
  assert(hvf_disk_copy_run(0, args, NULL) == 0);
  check_prefix(size);
  assert(calls == 1);

  reset();
  cap = block + 5;
  assert(hvf_disk_copy_run(0, args, NULL) == HVF_ERR);
  assert(hvf_dshort.moved[0] == cap && !hvf_dshort.err[0]);
  check_prefix(cap);
  reset();
  cap = 0;
  assert(hvf_disk_copy_run(0, args, NULL) == HVF_ERR);
  assert(hvf_dshort.err[0] == EINTR && !hvf_dshort.moved[0]);
  check_prefix(0);
  cap = UINT64_MAX;
  args[3] = size;
  assert(hvf_disk_copy_run(0, args, NULL) == HVF_ERR);
  check_prefix(0);
  args[3] = 0;

  // Out of order, adjacent, empty, overlapping and repeated segments.
  uint8_t* p[] = {ram + 8, ram, ram + 4, ram + 4, ram + 1, ram + 8};
  u64 len[] = {4, 4, 0, 4, 2, 4};
  assert(hvf_iov_io(fd0, 0, 0, p, len, 6, 0, NULL) == 18);
  const uint8_t result[] = {4, 12, 13, 7, 8, 9, 10, 11, 14, 15, 16, 17};
  assert(!memcmp(ram, result, sizeof result));
  reset();
  assert(hvf_iov_io(-1, 0, 0, p, len, 6, 0, NULL) == -1);
  check_prefix(0);
  assert(hvf_iov_io(fd0, 0, size - 5, p, len, 6, 0, NULL) == 5);
  for (int i = 0; i < size; i++) assert(marks[i] == (!i || (i >= 8 && i < 12)));
  reset();
  assert(hvf_iov_io(fd0, 0, size, p, len, 6, 1, NULL) == 0);
  for (int i = 0; i < size; i++) {
    assert(marks[i] == (i < 12));
    assert(ram[i] == (i < 12 ? 0 : 0xaa));
  }

  reset();
  memcpy(ram, data, size);
  assert(hvf_iov_io(fd0, 1, 0, p, len, 6, 0, NULL) == 18);
  uint8_t saved[18];
  assert(pread(fd0, saved, 18, 0) == 18);
  const uint8_t expect[] = {8,9,10,11,0,1,2,3,4,5,6,7,1,2,8,9,10,11};
  assert(!memcmp(saved, expect, sizeof expect));
  args[1] = 1;
  assert(hvf_disk_copy_run(0, args, NULL) == 0);
  assert(!calls);
  assert(!close(fd0) && !unlink("image"));
#ifdef MOCK_CACHE
  assert(!reads);
  int errors[] = {EINVAL, EOPNOTSUPP, ENOSYS, EPERM};
  for (size_t i = 0; i < sizeof errors / sizeof *errors; i++) {
    failure = errors[i];
    check_layer();
  }
  failure = 0;
  puts("PASS Linux layer cache hints, sync failure and per-open fallback");
#endif
  check_layer();
#if defined(__APPLE__) && defined(F_NODIRECT)
  assert(hints >= 2);
  reject = F_NOCACHE;
  hints = 0;
  check_layer();
  assert(hints == 2);
  reject = F_NODIRECT;
  check_layer();
#endif
  puts("PASS unaligned layer writes and pack reads");
  puts("PASS disk and file IO, short transfers, EOF, ordering and RAM marks");
}
"""
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "iov.c"
    path.write_text(prelude + helpers + disk + pack_support + create + pack + sync_support + sync + test)
    for flags in ([], ["-DMOCK_CACHE"]):
        subprocess.run([os.environ.get("CC", "cc"), "-Wall", "-Wextra", "-Werror",
                        "-Wno-unused-parameter", *flags, "iov.c", "-o", "iov"], cwd=tmp, check=True)
        subprocess.run(["./iov"], cwd=tmp, check=True)
