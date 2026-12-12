"""Hold a checkout-wide lock and remember isolated VM runs across retries."""
import fcntl
import json
import os
from pathlib import Path
import sys


def check_stopped(directory):
    for pidfile in [directory / "vmm.pid", *directory.glob("nodes/*/vmm.pid")]:
        try:
            pid = int(pidfile.read_text().strip())
            if pid <= 1:
                raise ValueError(f"invalid PID in {pidfile}")
            os.kill(pid, 0)
        except (FileNotFoundError, ProcessLookupError):
            continue
        sys.exit(f"regression: previous test VM may still be running "
                 f"(PID {pid}, {pidfile}). Check it before retrying.")


def check(lock_fd, state, selected):
    # The calling bash owns the open file description for the whole run.
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        sys.exit("regression: another isolated regression is running in this checkout")
    if state.exists():
        for directory in map(Path, json.loads(state.read_text())):
            if directory in selected:
                # The harness deletes and replaces these clusters on entry.
                continue
            check_stopped(directory)
    tmp = state.with_suffix(".tmp")
    tmp.write_text(json.dumps(list(map(str, selected))))
    tmp.replace(state)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--after-delete"]:
        for directory in map(Path, sys.argv[2:]):
            check_stopped(directory)
    else:
        check(9, Path("out/regression-homes.json"), list(map(Path, sys.argv[1:])))
