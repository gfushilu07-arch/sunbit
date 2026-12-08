"""Exercise public index grants, publication and withdrawal with real SSH signatures."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from check_registry import check


def exercise(root, bit, index_format):
    repo = root / "index"
    served = root / "public.git"
    scripts = Path(__file__).resolve().parents[1] / "scripts"
    repo.mkdir()
    env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
    def git(*args):
        return subprocess.check_output(["git", "-C", repo, *args], env=env, text=True).strip()

    def identity(name):
        path = root / name
        subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(path)], check=True)
        return path

    def grant(name, key):
        (repo / "publishers" / (name + ".allowed")).write_text(
            'publisher namespaces="git" ' + key.with_suffix(".pub").read_text(), encoding="utf-8")

    def commit(key=None):
        git("add", ".")
        signing = ["-c", "gpg.format=ssh", "-c", f"user.signingkey={key}"] if key else []
        git(*signing, "commit", "-qm", "submission", *(["-S"] if key else []))
        return git("rev-parse", "HEAD")

    def denied(base, reason):
        try:
            check(repo, "HEAD", base, public=True)
        except ValueError as error:
            assert reason in str(error), error
        else:
            raise AssertionError("unauthorized registry edit accepted")
        pushed = subprocess.run(["git", "-C", repo, "push", str(served), "HEAD:refs/heads/main"],
                                capture_output=True, env=env)
        assert pushed.returncode and reason.encode() in pushed.stderr, pushed.stderr
        assert git("--git-dir", str(served), "rev-parse", "main") == base
        git("reset", "--hard", base)

    git("init", "-q", "--template=", f"--object-format={index_format}", "-b", "main")
    git("config", "user.name", "Same Display Name")
    git("config", "user.email", "same@example.invalid")
    admin, alice, bob = (identity(name) for name in ("admin", "alice", "bob"))
    (repo / "registry.json").write_text('{"format":1}\n')
    (repo / "publishers").mkdir()
    grant("_registry", admin)
    base = commit()
    subprocess.run(["git", "init", "-q", "--bare", "--template=", f"--object-format={index_format}", "-b", "main", served],
                   env=env, check=True)
    git("push", "-q", str(served), "HEAD:refs/heads/main")
    hooks = served / "hooks"
    hooks.mkdir(exist_ok=True)
    shutil.copyfile(scripts / "check_registry.py", hooks / "check_registry.py")
    shutil.copyfile(scripts / "public_registry_pre_receive.py", hooks / "pre-receive")
    (hooks / "pre-receive").chmod(0o755)
    grant("example", alice)
    commit(bob)
    denied(base, "not authorized")
    grant("example", alice)
    grant("other", bob)
    tip = commit(admin)
    assert check(repo, tip, base, public=True) == (0, 0)
    git("push", "-q", str(served), "HEAD:refs/heads/main")
    base = tip
    source = root / "source"
    source.mkdir()
    subprocess.run(["git", "-C", source, "init", "-q", "--template=", "--object-format=sha1"], check=True, env=env)
    (source / "example.goose").write_text("namespace example;\nfn value() -> i64 { return 17; }\n")
    subprocess.run(["git", "-C", source, "add", "."], check=True, env=env)
    subprocess.run(["git", "-C", source, "-c", "user.name=Publisher", "-c", "user.email=test@example.invalid",
                    "commit", "-qm", "library"], check=True, env=env)
    oid = subprocess.check_output(["git", "-C", source, "rev-parse", "HEAD"], text=True).strip()
    record = repo / "packages/example/1.0.0.json"
    release = dict(name="example", version="1.0.0", url="https://example.org/team/lib.git",
                   objectFormat="sha1", commit=oid)
    def publish(key, source=None):
        record.parent.mkdir(parents=True, exist_ok=True)
        record.write_text(json.dumps({**release, "url": source or release["url"]}))
        return commit(key)

    publish(None)
    denied(base, "SSH-signed")
    publish(bob)
    denied(base, "not authorized")
    other = repo / "packages/other/1.0.0.json"
    other.parent.mkdir(parents=True)
    other.write_text(json.dumps({**release, "name": "other"}))
    publish(alice)
    denied(base, "signature not authorized for other")
    for url in ("file:///tmp/private", "https://example.org:70000/lib.git", "https://example.org/lib.git?"):
        publish(alice, url)
        denied(base, "HTTPS")
    grant("example", bob)
    publish(bob)
    denied(base, "separate publisher grants")
    tip = publish(alice)
    assert check(repo, tip, base, public=True) == (1, 0)
    git("push", "-q", str(served), "HEAD:refs/heads/main")
    client = root / "consumer"
    client.mkdir()
    (client / "bit.project").write_text('format = 3;\nname = "client";\nentry = "main.goose";\n'
                                        'registries = [["public", "https://example.org/index.git"]];\n'
                                        'releases = [["example", "public", "^1.0.0"]];\n')
    (client / "main.goose").write_text("import example;\nfn main() { print(example::value()); }\n")
    # Route the two public URLs to real local Git repositories for this fixture.
    settings = dict(env, GIT_CONFIG_COUNT="2", GIT_ALLOW_PROTOCOL="file", SUNBIT_HOME=str(root / "cache"),
                    GIT_CONFIG_KEY_0=f"url.{served.as_uri()}.insteadOf", GIT_CONFIG_VALUE_0="https://example.org/index.git",
                    GIT_CONFIG_KEY_1=f"url.{source.as_uri()}.insteadOf", GIT_CONFIG_VALUE_1=release["url"])
    def consume(*args, offline=False):
        return subprocess.run([bit, *args], cwd=client, env={**settings, "GIT_ALLOW_PROTOCOL": "" if offline else "file"},
                              capture_output=True, timeout=90)
    consume("lock").check_returncode()
    locked = (client / "bit.lock").read_bytes()
    assert json.loads(locked)["packages"][0]["commit"] == oid
    base = tip
    publish(alice, "https://example.org/replacement")
    denied(base, "immutable release")
    marker = repo / "yanked/example/1.0.0.json"
    def withdraw(key):
        marker.parent.mkdir(parents=True, exist_ok=True)
        marker.write_text(json.dumps(dict(name="example", version="1.0.0")))
        return commit(key)

    withdraw(bob)
    denied(base, "not authorized")
    grant("example", bob)
    tip = commit(admin)
    assert check(repo, tip, base, public=True) == (1, 0)
    git("push", "-q", str(served), "HEAD:refs/heads/main")
    base = tip
    withdraw(alice)
    denied(base, "not authorized")
    assert check(repo, withdraw(bob), base, public=True) == (1, 1)
    git("push", "-q", str(served), "HEAD:refs/heads/main")
    result = consume("run", "--locked", "--offline", offline=True)
    assert result.returncode == 0 and result.stdout.splitlines() == [b"17"], result
    assert (client / "bit.lock").read_bytes() == locked
    (client / "bit.lock").unlink()
    result = consume("lock")
    assert result.returncode == 1 and b"no active release" in result.stderr and not (client / "bit.lock").exists(), result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    bit = parser.parse_args().exe.resolve()
    for index_format in ("sha1", "sha256"):
        with TemporaryDirectory() as tmp:
            exercise(Path(tmp).resolve(), bit, index_format)
    print("Public registry signed grants, releases and withdrawals passed for SHA-1 and SHA-256 indexes")
