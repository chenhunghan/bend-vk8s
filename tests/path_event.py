"""Native cache stop notifications, without a VM, network or registry."""
import select
import subprocess
import tempfile
from pathlib import Path


def expect_wake(proc):
    assert select.select([proc.stdout], [], [], 2)[0], "no directory event"
    assert proc.stdout.readline() == b"wake\n"


with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["bend", "tests/lib/path_event.bend", "-o", exe], check=True)
    marker = Path(tmp) / "stop"
    staged = Path(tmp) / "staged"
    with subprocess.Popen([exe, marker], stdout=subprocess.PIPE, bufsize=0) as p:
        try:
            # Stay parked past two old polling intervals.
            assert not select.select([p.stdout], [], [], 1.2)[0], "idle wake"
            staged.touch()
            expect_wake(p)
            assert not select.select([p.stdout], [], [], 0.1)[0], "stale wake"
            staged.rename(marker)
            expect_wake(p)
            assert p.wait(timeout=2) == 0
        finally:
            if p.poll() is None:
                p.kill()
    # Creation before registration must also be observed, on both waits.
    for path in (marker, staged):
        if path == staged:
            staged.symlink_to("missing")
        assert subprocess.check_output([exe, path], timeout=2) == b"wake\nwake\n"
    print("PASS cache stop waits, rearming, rename and preexisting markers")
