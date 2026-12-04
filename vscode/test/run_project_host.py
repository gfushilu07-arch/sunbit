"""Exercise the editor project commands and native breakpoints in isolated VS Code windows."""
import argparse
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

EXTENSION = Path(__file__).resolve().parents[1]


def run(args, root, restricted):
    folders = ["project one", "project two"]
    for name in folders:
        (root / name).mkdir(parents=True)
    profile = root / "profile"
    user = profile / "User"
    user.mkdir(parents=True)
    (user / "settings.json").write_text(json.dumps({
        "security.workspace.trust.startupPrompt": "never",
        "extensions.autoUpdate": False,
        "telemetry.telemetryLevel": "off",
    }))
    workspace = root / "projects.code-workspace"
    workspace.write_text(json.dumps({
        "folders": [{"path": name} for name in folders],
        "settings": {"debug.saveBeforeStart": "none", "goose.compilerPath": "" if restricted else str(args.bit), "goose.entryFile": "solo.goose",
                     "goose.checkOnSave": restricted, "goose.useLanguageServer": restricted,
                     "lldb-dap.executable-path": str(args.lldb_dap)},
    }))
    command = [args.editor, "--user-data-dir", profile, "--extensions-dir", root / "extensions",
               "--disable-updates", "--skip-welcome", "--skip-release-notes",
               f"--extensionDevelopmentPath={EXTENSION}",
               f"--extensionDevelopmentPath={args.lldb_extension}",
               f"--extensionTestsPath={EXTENSION / 'test' / 'project-host.js'}", workspace]
    if not restricted:
        command.insert(1, "--disable-workspace-trust")
    subprocess.run(command, check=True, timeout=240, env={
        **os.environ, "GOOSE_TEST_COMPILER": str(args.bit), "SUNBIT_TEST_RESTRICTED": str(int(restricted)),
    })


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for flag, help_text in [("editor", "VS Code application executable"), ("bit", "Sunbit compiler"),
                            ("lldb-dap", "LLVM debug adapter executable"),
                            ("lldb-extension", "LLVM LLDB DAP extension directory containing package.json")]:
        parser.add_argument("--" + flag, type=lambda value: Path(value).resolve(strict=True), required=True, help=help_text)
    args = parser.parse_args()
    with TemporaryDirectory(prefix="sunbit-editor-") as work:
        for restricted in [False, True]:
            run(args, Path(work) / ("restricted" if restricted else "trusted"), restricted)
