"""Measure the Mac VMM while the guest holds its processes stopped."""

import ctypes
import os
import resource
import subprocess
import sys
import time


def footprint_kib(pid):
    # sys/resource.h, rusage_info_v2. The UUID occupies two 64-bit words.
    info = (ctypes.c_uint64 * 32)()
    if lib.proc_pid_rusage(pid, 2, ctypes.byref(info)) != 0:
        code = ctypes.get_errno()
        raise OSError(code, os.strerror(code))
    return info[9] // 1024  # ri_phys_footprint


def observe(command):
    measured = False
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as vm:
        try:
            for line in vm.stdout:
                sys.stdout.buffer.write(line)
                sys.stdout.flush()
                if line.startswith(b"window "):
                    start = time.monotonic()
                    for second in range(10):
                        time.sleep(max(0, start + second - time.monotonic()))
                        elapsed = time.monotonic() - start
                        print(f"VMM at {elapsed:.3f} s, {footprint_kib(vm.pid)} KiB", flush=True)
                    measured = True
            if vm.wait():
                raise SystemExit(f"VMM exited with status {vm.returncode}")
        finally:
            if vm.poll() is None:
                vm.kill()
    if not measured:
        raise SystemExit("guest did not reach the sampling point")
    usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    print(f"VMM CPU for whole boot, {usage.ru_utime + usage.ru_stime:.6f} s")


if __name__ == "__main__":
    lib = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True)
    observe(sys.argv[1:])
