#!/usr/bin/env python3
"""Sign a release's appcast and archive without putting private keys in arguments/logs."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
ACCOUNT = "com.local.ghostbar.superbuffed.updates"
REPOSITORY = "3xecutablefile/ghostbar-superbuffed"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dmg", type=Path, required=True)
    parser.add_argument("--version", required=True)
    args = parser.parse_args()
    version = args.version
    if len(version.split(".")) != 3 or not all(value.isdigit() for value in version.split(".")):
        raise RuntimeError("Invalid release version")
    dmg = args.dmg.resolve()
    if not dmg.is_file():
        raise RuntimeError("Release archive not found")
    subprocess.run(["python3", str(ROOT / "scripts/prepare_sparkle.py")], check=True)
    tools = ROOT / ".build/sparkle-tools/bin"
    secret = os.environ.get("SPARKLE_PRIVATE_KEY")
    environment = {key: value for key, value in os.environ.items() if key != "SPARKLE_PRIVATE_KEY"}
    signing = ["--ed-key-file", "-"] if secret else ["--account", ACCOUNT]
    key_input = (secret.strip() + "\n").encode() if secret else None
    # One current release per feed. Older releases stay published on GitHub.
    with tempfile.TemporaryDirectory(prefix="update-feed-", dir=ROOT / ".build") as temporary:
        stage = Path(temporary)
        os.link(dmg, stage / dmg.name)
        command = [str(tools / "generate_appcast"), *signing, "--maximum-deltas", "0",
                   "--download-url-prefix", f"https://github.com/{REPOSITORY}/releases/download/v{version}/",
                   "--link", f"https://github.com/{REPOSITORY}", str(stage)]
        subprocess.run(command, input=key_input, env=environment, check=True, timeout=180)
        feed = stage / "appcast.xml"
        if not feed.is_file():
            raise RuntimeError("Sparkle did not generate appcast.xml")
        subprocess.run([str(tools / "sign_update"), *signing, "--verify", str(feed)],
                       input=key_input, env=environment, check=True, timeout=30)
        shutil.copyfile(feed, dmg.parent / "appcast.xml")
    print("Signed update feed generated and verified")


if __name__ == "__main__":
    main()
