#!/usr/bin/env python3
"""Verify the reviewed Spider Chain source snapshot embedded into Spyder Root.

This is a drift detector, NOT a network/security attestation. Unlike a Git SHA,
its locally stored manifest can be changed by a patch author; review both.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SNAPSHOT = ROOT / "ci" / "engine_snapshot.json"
ENGINE = ROOT / "Engine"


def check(root: Path = ROOT, upstream: Path | None = None) -> int:
    root = Path(root).resolve()
    engine = root / "Engine"
    document = json.loads((root / "ci/engine_snapshot.json").read_text())
    if document.get("schema") != 1 or document.get("chain_version") != "0.5.2":
        raise AssertionError("invalid pinned engine snapshot version")
    files = document.get("files")
    if not isinstance(files, dict) or len(files) < 80:
        raise AssertionError("empty or incomplete snapshot")
    # Runtime source cannot be silently introduced outside the reviewed pin.
    root_only = {"src/bin/spider-root-validate.rs", "tests/mainnet_domain_guard.rs"}
    for folder in ("src", "tests", "testnet"):
        for candidate in (engine / folder).rglob("*"):
            if candidate.is_file() and candidate.suffix in {".rs", ".py", ".sh", ".json"} and "__pycache__" not in candidate.parts:
                relative = candidate.relative_to(engine).as_posix()
                if relative not in files:
                    raise AssertionError(f"unpinned engine source: {relative}")
    for relative, expected in sorted(files.items()):
        # Reject unsafe manifest paths; neither .github nor secrets may enter the snapshot.
        part = Path(relative)
        if part.is_absolute() or ".." in part.parts or relative != part.as_posix():
            raise AssertionError(f"unsafe path in snapshot: {relative}")
        if not isinstance(expected, str) or len(expected) != 64:
            raise AssertionError(f"bad sha256 entry for {relative}")
        target = engine / part
        if not target.is_file() or target.is_symlink():
            raise AssertionError(f"missing/unsafe embedded blockchain file: {relative}")
        actual = hashlib.sha256(target.read_bytes()).hexdigest()
        if actual != expected:
            raise AssertionError(f"embedded blockchain drift: {relative}")
        if upstream is not None and relative not in root_only:
            source = upstream / part
            if not source.is_file() or source.is_symlink() or source.read_bytes() != target.read_bytes():
                raise AssertionError(f"upstream blockchain mismatch: {relative}")
    if not (engine / "src/bin/spider-root-validate.rs").is_file():
        raise AssertionError("Root-only genesis validator must be preserved")
    print(f"PASS: {len(files)} pinned Spider Chain files and Root native validator present")
    return len(files)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--upstream", type=Path, help="optional extracted kepler-blockchain-main directory")
    opts = parser.parse_args()
    check(upstream=opts.upstream)
