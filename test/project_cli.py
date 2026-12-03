"""Exercise Sunbit project selection from outside the example source trees."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory


EXAMPLES = Path(__file__).resolve().parents[1] / "examples"


def check(bit, work):
    def run(*args, status=0):
        proc = subprocess.run([bit, *args], cwd=work, capture_output=True, text=True,
                              encoding="utf-8", env={**os.environ, "SUNBIT_HOME": str(work / "cache")})
        assert proc.returncode == status, (args, proc.returncode, proc.stdout, proc.stderr)
        return proc

    def manifest(name):
        return f'format = 1;\nname = "{name}";\nentry = "main.goose";\n'

    def example(name, paths=""):
        root = work / f"{name} project"
        shutil.copytree(EXAMPLES / name, root)
        path = root / "bit.project"
        config = manifest(name) + paths
        path.write_text(config, encoding="utf-8")
        run("check", "--offline", "--project", path.relative_to(work))
        run("check", "--offline", root / "main.goose")
        return root, path, config

    example("logq")
    root, path, config = example("packidx", 'paths = [["packindex", "packindex"], ["unused", "missing"]];\n')

    # The example originally declared the same path in its entry file. Now
    # only the manifest knows that its package lives outside the source tree.
    entry = root / "main.goose"
    original = entry.read_text(encoding="utf-8")
    assert 'import packindex from "./packindex";' in original
    entry.write_text(original.replace(' from "./packindex"', ''), encoding="utf-8")
    (root / "packindex").rename(work / "package source")
    config = config.replace('"packindex", "packindex"', '"packindex", "../package source"')
    path.write_text(config, encoding="utf-8")
    run("check", "--roundtrip", "--project", path)
    mixed = run("check", "--project", path, entry, status=1)
    assert "--project" in mixed.stderr and "input files" in mixed.stderr, mixed

    def invalid(contents, message, file, line=None):
        path.write_text(contents, encoding="utf-8")
        result = run("check", "--project", path, "--diagnostics", "json", status=1)
        diagnostics = json.loads(result.stdout)
        assert any(message in d["message"] and Path(d["file"]).resolve() == file.resolve()
                   and (line is None or d.get("line") == line) for d in diagnostics), diagnostics

    entry.write_text(original, encoding="utf-8")
    invalid(config, path.as_posix() + ":4", entry, 2)
    invalid(config.replace("main.goose", "absent.goose"), "absent.goose", path, 3)
    invalid(config.replace('["unused", "missing"]', '\n["packindex", "missing"]'),
            "duplicate package", path, 5)
    invalid(config.replace('"unused"', '"if"'), "invalid import name", path, 4)
    invalid(config.replace('format = 1', 'format = 2'), "format", path, 1)
    invalid(config.replace('name = "packidx";', ''), "missing project key name", path)
    invalid(config + 'entry = "extra";\n', "given twice", path, 5)
    invalid(config + '\0ignored = 0;', "NUL", path, 5)

    # Verify a transitive requirement relative to its own directory, including
    # its diagnostic when only the manifest (not the root source) declares it.
    (root / "modules").mkdir()
    entry.write_text("import .modules.reader;\nfn main() {}\n", encoding="utf-8")
    module = root / "modules/reader.goose"
    module.write_text('import packindex from "../../package source";\n', encoding="utf-8")
    path.write_text(config, encoding="utf-8")
    run("check", "--project", path)
    module.write_text('import packindex from "./other";\n', encoding="utf-8")
    invalid(config, path.as_posix() + ":4", module, 1)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        check(args.exe.resolve(), Path(tmp).resolve())
    print("Sunbit project CLI checks passed")
