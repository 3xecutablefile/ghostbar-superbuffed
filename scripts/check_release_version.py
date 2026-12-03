#!/usr/bin/env python3
"""Prevent reruns of old jobs from replacing the stable update feed."""
import re
import sys


def version(value):
    match = re.fullmatch(r"v?(\d{1,4})\.(\d{1,2})\.(\d{1,2})", value)
    if not match:
        raise ValueError("Stable release versions must use numeric major.minor.patch")
    return tuple(map(int, match.groups()))


def require_newer(proposed, current):
    if version(proposed) <= version(current):
        raise ValueError("This workflow is older than or equal to the latest stable release. Start a new workflow run instead of rerunning the old job.")


if __name__ == "__main__":
    try:
        require_newer(sys.argv[1], sys.argv[2])
    except (ValueError, IndexError) as error:
        raise SystemExit(str(error))
