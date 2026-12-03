#!/usr/bin/env python3
"""Fetch the pinned Sparkle framework and release-signing tools at build time."""
import hashlib
from pathlib import Path
import plistlib
import shutil
import tarfile
import tempfile
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
VERSION = "2.10.1"
DIGEST = "1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27"
DESTINATION = ROOT / ".build/sparkle-tools"
ARCHIVE = ROOT / ".build" / f"Sparkle-{VERSION}.tar.xz"


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def main():
    ARCHIVE.parent.mkdir(exist_ok=True)
    previous = DESTINATION / ARCHIVE.name
    if not ARCHIVE.exists() and previous.exists() and digest(previous) == DIGEST:
        shutil.copyfile(previous, ARCHIVE)
    if not ARCHIVE.exists() or digest(ARCHIVE) != DIGEST:
        url = f"https://github.com/sparkle-project/Sparkle/releases/download/{VERSION}/{ARCHIVE.name}"
        temporary = ARCHIVE.with_suffix(".download")
        try:
            with urllib.request.urlopen(url, timeout=30) as response, temporary.open("wb") as target:
                size = 0
                while True:
                    block = response.read(1024 * 1024)
                    if not block:
                        break
                    size += len(block)
                    if size > 128 * 1024 * 1024:
                        raise RuntimeError("Sparkle archive exceeds its download limit")
                    target.write(block)
            if digest(temporary) != DIGEST:
                raise RuntimeError("Sparkle archive checksum mismatch")
            temporary.replace(ARCHIVE)
        finally:
            temporary.unlink(missing_ok=True)
    info = DESTINATION / "Sparkle.framework/Resources/Info.plist"
    if info.exists() and plistlib.loads(info.read_bytes()).get("CFBundleShortVersionString") == VERSION:
        print(f"Sparkle {VERSION} ready")
        return
    with tempfile.TemporaryDirectory(prefix="sparkle-", dir=ARCHIVE.parent) as temporary:
        root = Path(temporary)
        with tarfile.open(ARCHIVE) as archive:
            for member in archive.getmembers():
                target = (root / member.name).resolve()
                if target != root and root not in target.parents:
                    raise RuntimeError("Unsafe Sparkle archive path")
                if member.isdev() or member.isfifo():
                    raise RuntimeError("Unsupported Sparkle archive entry")
                if member.issym() or member.islnk():
                    link = (target.parent / member.linkname).resolve() if member.issym() else (root / member.linkname).resolve()
                    if link != root and root not in link.parents:
                        raise RuntimeError("Unsafe Sparkle archive link")
            archive.extractall(root)
        if DESTINATION.exists():
            shutil.rmtree(DESTINATION)
        root.replace(DESTINATION)
    print(f"Sparkle {VERSION} ready")


if __name__ == "__main__":
    main()
