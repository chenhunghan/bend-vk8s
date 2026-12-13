#!/usr/bin/env python3
"""Check the generated host and guest select loop without a VM."""
import os
from pathlib import Path
import runpy
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
compact = runpy.run_path(str(root / "scripts/compact-bend.py"))["compact_io_wait"]
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "probe.bend"
    path.write_text("import Base\n\ndef main() -> IO(Unit):\n  IO.sleep(1)\n")
    subprocess.run(["bend", path, "-o", path.with_suffix(".c")], check=True)
    source = path.with_suffix(".c").read_text()


def section(first, last):
    i = source.index(first)
    return source[i:source.index(last, i)]


poller = section("static bool io_bit(", "static int f32_text(")
changed = compact(poller)
assert changed != poller and compact(changed) == changed
other = poller.replace("io_sync();", "io_sync(); /* changed */")
assert compact(other) == other
prelude = r"""
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <time.h>
#include <unistd.h>
typedef uint8_t u8;
typedef uint32_t u32;
typedef uint64_t u64, Term;
typedef int Env;
#define IO_PARK UINT64_MAX
#define err_fail(msg) abort()
#define io_sync() fflush(stdout)
static u64 ticks;
static u64 io_tick(void) { return ticks; }
static int allocations;
static void *io_mem(void *p) { assert(p); allocations++; return p; }
"""
helpers = (section("typedef struct IoWork IoWork;", "typedef Term (*Effect)") +
           section("static IoWork* io_runs;", "static void io_spawn(") +
           section("static void io_park_add(", "static void io_lost(") +
           section("static u32             io_busy;", "static void* io_help("))
test = r"""
static Term complete(Env e, IoWork* a) { return a->hand; }
static Term again(Env e, IoWork* a) {
  return io_wait_on(a, 0, 0, ticks + 5, complete);
}
static void expect(IoWork* a) {
  assert(io_runs && io_pop(&io_runs) == a && a->item == a->hand);
}
// Simulate a high fd without opening thousands of files or changing limits.
static int fd, interrupt;
static int mock_select(int n, fd_set* in, fd_set* out, fd_set* ex, struct timeval* tv) {
  size_t len = ((n + 63) / 64) * 8;
  assert(n == fd + 1 && tv && !tv->tv_sec && !tv->tv_usec);
  assert(io_bit((u8*)out, fd, false));
  if (interrupt) { errno = EINTR; return -1; }
  memset(in, 0, len);
  memset(out, 0, len);
  io_bit((u8*)out, fd, true);
  return 1;
}
int main(void) {
  alarm(5);
  assert(!pipe(io_wake_fd) && !fcntl(io_wake_fd[0], F_SETFL, O_NONBLOCK));
  int p[2];
  assert(!pipe(p));
  IoWork a = {.hand=1}, b = {.hand=2}, c = {.hand=3}, w = {.hand=4, .pack=complete};
  ticks = 1;
  io_wait_on(&a, p[0], POLLIN, 0, again);
  io_wait_on(&b, 0, 0, 6, complete);
  io_wait_on(&c, 0, 0, 6, complete);
  io_wait(0, false);
  assert(!io_runs && io_park == &a && a.next == &b && b.next == &c);
  IoWork* done = &w;
  io_busy++;
  assert(write(io_wake_fd[1], &done, sizeof done) == sizeof done);
  io_wait(0, true);
  expect(&w);
  assert(!io_busy && !io_runs && io_park == &a);
  assert(write(p[1], "x", 1) == 1);
  io_wait(0, true);
  assert(!io_runs && io_park == &a && a.prev == &c);
  io_park_cut(&c);
  ticks = 6;
  io_busy++;
  assert(write(io_wake_fd[1], &done, sizeof done) == sizeof done);
  io_wait(0, true);
  expect(&w); expect(&b); expect(&a);
  io_wait_on(&b, 0, 0, ticks, complete);
  io_wait(0, false);
  expect(&b);
  assert(!io_park && !io_runs && allocations == 0);
  for (fd = 1023; fd <= 1024; fd++) {
    io_wait_on(&a, fd, POLLOUT, 0, complete);
    interrupt = 1;
    test_wait(0, false);
    assert(io_park == &a && !io_runs);
    interrupt = 0;
    test_wait(0, false);
    expect(&a);
    assert(!io_park && !io_runs && allocations == (fd == 1024 ? 2 : 0));
  }
  puts("PASS empty poll, worker, repark, tied deadlines, cancellation, EINTR and large fd");
}
"""
i = test.index("int main(")
mock = changed[changed.index("static void io_wait("):].replace("io_wait(", "test_wait(").replace("select(", "mock_select(")
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "poller.c"
    path.write_text(prelude + helpers + changed + test[:i] + mock + test[i:])
    subprocess.run([os.environ.get("CC", "cc"), "-std=gnu11", "-Wall", "-Werror",
                    "-Wno-unused-variable", "poller.c", "-o", "poller"], cwd=tmp, check=True)
    subprocess.run(["./poller"], cwd=tmp, check=True, timeout=7)
