"""A slow peer, a full accept queue, slot reuse and shutdown in the same countd."""
from contextlib import ExitStack
import os
from pathlib import Path
import queue
import re
import socket
import sys
import threading
import time

from countd_stop import child, line, send

# Use the same live FD/handle counters as the steady-state benchmark.
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from toolchain import live_process_usage

LIMIT = 4


def finish(peer, count):
    peer.shutdown(socket.SHUT_WR)
    with peer.makefile("rb") as incoming:
        reply = incoming.read(5)
    if reply != count.to_bytes(4, "big"):
        raise AssertionError((count, reply))


def run_case(argv, cwd, env, *, finite=False):
    event = "break" if os.name == "nt" else "terminate"
    rounds = 1 if finite else 8
    with child([*argv, "--log-accept", *(["5"] if finite else [])], cwd, env, event) as proc:
        ready = line(proc.stdout)
        if not re.fullmatch(rb"READY [1-9][0-9]*", ready):
            raise AssertionError(ready)
        address = ("127.0.0.1", int(ready.split()[1]))
        lines = queue.Queue()

        def read_markers():
            for marker in proc.stderr:
                lines.put(marker.rstrip(b"\r\n"))

        reader = threading.Thread(target=read_markers, daemon=True)
        reader.start()
        accepted = 0

        def expect_accept():
            nonlocal accepted
            accepted += 1
            marker = lines.get(timeout=10)
            if marker != f"ACCEPT {accepted}".encode():
                raise AssertionError((accepted, marker))

        def connect(stack, size):
            sock = stack.enter_context(socket.create_connection(address, timeout=8))
            sock.sendall(b"x" * size)
            return sock, size

        def fill(stack):
            peers = []
            for index in range(LIMIT):
                peers.append(connect(stack, 1 << index))
                expect_accept()
            queued = connect(stack, 1 << LIMIT)
            # connect() may succeed in the OS backlog. This peer must not be
            # accepted by countd until one of the four owners releases its slot.
            try:
                premature = lines.get(timeout=0.15)
            except queue.Empty:
                return peers, queued
            raise AssertionError(f"accepted beyond the limit: {premature!r}")

        counts = []
        for _ in range(rounds):
            with ExitStack() as stack:
                peers, queued = fill(stack)
                finish(*peers.pop())  # free the most recent slot, leaving the oldest busy
                expect_accept()
                finish(*queued)
                for peer in peers:
                    finish(*peer)  # proves they were still alive when the queued client finished
            if not finite:
                time.sleep(0.1)
                usage = live_process_usage(proc)
                counts.append(usage["open_handles" if os.name == "nt" else "open_fds"])
        if len(set(counts)) > 1:
            raise AssertionError(f"idle resource count changed across batches: {counts}")
        with ExitStack() as stack:
            if not finite:
                peers, queued = fill(stack)
                send(proc, event)
            rc = proc.wait(timeout=15)
            reader.join(timeout=5)
            out = proc.stdout.read().splitlines()
            failed = 0 if finite else LIMIT
            if reader.is_alive() or not lines.empty() or rc or out != [f"STOP {accepted} {failed}".encode()]:
                raise AssertionError((rc, out, list(lines.queue)))
            if not finite:
                for peer, _ in [*peers, queued]:
                    try:
                        if peer.recv(1) != b"":
                            raise AssertionError("incomplete connection received a reply at shutdown")
                    except ConnectionResetError:
                        pass
        print(f"countd concurrency: {out[0].decode()}, idle samples {counts}", flush=True)


def exercise(argv, cwd, env):
    run_case(argv, cwd, env, finite=True)
    run_case(argv, cwd, env)
