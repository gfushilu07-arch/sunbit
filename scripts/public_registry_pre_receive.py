#!/usr/bin/env python3
"""Install as hooks/pre-receive beside a trusted hooks/check_registry.py after index bootstrap."""
from pathlib import Path
import subprocess
import sys


def main():
    changes = [line.split() for line in sys.stdin]
    if len(changes) != 1 or len(changes[0]) != 3:
        sys.exit("public registry accepts one update to refs/heads/main")
    old, new, ref = changes[0]
    if ref != "refs/heads/main" or not old.strip("0") or not new.strip("0"):
        sys.exit("public registry requires an existing main branch and a signed successor")
    verifier = Path(__file__).resolve().with_name("check_registry.py")
    # Git exposes the new objects through its quarantine environment. Keep it
    # intact so verification covers the objects that this push would publish.
    # Wait and return the verifier's status to receive-pack on every host.
    return subprocess.run([sys.executable, "-I", str(verifier), "--repo", ".", "--public",
                           "--base", old, "--head", new]).returncode


if __name__ == "__main__":
    sys.exit(main())
