#!/usr/bin/env python3
"""Prepare relocatable, hash-pinned CPython + Scrapling runtimes for Ghostbar.

Build-time only. Released apps never install dependencies or alter the user's Python.
"""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tarfile
import tempfile
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
LOCK = ROOT / "Sources/Ghostbar/Resources/Scrapling/requirements.lock"
CACHE = ROOT / ".build/scrapling-runtime"
DOWNLOADS = ROOT / ".build/scrapling-downloads"
RELEASE = "20261201"
PYTHON = "3.12.16"
ARCHIVES = {
    "arm64": ("aarch64", "0e261d16dc690890b864c7e4895dd353b2b90d53177822ad3c16c5949e1417c2", "macosx_11_0_arm64"),
    "x86_64": ("x86_64", "5f511089f588c511ed3c26bbbc1de5047dcbead229d2a715160f4dd159c0180e", "macosx_10_15_x86_64"),
}


def sha(path):
    with path.open("rb") as stream:
        digest = hashlib.sha256()
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
        return digest.hexdigest()


def download(arch):
    triplet, digest, _ = ARCHIVES[arch]
    name = f"cpython-{PYTHON}+{RELEASE}-{triplet}-apple-darwin-install_only.tar.gz"
    path = DOWNLOADS / name
    DOWNLOADS.mkdir(parents=True, exist_ok=True)
    if path.exists() and sha(path) == digest:
        return path
    url = f"https://github.com/astral-sh/python-build-standalone/releases/download/{RELEASE}/{name}"
    temporary = path.with_suffix(".download")
    try:
        with urllib.request.urlopen(url, timeout=30) as response, temporary.open("wb") as output:
            size = 0
            while True:
                data = response.read(1024 * 1024)
                if not data:
                    break
                size += len(data)
                if size > 128 * 1024 * 1024:
                    raise RuntimeError("Python archive exceeded the download limit")
                output.write(data)
        if sha(temporary) != digest:
            raise RuntimeError("Python archive checksum mismatch")
        temporary.replace(path)
    finally:
        temporary.unlink(missing_ok=True)
    return path


def unpack(archive, destination):
    with tarfile.open(archive) as source:
        # Support the Python 3.9 included with Apple's command-line tools as bootstrap.
        for member in source.getmembers():
            target = (destination / member.name).resolve()
            if destination.resolve() not in target.parents:
                raise RuntimeError("Unsafe archive path")
            if member.isdev() or member.isfifo():
                raise RuntimeError("Unsupported archive entry")
            if member.issym() or member.islnk():
                link = (target.parent / member.linkname).resolve() if member.issym() else (destination / member.linkname).resolve()
                if destination.resolve() not in link.parents:
                    raise RuntimeError("Unsafe archive link")
        source.extractall(destination)


def prepare(arch, bootstrap=None):
    target = CACHE / arch
    expected = {"python": PYTHON, "release": RELEASE, "archive_sha256": ARCHIVES[arch][1], "requirements_sha256": sha(LOCK)}
    marker = target / "ghostbar-runtime.json"
    if marker.exists() and json.loads(marker.read_text()) == expected and (target / "bin/python3.12").exists():
        return target
    CACHE.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="prepare-", dir=CACHE) as temporary:
        stage = Path(temporary)
        unpack(download(arch), stage)
        python_root = stage / "python"
        installer = bootstrap or python_root / "bin/python3.12"
        environment = {"PATH": "/usr/bin:/bin", "HOME": str(Path.home()), "LANG": "en_US.UTF-8", "PIP_CONFIG_FILE": os.devnull}
        subprocess.run([
            str(installer), "-I", "-m", "pip", "install", "--disable-pip-version-check", "--no-compile", "--no-deps",
            "--only-binary=:all:", "--require-hashes", "--platform", ARCHIVES[arch][2],
            "--implementation", "cp", "--python-version", "3.12", "--abi", "cp312", "--abi", "abi3",
            "--target", str(python_root / "lib/python3.12/site-packages"), "-r", str(LOCK),
        ], check=True, env=environment, timeout=300)
        # Do not ship caches/test suites or build-host configuration.
        for directory in list(python_root.rglob("__pycache__")):
            shutil.rmtree(directory)
        for relative in ["lib/python3.12/test", "lib/python3.12/idlelib", "lib/python3.12/tkinter"]:
            shutil.rmtree(python_root / relative, ignore_errors=True)
        (python_root / "ghostbar-runtime.json").write_text(json.dumps(expected, indent=2) + "\n")
        if target.exists():
            shutil.rmtree(target)
        python_root.replace(target)
    return target


def main():
    (ROOT / ".build").mkdir(exist_ok=True)
    lock_file = (ROOT / ".build/scrapling-runtime.lock").open("w")
    fcntl.flock(lock_file, fcntl.LOCK_EX)
    parser = argparse.ArgumentParser()
    parser.add_argument("--arch", action="append", choices=list(ARCHIVES))
    parser.add_argument("--destination", type=Path)
    args = parser.parse_args()
    native = "arm64" if platform.machine() == "arm64" else "x86_64"
    arches = list(dict.fromkeys(args.arch or [native]))
    # Use the native standalone interpreter to install wheels for either architecture.
    native_root = prepare(native)
    for arch in arches:
        root = native_root if arch == native else prepare(arch, native_root / "bin/python3.12")
        if args.destination:
            output = args.destination / arch
            output.parent.mkdir(parents=True, exist_ok=True)
            if output.exists():
                raise RuntimeError(f"Refusing to overwrite packaged runtime: {output}")
            shutil.copytree(root, output, symlinks=True)
        print(f"Scrapling runtime ready: {arch}")
    helper = ROOT / "Sources/Ghostbar/Resources/Scrapling/ghostbar_scrapling.py"
    result = subprocess.run([str(native_root / "bin/python3.12"), "-I", "-B", str(helper)],
                            input=b'{"mode":"health"}', stdout=subprocess.PIPE, check=True, timeout=15)
    if json.loads(result.stdout) != {"scrapling": "0.5.2"}:
        raise RuntimeError("Bundled Scrapling health check failed")


if __name__ == "__main__":
    main()
