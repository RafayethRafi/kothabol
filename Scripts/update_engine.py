#!/usr/bin/env python3
"""Engine/native/ is an exact copy of the TinyASR engine's source, without its models and web demo.

    Scripts/update_engine.py            checks the copy against the commit in Engine/native/REVISION
    Scripts/update_engine.py COMMIT     replaces it with another commit's (all 40 digits)
"""

import hashlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPOSITORY = "https://github.com/dkaraush/tinyasr"
NATIVE = Path(__file__).resolve().parents[1] / "Engine" / "native"
REVISION = NATIVE / "REVISION"
KEPT = ("Cargo.toml", "LICENSE", "README.md", "include", "src")


def blob(data):
    """The name git gives to a file's content."""
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def main():
    commit = sys.argv[1] if len(sys.argv) > 1 else REVISION.read_text("utf-8").strip()
    with tempfile.TemporaryDirectory() as folder:

        def git(*arguments):
            return subprocess.run(["git", "-C", folder, *arguments], check=True, stdout=subprocess.PIPE).stdout

        # only the list of files is fetched, not the models (over 1 GB)
        git("init", "--quiet")
        git("remote", "add", "origin", REPOSITORY)
        git("fetch", "--quiet", "--depth", "1", "--filter=blob:none", "origin", commit)
        listed = git("ls-tree", "-r", "-z", "FETCH_HEAD", "--", *KEPT).decode().split("\0")
        wanted = {line.split("\t")[1]: line.split()[2] for line in listed if line}
        if len(sys.argv) > 1:
            git("checkout", "--quiet", "FETCH_HEAD", "--", *KEPT)
            for name in ("include", "src"):
                shutil.rmtree(NATIVE / name, ignore_errors=True)
            for path in wanted:
                (NATIVE / path).parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(Path(folder) / path, NATIVE / path)
            REVISION.write_text(f"{commit}\n", "utf-8")
    here = [p for name in KEPT for p in [NATIVE / name, *(NATIVE / name).rglob("*")] if p.is_file()]
    found = {p.relative_to(NATIVE).as_posix(): blob(p.read_bytes()) for p in here if not p.name.startswith("._")}
    if found != wanted:
        sys.exit(f"Engine/native/ differs from {commit}: {sorted({k for k, _ in found.items() ^ wanted.items()})}")
    print(f"Engine/native/ is {REPOSITORY} at {commit}: {len(wanted)} files")


if __name__ == "__main__":
    main()
