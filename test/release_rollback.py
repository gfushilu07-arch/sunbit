"""Check rollback selection, pinned archive digests and the identity of the finite service."""
from pathlib import Path
import subprocess
import sys
import tempfile

from release_preview import ACCEPTED, CURRENT_ROLLBACK, finite_countd_source, previous_package, rollback_asset
from release_target import RELEASE_TARGETS


def main():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        # The original manifest and lock also describe other, valid implementations.
        # A successful build of one of those is not an upgrade of the finite service.
        (root / "bit.project").write_bytes(b'format = 1;\nname = "countd";\nentry = "main.goose";\n')
        (root / "bit.lock").write_bytes(b'{\n  "format": 1,\n  "project": {"name":"countd","entry":"main.goose"},'
                                        b'\n  "roots": [],\n  "packages": []\n}\n')
        (root / "main.goose").write_bytes(b"fn main() {}\n")
        try:
            finite_countd_source(root)
        except ValueError as error:
            if str(error) != "countd: unexpected original main.goose":
                raise
        else:
            raise AssertionError("substituted countd source passed verification")
        for target in RELEASE_TARGETS:
            cli = subprocess.check_output([sys.executable, Path(__file__).with_name("release_preview.py"),
                                           "--rollback-target", target], text=True)
            record = dict(line.split("=", 1) for line in cli.splitlines())
            name, archive = rollback_asset(CURRENT_ROLLBACK, target)
            expected = {"run": str(ACCEPTED[CURRENT_ROLLBACK][0]), "artifact": name, "archive": archive}
            if record != expected:
                raise AssertionError((target, record, expected))
            for version, (_, pins) in ACCEPTED.items():
                if set(pins) != set(RELEASE_TARGETS):
                    raise AssertionError(f"incomplete rollback targets for {version}: {sorted(pins)}")
                damaged = root / rollback_asset(version, target)[1]
                damaged.write_bytes(b"changed archive")
                try:
                    previous_package(damaged, root / "unpacked", target)
                except ValueError as error:
                    if "digest differs" not in str(error):
                        raise
                else:
                    raise AssertionError(f"{damaged.name} passed verification")
            try:
                previous_package(root / "unknown.tar.gz", root / "unpacked", target)
            except ValueError as error:
                if "unrecognized rollback archive" not in str(error):
                    raise
            else:
                raise AssertionError("unrecognized archive accepted")
        if (root / "unpacked").exists():
            raise AssertionError("failed verification created an extraction directory")
    print("Rollback selection, archive digests and finite countd source verified")


if __name__ == "__main__":
    main()
