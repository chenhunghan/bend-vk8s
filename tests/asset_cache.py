"""Check the guest cache hint against real paths without mounting a filesystem."""
from pathlib import Path
import os
import subprocess
import tempfile


source = (Path(__file__).resolve().parents[1] / "host/effs/gsys.c").read_text()
start = source.index("static void gsys_advise_unused_call(")
effect = source[start:source.index("\n}", start) + 2]
stub = r"""
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <unistd.h>
#ifndef __linux__
#define __linux__ 1
#define POSIX_FADV_DONTNEED 4
#endif
typedef uint32_t u32;
typedef uint64_t u64;
typedef struct { char *path; u64 count; u32 code; } GsysJob;
typedef struct { void *data; } IoWork;

static int readonly, calls, advice_error;
static int mount_info(int fd, struct statvfs *fs) {
  assert(fd >= 0);
  fs->f_flag = readonly ? ST_RDONLY : 0;
  return 0;
}
static int advise(int fd, off_t start, off_t length, int hint) {
  assert(fd >= 0 && start == 0 && length == 0 && hint == POSIX_FADV_DONTNEED);
  calls++;
  return advice_error;
}
#define fstatvfs mount_info
#define posix_fadvise advise
"""
cases = r"""
static void check(char *path, u32 expected, int hints) {
  GsysJob job = {.path = path};
  IoWork work = {.data = &job};
  calls = 0;
  gsys_advise_unused_call(&work);
  assert(job.code == expected && calls == hints);
  assert(job.count == (expected ? 0 : 4));
}
int main(void) {
  check("file", EINVAL, 0);
  readonly = 1;
  check("file", 0, 1);
  check("absent", ENOENT, 0);
  check(".", EINVAL, 0);
  check("link", ELOOP, 0);
  advice_error = EIO;
  check("file", EIO, 1);
}
"""
with tempfile.TemporaryDirectory() as work:
    path = Path(work)
    (path / "file").write_bytes(b"test")
    (path / "link").symlink_to("file")
    (path / "effect.c").write_text(stub + effect + cases)
    subprocess.run([os.environ.get("CC", "cc"), "-Wall", "-Wextra", "-Werror",
                    "effect.c", "-o", "effect"], cwd=work, check=True)
    subprocess.run(["./effect"], cwd=work, check=True)
    assert (path / "file").read_bytes() == b"test"
    print("PASS read-only mount, file type, symlink, range and advisory errors")
