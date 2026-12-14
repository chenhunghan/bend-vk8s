// Layer files
// ===========

// The file IO of the shared layer store (host/layers/fs.bend): what
// unpacking an image layer into ~/.vk8s/layers/<hex> needs and Base and
// bend-vmm's V.Fs do not give. Every decision (what to create, where,
// in which order, what to keep) is Bend's (src/layers/); this file only
// runs the system calls. Every name starts with lfs_.
//
// Why C (docs/GOAL.md, "Pure Bend as far as possible"): a layer's file
// data is a byte range of the decompressed tar, and a layer can pass
// 4 GiB, while Base's and BinFile's offsets are U32 and a Base read puts
// each byte in a list cell. So the copy is pread/write here and its
// bytes never enter Bend. The rest (a 64-bit block read, entry creation,
// directory fsync, rename and recursive remove) are a few system calls
// each that Base and V.Fs lack: symlink(2), link(2), O_EXCL creation,
// a no-replace rename of a directory, and a remove that never follows a
// symbolic link.
//
// The effects:
// - LayerFs.read(file, off_hi, off_lo, max): up to max bytes (at most
//   2 MiB) at a 64-bit offset; fewer only at the end of the file.
// - LayerFs.read_padded returns the byte count and omits trailing zeros
//   from the returned list. The count includes all bytes read.
// - LayerFs.copy(file, off_hi, off_lo, len_hi, len_lo, dst): a new file
//   at dst (0644, O_EXCL, no symbolic link followed) with exactly that
//   range of file; fsync, close. copy_file_range(2) on Linux where the
//   kernel has it (a reflink on file systems that share blocks), else a
//   pread/write loop. The file ending first fails with EIO.
// - LayerFs.make(kind, path, arg): one entry: 0 a directory (0755; one
//   already there is fine), 1 an empty file (0644), 2 a symbolic link to
//   the bytes arg, 3 a hard link to the file at the path arg (the link
//   itself when arg is a symbolic link), 4 a file (0644) holding the
//   bytes arg, fsynced, 5 a new directory (0755; one already there fails
//   with EEXIST, so two fills never share a tmp directory). Nothing is created through a symbolic link at
//   path, and a file or link already at path fails with EEXIST.
// - LayerFs.create(path): a new file (0644, O_EXCL, no symbolic link
//   followed) open for writing, as a File (a layer's image).
// - LayerFs.put_at(dst, at_hi, at_lo, bytes): bytes written at a 64-bit
//   offset of dst (pwrite).
// - LayerFs.copy_at(file, off_hi, off_lo, len_hi, len_lo, dst, at_hi,
//   at_lo): that range of file written at that offset of dst:
//   copy_file_range(2) on Linux where it works, else pread/pwrite. The
//   file ending first fails with EIO. One open image takes every copy of
//   a layer, so a fill makes no file per tar entry.
// - LayerFs.sync_file(dst): fsync(2) of dst.
// - LayerFs.fsync_dir(path): fsync(2) of a directory. On macOS that hands
//   the entries to the drive but does not flush the drive's cache; a
//   LayerFs.full_sync after the fsyncs makes them all durable at once.
// - LayerFs.full_sync(path): F_FULLFSYNC on macOS (fsync elsewhere) of the
//   directory at path: the drive writes its whole cache, so everything
//   fsynced before it is durable. One per layer, not one per directory
//   (cold-pull bench, docs/STATUS.md: a flush per directory made the
//   host fill slower than each node's own unpack).
// - LayerFs.rename_dir(from, to): rename(2) that never replaces what is
//   at to: renameat2(RENAME_NOREPLACE) on Linux, renamex_np(RENAME_EXCL)
//   on macOS. A directory already at to fails with EEXIST (the caller
//   lost a publish race). Where the kernel lacks the flag, rename(2): it
//   fails with ENOTEMPTY or EEXIST onto a directory with entries, and a
//   layer directory onto an empty one holds the same (empty) layer.
// - LayerFs.remove_tree(path): removes path and everything under it,
//   never following a symbolic link (each directory is opened with
//   O_NOFOLLOW and its entries are removed with unlinkat). A path that is
//   not there is removed already.
//
// Every effect but read runs on an IO helper thread (io_work): a big
// copy, fsync and a deep remove never block the loop. read moves at most
// 2 MiB, from the page cache, and also runs on a helper.

#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/syscall.h>
#endif

#ifndef O_CLOEXEC
#define O_CLOEXEC 0
#endif
#ifndef O_DIRECTORY
#define O_DIRECTORY 0
#endif

// The most one LayerFs.read answers: an extended header's data is at
// most 1 MiB (src/layers/tar.bend), a header block 512 bytes.
#define LFS_READ_MAX (2u << 20)
// The buffer of a copy without copy_file_range.
#define LFS_BUF (1u << 20)
// How deep LayerFs.remove_tree goes (each level holds a descriptor).
#define LFS_DEPTH 512

typedef struct {
  int   file;  // the source (read, copy)
  int   dst;   // the image (put_at, copy_at)
  u64   dat;   // where in dst
  u64   at;    // its offset
  u64   len;   // bytes to copy, or the most to read
  u32   level; // Zstd compression level, zero for ARM64 XZ
  u32   kind;  // make kind, compression block size or padded read
  char* path;  // dst, path, from
  u64   np;
  char* arg;   // make's bytes, rename's to, or compressed block words
  u64   na;
  u64   got;   // bytes read
  char* buf;
  u32   code;
  const char* text;
} LfsJob;

static __attribute__((unused)) LfsJob* lfs_job(void) {
  LfsJob* j = io_mem(calloc(1, sizeof *j));
  j->file = -1;
  j->dst  = -1;
  return j;
}

static __attribute__((unused)) void lfs_free(LfsJob* j) {
  free(j->path);
  free(j->arg);
  free(j->buf);
  free(j);
}

static __attribute__((unused)) Term lfs_result(Env e, LfsJob* j) {
  return j->code != 0 ? io_fail(e, j->code, j->text) : io_done(e, term_pak(CID(Unit), 0));
}

// The result of an effect that hands back no file, and the end of its
// job.
static __attribute__((unused)) Term lfs_path_pack(Env e, IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  Term    r = lfs_result(e, j);
  lfs_free(j);
  return r;
}

// fsync, retried on EINTR: 0 or an errno.
static __attribute__((unused)) u32 lfs_sync(int fd) {
  int n;
  do {
    n = fsync(fd);
  } while (n < 0 && errno == EINTR);
  return n < 0 ? (u32)errno : 0;
}

// Writes all n bytes: 0 or an errno.
static __attribute__((unused)) u32 lfs_write_all(int fd, const char* p, u64 n) {
  for (u64 at = 0; at < n;) {
    ssize_t k = write(fd, p + at, (size_t)(n - at));
    if (k < 0 && errno == EINTR) {
      continue;
    }
    if (k <= 0) {
      return k < 0 ? (u32)errno : EIO;
    }
    at += (u64)k;
  }
  return 0;
}

// A new regular file at path: 0644 whatever the umask, never through a
// symbolic link, never over anything there. -1 with errno set.
static __attribute__((unused)) int lfs_create(const char* path) {
  int fd;
  do {
    fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0644);
  } while (fd < 0 && errno == EINTR);
  if (fd >= 0 && fchmod(fd, 0644) != 0) {
    int err = errno;
    close(fd);
    unlink(path);
    errno = err;
    return -1;
  }
  return fd;
}

// LayerFs.read
// ------------

static void lfs_read_call(IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  while (j->got < j->len) {
    ssize_t n;
    do {
      n = pread(j->file, j->buf + j->got, (size_t)(j->len - j->got), (off_t)(j->at + j->got));
    } while (n < 0 && errno == EINTR);
    if (n < 0) {
      j->code = (u32)errno;
      return;
    }
    if (n == 0) {
      return;
    }
    j->got += (u64)n;
  }
}

static Term lfs_padded(Env e, const char* data, u32 got) {
  u32 n = got;
  while (n && !data[n - 1]) --n;
  return io_tup(e, (Term)got, io_list(e, data, n));
}

static Term lfs_read_pack(Env e, IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  Term r;
  if (j->code) {
    r = io_fail(e, j->code, j->text);
  } else {
    u32 n = (u32)j->got;
    r = io_done(e, j->kind ? lfs_padded(e, j->buf, n) : io_list(e, j->buf, n));
  }
  Term out = io_tup(e, io_hand(j->file), r);
  lfs_free(j);
  return out;
}

// LayerFs.read(file, off_hi, off_lo, max)
static __attribute__((unused)) Term lfs_read(Env e, Term* f, IoWork* w, u32 padded) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->file = (int)io_hand_v(f[0]);
  j->at   = ((u64)(u32)f[1] << 32) | (u64)(u32)f[2];
  j->kind = padded;
  j->len  = (u32)f[3] < LFS_READ_MAX ? (u64)(u32)f[3] : (u64)LFS_READ_MAX;
  j->buf  = io_mem(malloc((size_t)j->len + 1));
  if ((int64_t)j->at < 0) {
    j->code = EINVAL;
    j->text = "LayerFs: the offset passes 2^63";
    return lfs_read_pack(e, w);
  }
  return io_work(w, lfs_read_call, lfs_read_pack);
}

#ifdef CID(LayerFs.read)
Term lfs_read_run(Env e, Term* f, IoWork* w) {
  return lfs_read(e, f, w, 0);
}
#endif

#ifdef CID(LayerFs.read_padded)
Term lfs_read_padded_run(Env e, Term* f, IoWork* w) {
  return lfs_read(e, f, w, 1);
}
#endif

// LayerFs.copy
// ------------

#ifdef CID(LayerFs.copy)

#if defined(__linux__) && defined(SYS_copy_file_range)
// copy_file_range(2) from j->at: > 0 bytes copied, 0 when the source
// ended, -1 with errno set; ENOSYS, EXDEV, EINVAL and EOPNOTSUPP mean
// "use the buffer".
static int64_t lfs_cfr(LfsJob* j, int out, u64 left) {
  int64_t off  = (int64_t)j->at;
  size_t  want = left < (1u << 30) ? (size_t)left : (1u << 30);
  ssize_t n;
  do {
    n = (ssize_t)syscall(SYS_copy_file_range, j->file, &off, out, NULL, want, 0u);
  } while (n < 0 && errno == EINTR);
  return (int64_t)n;
}
#endif

static void lfs_copy_call(IoWork* w) {
  LfsJob* j  = (LfsJob*)w->data;
  int     out = lfs_create(j->path);
  if (out < 0) {
    j->code = (u32)errno;
    return;
  }
  u64 left = j->len;
#if defined(__linux__) && defined(SYS_copy_file_range)
  int fast = 1;
  while (fast && left > 0 && j->code == 0) {
    int64_t n = lfs_cfr(j, out, left);
    if (n > 0) {
      j->at += (u64)n;
      left  -= (u64)n;
    } else if (n == 0) {
      j->code = EIO;
      j->text = "LayerFs: the tar ends inside a file's data";
    } else if (errno == ENOSYS || errno == EXDEV || errno == EINVAL || errno == EOPNOTSUPP) {
      fast = 0;
    } else {
      j->code = (u32)errno;
    }
  }
#endif
  if (left > 0 && j->code == 0) {
    j->buf = malloc(LFS_BUF);
    if (j->buf == NULL) {
      j->code = ENOMEM;
    }
  }
  while (left > 0 && j->code == 0) {
    size_t  want = left < LFS_BUF ? (size_t)left : LFS_BUF;
    ssize_t n;
    do {
      n = pread(j->file, j->buf, want, (off_t)j->at);
    } while (n < 0 && errno == EINTR);
    if (n <= 0) {
      j->code = n < 0 ? (u32)errno : EIO;
      j->text = n < 0 ? NULL : "LayerFs: the tar ends inside a file's data";
      break;
    }
    j->code = lfs_write_all(out, j->buf, (u64)n);
    j->at  += (u64)n;
    left   -= (u64)n;
  }
  if (j->code == 0) {
    j->code = lfs_sync(out);
  }
  close(out);
  if (j->code != 0) {
    unlink(j->path);
  }
}

static Term lfs_copy_pack(Env e, IoWork* w) {
  LfsJob* j   = (LfsJob*)w->data;
  Term    out = io_tup(e, io_hand(j->file), lfs_result(e, j));
  lfs_free(j);
  return out;
}

// LayerFs.copy(file, off_hi, off_lo, len_hi, len_lo, dst)
Term lfs_copy_run(Env e, Term* f, IoWork* w) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->file = (int)io_hand_v(f[0]);
  j->at   = ((u64)(u32)f[1] << 32) | (u64)(u32)f[2];
  j->len  = ((u64)(u32)f[3] << 32) | (u64)(u32)f[4];
  j->path = io_cstr(e, f[5], &j->np);
  if (io_nul(j->path, j->np) || j->np == 0) {
    j->code = EINVAL;
    return lfs_copy_pack(e, w);
  }
  if (j->at + j->len < j->at || (int64_t)(j->at + j->len) < 0) {
    j->code = EINVAL;
    j->text = "LayerFs: the range passes 2^63";
    return lfs_copy_pack(e, w);
  }
  return io_work(w, lfs_copy_call, lfs_copy_pack);
}

#endif

// LayerFs.create
// --------------

#ifdef CID(LayerFs.create)

static void lfs_create_call(IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  j->dst = lfs_create(j->path);
  if (j->dst < 0) {
    j->code = (u32)errno;
  }
#if defined(__APPLE__) && defined(F_NODIRECT)
  // The guest caches the published layer. Avoid a second copy in the
  // host file cache, but let APFS buffer small unaligned block writes.
  // Keep the normal sync_file barrier before publishing the image.
  else if (fcntl(j->dst, F_NOCACHE, 1) == 0 && fcntl(j->dst, F_NODIRECT, 1) != 0) {
    (void)fcntl(j->dst, F_NOCACHE, 0);
  }
#endif
}

static Term lfs_create_pack(Env e, IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  Term r = j->code != 0 ? io_fail(e, j->code, j->text) : io_done(e, io_hand(j->dst));
  lfs_free(j);
  return r;
}

// LayerFs.create(path)
Term lfs_create_run(Env e, Term* f, IoWork* w) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->path = io_cstr(e, f[0], &j->np);
  if (io_nul(j->path, j->np) || j->np == 0) {
    j->code = EINVAL;
    return lfs_create_pack(e, w);
  }
  return io_work(w, lfs_create_call, lfs_create_pack);
}

#endif

// pwrite of all n bytes at at: 0 or an errno.
static __attribute__((unused)) u32 lfs_pwrite_all(int fd, const char* p, u64 n, u64 at) {
  for (u64 k = 0; k < n;) {
    ssize_t m = pwrite(fd, p + k, (size_t)(n - k), (off_t)(at + k));
    if (m < 0 && errno == EINTR) {
      continue;
    }
    if (m <= 0) {
      return m < 0 ? (u32)errno : EIO;
    }
    k += (u64)m;
  }
  return 0;
}

// Two ranges in one tar. Base has no range comparison effect and
// copying into Bend byte lists would outweigh the saved compression.
// Only a full match enables sharing. Any failure takes the usual
// copy path, including its normal error handling for truncated input.
#ifdef CID(LayerFs.equal_at)
static void lfs_equal_call(IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  size_t cap = 32768;
  j->buf = malloc(cap * 2);
  if (!j->buf) return;
  while (j->len) {
    size_t n = j->len < cap ? (size_t)j->len : cap;
    if (pread(j->file, j->buf, n, (off_t)j->at) != (ssize_t)n ||
        pread(j->file, j->buf + cap, n, (off_t)j->dat) != (ssize_t)n ||
        memcmp(j->buf, j->buf + cap, n) != 0) return;
    j->at += n;
    j->dat += n;
    j->len -= n;
  }
  j->got = 1;
}

static Term lfs_equal_pack(Env e, IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  Term out = io_tup(e, io_hand(j->file), (Term)j->got);
  lfs_free(j);
  return out;
}

Term lfs_equal_run(Env e, Term* f, IoWork* w) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->file = (int)io_hand_v(f[0]);
  j->at = ((u64)(u32)f[1] << 32) | (u32)f[2];
  j->dat = ((u64)(u32)f[3] << 32) | (u32)f[4];
  j->len = (u32)f[5];
  if (j->at > INT64_MAX - j->len || j->dat > INT64_MAX - j->len) return lfs_equal_pack(e, w);
  return io_work(w, lfs_equal_call, lfs_equal_pack);
}
#endif

// LayerFs.compressed_blocks keeps bulk data on the IO worker.
// Only the block words return to Bend, as with Zip.blocks.
// Probe once per process, before choosing a codec for the entire image.
#include <dlfcn.h>
#include <pthread.h>
static __attribute__((unused)) pthread_once_t lfs_once = PTHREAD_ONCE_INIT;
static size_t (*lfs_compress)(void*, size_t, const void*, size_t, int);
typedef struct ZSTD_CCtx_s LfsZstdCtx;
static LfsZstdCtx* (*lfs_create_ctx)(void);
static size_t (*lfs_free_ctx)(LfsZstdCtx*);
static size_t (*lfs_compress_ctx)(LfsZstdCtx*, void*, size_t, const void*, size_t, int);
static __attribute__((unused)) void lfs_load_zstd(void) {
#ifdef __APPLE__
  const char* names[] = {"/opt/homebrew/lib/libzstd.1.dylib", "/usr/local/lib/libzstd.1.dylib", NULL};
#else
  const char* names[] = {"libzstd.so.1", "libzstd.so", NULL};
#endif
  for (int i = 0; names[i]; ++i) {
    void* h = dlopen(names[i], RTLD_LOCAL | RTLD_LAZY);
    if (!h) continue;
    lfs_compress = dlsym(h, "ZSTD_compress");
    if (lfs_compress) {
      lfs_create_ctx = dlsym(h, "ZSTD_createCCtx");
      lfs_free_ctx = dlsym(h, "ZSTD_freeCCtx");
      lfs_compress_ctx = dlsym(h, "ZSTD_compressCCtx");
      return;
    }
    dlclose(h);
  }
}

#ifdef CID(LayerFs.zstd_ready)
Term lfs_zstd_ready_run(Env e, Term* f, IoWork* w) {
  pthread_once(&lfs_once, lfs_load_zstd);
  return (Term)(lfs_compress != NULL);
}
#endif

// liblzma 5.4+ provides a filter parser. Use its public lzma_filter
// layout and let the library allocate all version-specific option structs.
// Each chain has room for LZMA_FILTERS_MAX filters and a terminator.
typedef struct { uint64_t id; void* options; } LfsFilter;
static __attribute__((unused)) pthread_once_t lfs_xz_once = PTHREAD_ONCE_INIT;
static const char* (*lfs_parse)(const char*, int*, LfsFilter*, uint32_t, const void*);
static void (*lfs_filters_free)(LfsFilter*, const void*);
static int (*lfs_encode)(LfsFilter*, int, const void*, const uint8_t*, size_t,
                         uint8_t*, size_t*, size_t);
static int lfs_chain(LfsFilter* filters) {
  return !lfs_parse("arm64 lzma2:preset=1,dict=128KiB", NULL, filters, 0, NULL);
}
static __attribute__((unused)) void lfs_load_xz(void) {
#ifdef __APPLE__
  const char* names[] = {"/opt/homebrew/lib/liblzma.5.dylib", "/usr/local/lib/liblzma.5.dylib", NULL};
#else
  const char* names[] = {"liblzma.so.5", NULL};
#endif
  for (int i = 0; names[i]; ++i) {
    void* h = dlopen(names[i], RTLD_LOCAL | RTLD_LAZY);
    if (!h) continue;
    lfs_parse = dlsym(h, "lzma_str_to_filters");
    lfs_filters_free = dlsym(h, "lzma_filters_free");
    lfs_encode = dlsym(h, "lzma_stream_buffer_encode");
    LfsFilter filters[5];
    if (lfs_parse && lfs_filters_free && lfs_encode && lfs_chain(filters)) {
      lfs_filters_free(filters, NULL);
      return;
    }
    lfs_encode = NULL;
    dlclose(h);
  }
}

#ifdef CID(LayerFs.xz_ready)
Term lfs_xz_ready_run(Env e, Term* f, IoWork* w) {
  pthread_once(&lfs_xz_once, lfs_load_xz);
  return (Term)(lfs_encode != NULL);
}
#endif

#ifdef CID(LayerFs.small_block)
// One pread covers the payload, padding and next header. Keep the output
// buffer after that header so a failed compression cannot overwrite it.
static void lfs_small_call(IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  lfs_read_call(w);
  if (j->code) return;
  size_t n = j->kind;
  if (j->got < n) {
    j->code = EIO;
    return;
  }
  char* out = j->buf + j->len;
  size_t z = lfs_compress(out, n, j->buf, n, (int)j->level);
  if (z >= n) {
    out = j->buf;
    z = n;
    j->kind = (u32)n | (1u << 24);
  } else {
    j->kind = (u32)z;
  }
  j->code = lfs_pwrite_all(j->dst, out, z, j->dat);
}

static Term lfs_small_pack(Env e, IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  Term r;
  if (j->code) {
    r = io_fail(e, j->code, NULL);
  } else {
    size_t span = j->len - 512;
    char* header = j->buf + span;
    u32 got = j->got > span ? (u32)(j->got - span) : 0;
    Term h = lfs_padded(e, header, got);
    r = io_done(e, io_tup(e, (Term)j->kind, h));
  }
  Term out = io_tup(e, io_hand(j->file), io_tup(e, io_hand(j->dst), r));
  lfs_free(j);
  return out;
}

Term lfs_small_block_run(Env e, Term* f, IoWork* w) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->file = (int)io_hand_v(f[0]);
  j->at = ((u64)(u32)f[1] << 32) | (u32)f[2];
  j->kind = (u32)f[3];
  u32 span = (u32)f[4];
  j->len = (u64)span + 512;
  j->dst = (int)io_hand_v(f[5]);
  j->dat = (u32)f[6];
  j->level = (u32)f[7];
  pthread_once(&lfs_once, lfs_load_zstd);
  if (!lfs_compress || !j->level || !j->kind || j->kind > span ||
      span > 32768 || j->at > INT64_MAX - j->len) {
    j->code = lfs_compress ? EINVAL : ENOTSUP;
    return lfs_small_pack(e, w);
  }
  j->buf = io_mem(malloc(j->len + j->kind));
  return io_work(w, lfs_small_call, lfs_small_pack);
}
#endif

#ifdef CID(LayerFs.compressed_blocks)
static void lfs_blocks_call(IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  size_t block = j->kind;
  size_t cap = j->len < block ? j->len : block;
  if (!cap) return;
  j->buf = malloc(cap * 2);
  j->arg = calloc((j->len + block - 1) / block, sizeof(u32));
  if (!j->buf || !j->arg) {
    j->code = ENOMEM;
    return;
  }
  // Reuse a Zstd context or XZ filter chain for this file on one
  // worker. Both encoders start an independent stream for each block.
  LfsZstdCtx* ctx = NULL;
  LfsFilter filters[5];
  if (!j->level && !lfs_chain(filters)) {
    j->code = ENOTSUP;
    return;
  }
  if (j->level && j->len > block && lfs_create_ctx && lfs_free_ctx && lfs_compress_ctx) {
    ctx = lfs_create_ctx();
  }
  while (j->len) {
    size_t n = j->len < block ? j->len : block;
    for (size_t pos = 0; pos < n;) {
      ssize_t r = pread(j->file, j->buf + pos, n - pos, (off_t)(j->at + pos));
      if (r < 0 && errno == EINTR) continue;
      if (r <= 0) {
        j->code = r < 0 ? errno : EIO;
        goto done;
      }
      pos += r;
    }
    // A zero block word is a SquashFS hole. Store the first block
    // even for an all-zero file: Sqfs.z.lookup uses each nonempty file's
    // starting offset to look up its words.
    if (j->got && !j->buf[0] && !memcmp(j->buf, j->buf + 1, n - 1)) {
      ((u32*)j->arg)[j->got++] = 0;
    } else {
      // A non-shrinking frame or an error (including destination too
      // small) leaves the original bytes intact. Store those verbatim.
      size_t z;
      if (!j->level) {
        // Linux's XZ Embedded decoder accepts CRC32 (LZMA_CHECK_CRC32).
        // One self-contained stream per block, just like sqfstar.
        z = 0;
        int ret = lfs_encode(filters, 1, NULL, (const uint8_t*)j->buf, n,
                             (uint8_t*)j->buf + cap, &z, n);
        if (ret) z = n;
      } else {
        const int level = (int)j->level;
        z = ctx ? lfs_compress_ctx(ctx, j->buf + cap, n, j->buf, n, level)
                : lfs_compress(j->buf + cap, n, j->buf, n, level);
      }
      int raw = z >= n;
      size_t len = raw ? n : z;
      j->code = lfs_pwrite_all(j->dst, j->buf + (raw ? 0 : cap), len, j->dat);
      if (j->code) break;
      ((u32*)j->arg)[j->got++] = (u32)len | (raw ? 1u << 24 : 0);
      j->dat += len;
    }
    j->at += n;
    j->len -= n;
  }
done:
  if (!j->level) lfs_filters_free(filters, NULL);
  if (ctx) lfs_free_ctx(ctx);
}

static Term lfs_blocks_pack(Env e, IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  Term words = term_pak(CID(Nil), 0);
  if (!j->code) {
    while (j->got) words = io_node(e, CID(Con), (Term)((u32*)j->arg)[--j->got], words);
  }
  Term r = j->code ? io_fail(e, j->code, NULL) : io_done(e, words);
  Term out = io_tup(e, io_hand(j->file), io_tup(e, io_hand(j->dst), r));
  lfs_free(j);
  return out;
}

Term lfs_blocks_run(Env e, Term* f, IoWork* w) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->file = (int)io_hand_v(f[0]);
  j->at = ((u64)(u32)f[1] << 32) | (u32)f[2];
  j->len = (u32)f[3];
  j->kind = (u32)f[4];
  j->dst = (int)io_hand_v(f[5]);
  j->dat = (u32)f[6];
  j->level = (u32)f[7];
  if (j->level) pthread_once(&lfs_once, lfs_load_zstd);
  else pthread_once(&lfs_xz_once, lfs_load_xz);
  int ready = j->level ? lfs_compress != NULL : lfs_encode != NULL;
  if (!ready || j->kind < 4096 || j->kind > LFS_BUF ||
      (!j->level && j->kind != 131072) || j->at > INT64_MAX - j->len) {
    j->code = ready ? EINVAL : ENOTSUP;
    return lfs_blocks_pack(e, w);
  }
  return io_work(w, lfs_blocks_call, lfs_blocks_pack);
}
#endif

// LayerFs.put_at
// --------------

#ifdef CID(LayerFs.put_at)

static void lfs_put_at_call(IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  j->code = lfs_pwrite_all(j->dst, j->arg, j->na, j->dat);
}

static Term lfs_put_at_pack(Env e, IoWork* w) {
  LfsJob* j   = (LfsJob*)w->data;
  Term    out = io_tup(e, io_hand(j->dst), lfs_result(e, j));
  lfs_free(j);
  return out;
}

// LayerFs.put_at(dst, at_hi, at_lo, bytes)
Term lfs_put_at_run(Env e, Term* f, IoWork* w) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->dst  = (int)io_hand_v(f[0]);
  j->dat  = ((u64)(u32)f[1] << 32) | (u64)(u32)f[2];
  j->arg  = NULL;
#ifdef CID(Con)
  j->arg = io_cbuf(e, f[3], &j->na, CID(Con));
#endif
  if (j->arg == NULL && j->na != 0) {
    j->code = EINVAL;
    j->text = "LayerFs: a byte past 255";
    return lfs_put_at_pack(e, w);
  }
  return io_work(w, lfs_put_at_call, lfs_put_at_pack);
}

#endif

// LayerFs.copy_at
// ---------------

#ifdef CID(LayerFs.copy_at)

static void lfs_copy_at_call(IoWork* w) {
  LfsJob* j    = (LfsJob*)w->data;
  u64     left = j->len;
#if defined(__linux__) && defined(SYS_copy_file_range)
  int fast = 1;
  while (fast && left > 0 && j->code == 0) {
    int64_t in  = (int64_t)j->at;
    int64_t out = (int64_t)j->dat;
    size_t  want = left < (1u << 30) ? (size_t)left : (1u << 30);
    ssize_t n;
    do {
      n = (ssize_t)syscall(SYS_copy_file_range, j->file, &in, j->dst, &out, want, 0u);
    } while (n < 0 && errno == EINTR);
    if (n > 0) {
      j->at  += (u64)n;
      j->dat += (u64)n;
      left   -= (u64)n;
    } else if (n == 0) {
      j->code = EIO;
      j->text = "LayerFs: the tar ends inside a file's data";
    } else if (errno == ENOSYS || errno == EXDEV || errno == EINVAL || errno == EOPNOTSUPP) {
      fast = 0;
    } else {
      j->code = (u32)errno;
    }
  }
#endif
  if (left > 0 && j->code == 0) {
    j->buf = malloc(LFS_BUF);
    if (j->buf == NULL) {
      j->code = ENOMEM;
    }
  }
  while (left > 0 && j->code == 0) {
    size_t  want = left < LFS_BUF ? (size_t)left : LFS_BUF;
    ssize_t n;
    do {
      n = pread(j->file, j->buf, want, (off_t)j->at);
    } while (n < 0 && errno == EINTR);
    if (n <= 0) {
      j->code = n < 0 ? (u32)errno : EIO;
      j->text = n < 0 ? NULL : "LayerFs: the tar ends inside a file's data";
      break;
    }
    j->code = lfs_pwrite_all(j->dst, j->buf, (u64)n, j->dat);
    j->at  += (u64)n;
    j->dat += (u64)n;
    left   -= (u64)n;
  }
}

static Term lfs_copy_at_pack(Env e, IoWork* w) {
  LfsJob* j   = (LfsJob*)w->data;
  Term    out = io_tup(e, io_hand(j->file), io_tup(e, io_hand(j->dst), lfs_result(e, j)));
  lfs_free(j);
  return out;
}

// LayerFs.copy_at(file, off_hi, off_lo, len_hi, len_lo, dst, at_hi, at_lo)
Term lfs_copy_at_run(Env e, Term* f, IoWork* w) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->file = (int)io_hand_v(f[0]);
  j->at   = ((u64)(u32)f[1] << 32) | (u64)(u32)f[2];
  j->len  = ((u64)(u32)f[3] << 32) | (u64)(u32)f[4];
  j->dst  = (int)io_hand_v(f[5]);
  j->dat  = ((u64)(u32)f[6] << 32) | (u64)(u32)f[7];
  if (j->at + j->len < j->at || (int64_t)(j->at + j->len) < 0 || (int64_t)(j->dat + j->len) < 0) {
    j->code = EINVAL;
    j->text = "LayerFs: the range passes 2^63";
    return lfs_copy_at_pack(e, w);
  }
  return io_work(w, lfs_copy_at_call, lfs_copy_at_pack);
}

#endif

// LayerFs.sync_file
// -----------------

#ifdef CID(LayerFs.sync_file)

static void lfs_sync_file_call(IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  j->code = lfs_sync(j->dst);
#if defined(__linux__) && defined(POSIX_FADV_DONTNEED)
  // Only the newly written layer, after sync and before publication.
  if (!j->code) (void)posix_fadvise(j->dst, 0, 0, POSIX_FADV_DONTNEED);
#endif
}

static Term lfs_sync_file_pack(Env e, IoWork* w) {
  LfsJob* j   = (LfsJob*)w->data;
  Term    out = io_tup(e, io_hand(j->dst), lfs_result(e, j));
  lfs_free(j);
  return out;
}

// LayerFs.sync_file(dst)
Term lfs_sync_file_run(Env e, Term* f, IoWork* w) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->dst  = (int)io_hand_v(f[0]);
  return io_work(w, lfs_sync_file_call, lfs_sync_file_pack);
}

#endif

// LayerFs.make
// ------------

#ifdef CID(LayerFs.make)

static void lfs_make_call(IoWork* w) {
  LfsJob*     j = (LfsJob*)w->data;
  struct stat st;
  int         fd;
  switch (j->kind) {
    case 0:
      if (mkdir(j->path, 0755) == 0) {
        j->code = chmod(j->path, 0755) == 0 ? 0 : (u32)errno;
      } else if (errno == EEXIST && lstat(j->path, &st) == 0 && S_ISDIR(st.st_mode)) {
        j->code = 0;
      } else {
        j->code = (u32)errno;
      }
      break;
    case 1:
    case 4:
      fd = lfs_create(j->path);
      if (fd < 0) {
        j->code = (u32)errno;
        break;
      }
      if (j->kind == 4) {
        j->code = lfs_write_all(fd, j->arg, j->na);
        if (j->code == 0) {
          j->code = lfs_sync(fd);
        }
      }
      close(fd);
      if (j->code != 0) {
        unlink(j->path);
      }
      break;
    case 5:
      if (mkdir(j->path, 0755) == 0) {
        j->code = chmod(j->path, 0755) == 0 ? 0 : (u32)errno;
      } else {
        j->code = (u32)errno;
      }
      break;
    case 2:
      j->code = symlink(j->arg, j->path) == 0 ? 0 : (u32)errno;
      break;
    case 3:
      j->code = linkat(AT_FDCWD, j->arg, AT_FDCWD, j->path, 0) == 0 ? 0 : (u32)errno;
      break;
    default:
      j->code = EINVAL;
      j->text = "LayerFs: unknown entry kind";
  }
}

// LayerFs.make(kind, path, arg)
Term lfs_make_run(Env e, Term* f, IoWork* w) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->kind = (u32)f[0];
  j->path = io_cstr(e, f[1], &j->np);
  j->arg  = NULL;
#ifdef CID(Con)
  j->arg = io_cbuf(e, f[2], &j->na, CID(Con));
#endif
  if (j->arg == NULL) {
    j->code = EINVAL;
    j->text = "LayerFs: a byte past 255";
    return lfs_path_pack(e, w);
  }
  // The C string of arg: io_cbuf leaves room for no NUL, so copy it.
  char* z = io_mem(malloc((size_t)j->na + 1));
  memcpy(z, j->arg, (size_t)j->na);
  z[j->na] = 0;
  free(j->arg);
  j->arg = z;
  int text = j->kind == 2 || j->kind == 3;
  if (io_nul(j->path, j->np) || j->np == 0 || (text && (j->na == 0 || memchr(j->arg, 0, (size_t)j->na) != NULL))) {
    j->code = EINVAL;
    return lfs_path_pack(e, w);
  }
  return io_work(w, lfs_make_call, lfs_path_pack);
}

#endif

// LayerFs.fsync_dir
// -----------------

#ifdef CID(LayerFs.fsync_dir)

static void lfs_fsync_dir_call(IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  int     fd;
  do {
    fd = open(j->path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  } while (fd < 0 && errno == EINTR);
  if (fd < 0) {
    j->code = (u32)errno;
    return;
  }
  j->code = lfs_sync(fd);
  close(fd);
}

// LayerFs.fsync_dir(path)
Term lfs_fsync_dir_run(Env e, Term* f, IoWork* w) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->path = io_cstr(e, f[0], &j->np);
  if (io_nul(j->path, j->np) || j->np == 0) {
    j->code = EINVAL;
    return lfs_path_pack(e, w);
  }
  return io_work(w, lfs_fsync_dir_call, lfs_path_pack);
}

#endif

// LayerFs.full_sync
// -----------------

#ifdef CID(LayerFs.full_sync)

static void lfs_full_sync_call(IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  int     fd;
  do {
    fd = open(j->path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  } while (fd < 0 && errno == EINTR);
  if (fd < 0) {
    j->code = (u32)errno;
    return;
  }
#ifdef F_FULLFSYNC
  if (fcntl(fd, F_FULLFSYNC) != 0) {
    j->code = lfs_sync(fd);
  }
#else
  j->code = lfs_sync(fd);
#endif
  close(fd);
}

// LayerFs.full_sync(path)
Term lfs_full_sync_run(Env e, Term* f, IoWork* w) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->path = io_cstr(e, f[0], &j->np);
  if (io_nul(j->path, j->np) || j->np == 0) {
    j->code = EINVAL;
    return lfs_path_pack(e, w);
  }
  return io_work(w, lfs_full_sync_call, lfs_path_pack);
}

#endif

// LayerFs.rename_dir
// ------------------

#ifdef CID(LayerFs.rename_dir)

#ifndef RENAME_NOREPLACE
#define RENAME_NOREPLACE (1 << 0)
#endif

static void lfs_rename_call(IoWork* w) {
  LfsJob* j = (LfsJob*)w->data;
  int     n = -1;
  int     plain = 1;
#if defined(__linux__) && defined(SYS_renameat2)
  n = (int)syscall(SYS_renameat2, AT_FDCWD, j->path, AT_FDCWD, j->arg, RENAME_NOREPLACE);
  plain = n < 0 && (errno == ENOSYS || errno == EINVAL);
#elif defined(__APPLE__) && defined(RENAME_EXCL)
  n = renamex_np(j->path, j->arg, RENAME_EXCL);
  plain = n < 0 && (errno == ENOTSUP || errno == EINVAL);
#endif
  if (plain) {
    n = rename(j->path, j->arg);
  }
  j->code = n == 0 ? 0 : errno == ENOTEMPTY ? EEXIST : (u32)errno;
}

// LayerFs.rename_dir(from, to)
Term lfs_rename_run(Env e, Term* f, IoWork* w) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->path = io_cstr(e, f[0], &j->np);
  j->arg  = io_cstr(e, f[1], &j->na);
  if (io_nul(j->path, j->np) || io_nul(j->arg, j->na) || j->np == 0 || j->na == 0) {
    j->code = EINVAL;
    return lfs_path_pack(e, w);
  }
  return io_work(w, lfs_rename_call, lfs_path_pack);
}

#endif

// LayerFs.remove_tree
// -------------------

#ifdef CID(LayerFs.remove_tree)

// Empties the directory open at dfd (which it closes), depth levels deep
// at most: 0 or an errno. Each pass removes what readdir shows; passes
// repeat until one finds nothing, since removing while reading may skip
// an entry (APFS).
static u32 lfs_empty(int dfd, int depth) {
  DIR* d = fdopendir(dfd);
  if (d == NULL) {
    u32 err = (u32)errno;
    close(dfd);
    return err;
  }
  u32 code = 0;
  for (int more = 1; more && code == 0;) {
    more = 0;
    rewinddir(d);
    struct dirent* ent;
    while (code == 0 && (ent = readdir(d)) != NULL) {
      const char* n = ent->d_name;
      if (strcmp(n, ".") == 0 || strcmp(n, "..") == 0) {
        continue;
      }
      more = 1;
      struct stat st;
      if (fstatat(dirfd(d), n, &st, AT_SYMLINK_NOFOLLOW) != 0) {
        code = errno == ENOENT ? 0 : (u32)errno;
        continue;
      }
      if (S_ISDIR(st.st_mode)) {
        if (depth >= LFS_DEPTH) {
          code = ELOOP;
          break;
        }
        int sub;
        do {
          sub = openat(dirfd(d), n, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        } while (sub < 0 && errno == EINTR);
        code = sub < 0 ? (u32)errno : lfs_empty(sub, depth + 1);
        if (code == 0 && unlinkat(dirfd(d), n, AT_REMOVEDIR) != 0 && errno != ENOENT) {
          code = (u32)errno;
        }
      } else if (unlinkat(dirfd(d), n, 0) != 0 && errno != ENOENT) {
        code = (u32)errno;
      }
    }
  }
  closedir(d);
  return code;
}

static void lfs_remove_call(IoWork* w) {
  LfsJob*     j = (LfsJob*)w->data;
  struct stat st;
  if (lstat(j->path, &st) != 0) {
    j->code = errno == ENOENT ? 0 : (u32)errno;
    return;
  }
  if (!S_ISDIR(st.st_mode)) {
    j->code = unlink(j->path) == 0 || errno == ENOENT ? 0 : (u32)errno;
    return;
  }
  int fd;
  do {
    fd = open(j->path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  } while (fd < 0 && errno == EINTR);
  j->code = fd < 0 ? (u32)errno : lfs_empty(fd, 0);
  if (j->code == 0 && rmdir(j->path) != 0 && errno != ENOENT) {
    j->code = (u32)errno;
  }
}

// LayerFs.remove_tree(path)
Term lfs_remove_run(Env e, Term* f, IoWork* w) {
  LfsJob* j = lfs_job();
  w->data = (char*)j;
  j->path = io_cstr(e, f[0], &j->np);
  if (io_nul(j->path, j->np) || j->np == 0) {
    j->code = EINVAL;
    return lfs_path_pack(e, w);
  }
  return io_work(w, lfs_remove_call, lfs_path_pack);
}

#endif

// The long-lived layer filler can retain malloc arenas after a
// burst of pulls. Ask Darwin to return unused pages after a sweep. A
// zone scan can take allocator locks, so run it on an IO worker.
#ifdef CID(LayerFs.release_unused)
#ifdef __APPLE__
#include <malloc/malloc.h>
static void lfs_release_call(IoWork* w) {
  malloc_zone_pressure_relief(NULL, 0);
}
static Term lfs_release_pack(Env e, IoWork* w) {
  return term_pak(CID(Unit), 0);
}
#endif
Term lfs_release_run(Env e, Term* f, IoWork* w) {
#ifdef __APPLE__
  return io_work(w, lfs_release_call, lfs_release_pack);
#else
  return term_pak(CID(Unit), 0);
#endif
}
#endif

// Each effect registers only when the program uses it: an unused def has
// no id.
static void __attribute__((constructor)) lfs_use(void) {
#ifdef CID(LayerFs.release_unused)
  io_eff(CID(LayerFs.release_unused), lfs_release_run);
#endif
#ifdef CID(LayerFs.equal_at)
  io_eff(CID(LayerFs.equal_at), lfs_equal_run);
#endif
#ifdef CID(LayerFs.zstd_ready)
  io_eff(CID(LayerFs.zstd_ready), lfs_zstd_ready_run);
#endif
#ifdef CID(LayerFs.xz_ready)
  io_eff(CID(LayerFs.xz_ready), lfs_xz_ready_run);
#endif
#ifdef CID(LayerFs.small_block)
  io_eff(CID(LayerFs.small_block), lfs_small_block_run);
#endif
#ifdef CID(LayerFs.compressed_blocks)
  io_eff(CID(LayerFs.compressed_blocks), lfs_blocks_run);
#endif
#ifdef CID(LayerFs.read)
  io_eff(CID(LayerFs.read), lfs_read_run);
#endif
#ifdef CID(LayerFs.read_padded)
  io_eff(CID(LayerFs.read_padded), lfs_read_padded_run);
#endif
#ifdef CID(LayerFs.copy)
  io_eff(CID(LayerFs.copy), lfs_copy_run);
#endif
#ifdef CID(LayerFs.make)
  io_eff(CID(LayerFs.make), lfs_make_run);
#endif
#ifdef CID(LayerFs.create)
  io_eff(CID(LayerFs.create), lfs_create_run);
#endif
#ifdef CID(LayerFs.put_at)
  io_eff(CID(LayerFs.put_at), lfs_put_at_run);
#endif
#ifdef CID(LayerFs.copy_at)
  io_eff(CID(LayerFs.copy_at), lfs_copy_at_run);
#endif
#ifdef CID(LayerFs.sync_file)
  io_eff(CID(LayerFs.sync_file), lfs_sync_file_run);
#endif
#ifdef CID(LayerFs.fsync_dir)
  io_eff(CID(LayerFs.fsync_dir), lfs_fsync_dir_run);
#endif
#ifdef CID(LayerFs.full_sync)
  io_eff(CID(LayerFs.full_sync), lfs_full_sync_run);
#endif
#ifdef CID(LayerFs.rename_dir)
  io_eff(CID(LayerFs.rename_dir), lfs_rename_run);
#endif
#ifdef CID(LayerFs.remove_tree)
  io_eff(CID(LayerFs.remove_tree), lfs_remove_run);
#endif
}
