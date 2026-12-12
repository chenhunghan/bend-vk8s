"""Test the guest loop configuration without privileges, mounts or a VM."""
import os
from pathlib import Path
import subprocess
import tempfile

source = (Path(__file__).resolve().parents[1] / "host/effs/pack_loop.c").read_text()
start = source.index("static int packdev_attach(")
end = source.index("static int packdev_configure(", start)
configure = source[start:source.index("\n}", end) + 2]
stub = r"""
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <stdarg.h>
enum { BLKRASET = 98, BLKRAGET = 99 };
enum { LO_FLAGS_READ_ONLY = 1, LO_FLAGS_AUTOCLEAR = 4,
       LO_FLAGS_DIRECT_IO = 16, LOOP_CONFIGURE = 0x4c0a };
struct loop_config {
  unsigned fd;
  struct {
    unsigned long long lo_offset, lo_sizelimit;
    unsigned lo_flags;
  } info;
};
static unsigned attempts, flags[2];
static int errors[2];
static unsigned long long offset, length;
static unsigned long readahead = 5120;
static int hint_error, gets_ra, sets_ra;
static int ioctl(int fd, int op, ...) {
  va_list args;
  va_start(args, op);
  assert(fd == 7);
  if (op == BLKRAGET || op == BLKRASET) {
    if (op == BLKRAGET) {
      gets_ra++;
      *va_arg(args, unsigned long *) = readahead;
    } else {
      sets_ra++;
      assert(va_arg(args, unsigned long) == 256);
    }
    va_end(args);
    if (op == hint_error) { errno = EPERM; return -1; }
    return 0;
  }
  struct loop_config *cfg = va_arg(args, struct loop_config *);
  va_end(args);
  assert(fd == 7 && op == LOOP_CONFIGURE && attempts < 2);
  assert(cfg->fd == 3 && cfg->info.lo_offset == offset);
  assert(cfg->info.lo_sizelimit == length);
  flags[attempts] = cfg->info.lo_flags;
  errno = errors[attempts++];
  return errno ? -1 : 0;
}
"""
cases = r"""
static void check(unsigned long long off, unsigned long long len,
                  int first, int second, int direct, unsigned calls) {
  unsigned common = LO_FLAGS_READ_ONLY | LO_FLAGS_AUTOCLEAR;
  struct loop_config cfg = {3, {off, len, common}};
  offset = off;
  length = len;
  gets_ra = sets_ra = attempts = 0;
  errors[0] = first;
  errors[1] = second;
  int rc = packdev_configure(7, &cfg);
  int expected = calls == 1 ? first : second;
  assert(attempts == calls && rc == (expected ? -1 : 0));
  assert(!rc || errno == expected);
  assert(gets_ra == (!expected && len != 0));
  assert(sets_ra == (gets_ra && hint_error != BLKRAGET && readahead > 256));
  assert(flags[0] == (common | (direct ? LO_FLAGS_DIRECT_IO : 0)));
  if (calls == 2) assert(flags[1] == common);
}
int main(void) {
  check(0, 0, 0, 0, 0, 1);
  // Unaligned offset keeps these cases on the buffered path in both builds.
  for (int i = 0; i <= 2; i++) {
    readahead = 128UL << i;
    check(512, 4096, 0, 0, 0, 1);
  }
  readahead = 5120;
  hint_error = BLKRAGET;
  check(512, 4096, 0, 0, 0, 1);
  hint_error = BLKRASET;
  check(512, 4096, 0, 0, 0, 1);
  hint_error = 0;
  puts("PASS pack read-ahead cap, smaller windows and advisory errors");
#ifdef VK8S_PACK_DIRECT_IO
  check(0, 4096, 0, 0, 1, 1);
  check(512, 4096, 0, 0, 0, 1);
  check(0, 4608, EINVAL, 0, 0, 1);
  check(1ULL << 34, 8192, EINVAL, 0, 1, 2);
  check(1048576, 4096, EOPNOTSUPP, 0, 1, 2);
  check(1048576, 4096, EINVAL, EIO, 1, 2);
  check(1048576, 4096, EBUSY, 0, 1, 1);
  check(1048576, 4096, EACCES, 0, 1, 1);
  puts("PASS pack direct reads, buffered fallback, whole files and loop errors");
#else
  check(0, 4096, 0, 0, 0, 1);
  check(1048576, 4096, EINVAL, 0, 0, 1);
  puts("PASS buffered pack reads by default");
#endif
}
"""
with tempfile.TemporaryDirectory() as work:
    path = Path(work) / "configure.c"
    path.write_text(stub + configure + cases)
    for options in ([], ["-DVK8S_PACK_DIRECT_IO=1"]):
        subprocess.run([os.environ.get("CC", "cc"), "-Wall", "-Wextra", "-Werror",
                        *options, "configure.c", "-o", "configure"], cwd=work, check=True)
        subprocess.run(["./configure"], cwd=work, check=True)
