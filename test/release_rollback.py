"""Check the download selector and reject a wrong rollback archive before unpacking it."""
from pathlib import Path
import subprocess
import sys
import tempfile

from release_preview import ACCEPTED, CURRENT_ROLLBACK, previous_package, rollback_asset
from release_target import RELEASE_TARGETS


def main():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        for target in RELEASE_TARGETS:
            cli = subprocess.check_output([sys.executable, Path(__file__).with_name("release_preview.py"),
                                           "--rollback-target", target], text=True)
            record = dict(line.split("=", 1) for line in cli.splitlines())
            name, archive = rollback_asset(CURRENT_ROLLBACK, target)
            assert record == {"run": str(ACCEPTED[CURRENT_ROLLBACK][0]), "artifact": name, "archive": archive}
            for version, (_, pins) in ACCEPTED.items():
                assert set(pins) == set(RELEASE_TARGETS)
                damaged = root / rollback_asset(version, target)[1]
                damaged.write_bytes(b"changed archive")
                try:
                    previous_package(damaged, root / "unpacked", target)
                except ValueError as error:
                    assert "digest differs" in str(error), error
                else:
                    raise AssertionError(f"{damaged.name} passed verification")
            try:
                previous_package(root / "unknown.tar.gz", root / "unpacked", target)
            except ValueError as error:
                assert "unrecognized rollback archive" in str(error), error
            else:
                raise AssertionError("unrecognized archive accepted")
        assert not (root / "unpacked").exists()
    print("Rollback selection and pre-extraction digest refusal passed")


if __name__ == "__main__":
    main()
