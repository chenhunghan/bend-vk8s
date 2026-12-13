#!/usr/bin/env python3
"""Exercise the native idle proxy against loopback sockets without a VM."""
from pathlib import Path
import socket
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[1]
entry = """import Base
import ../../host/idle_proxy.bend as IP

def run(args: List<String>) -> IO(Unit):
  match args:
    case [p, +self, +port, +up]:
      IP.IdleP.main([self, "idle-proxy", "test", port, "127.0.0.1", up, "2"])
    case _:
      IO.die(Unit, 1, "expected action recorder and two ports")

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    run(args)
"""


def connect(addr):
    end = time.monotonic() + 4
    while True:
        try:
            return socket.create_connection(addr, timeout=4)
        except ConnectionRefusedError:
            if time.monotonic() >= end:
                raise
            time.sleep(0.02)


def exercise(work):
    source = work / "proxy.bend"
    binary = work / "proxy"
    source.write_text(entry)
    subprocess.run(["bend", source, "-o", binary], cwd=root, check=True, timeout=90)
    helper = work / "record"
    helper.write_text('#!/bin/sh\necho "$1 $2" >> "$0.log"\n')
    helper.chmod(0o700)
    log = work / "record.log"
    log.touch()
    with socket.socket() as upstream:
        upstream.bind(("127.0.0.1", 0))
        upstream.listen()
        upstream.settimeout(4)
        with socket.socket() as probe:
            probe.bind(("127.0.0.1", 0))
            addr = probe.getsockname()
        proxy = subprocess.Popen([binary, helper, str(addr[1]), str(upstream.getsockname()[1])])
        try:
            # Remain connected past the deadline, then close both ends.
            with connect(addr) as client, upstream.accept()[0] as server:
                time.sleep(3)
                assert not log.read_text()
                server.sendall(b"A")
                assert client.recv(1) == b"A"
            closed = time.monotonic()
            while not log.read_text() and time.monotonic() - closed < 5:
                time.sleep(0.05)
            assert time.monotonic() - closed >= 1.9
            assert log.read_text().splitlines() == ["pause test"]
            with connect(addr) as client, upstream.accept()[0] as server:
                assert log.read_text().splitlines() == ["pause test", "resume test"]
                server.settimeout(4)
                client.sendall(b"B")
                assert server.recv(1) == b"B"
        finally:
            proxy.terminate()
            proxy.wait(timeout=5)


(root / "out").mkdir(exist_ok=True)
with tempfile.TemporaryDirectory(dir=root / "out") as tmp:
    exercise(Path(tmp))
print("PASS open connection, idle timeout after close, resume before relay")
