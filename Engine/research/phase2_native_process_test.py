#!/usr/bin/env python3
"""Run native Rust Phase-2 research peers as separate processes.

Checks independent process transport and certified replay of ONE fixed
research height, not multi-round safety or production network finality.
Usage: python3 research/phase2_native_process_test.py target/debug/spider-bft-phase2-peer
"""
from __future__ import annotations

import argparse
import concurrent.futures
from pathlib import Path
from loopback_test_ports import allocate_group, require_no_quorum_exit
import subprocess
import tempfile
import time


def select_base_port() -> int:
    return allocate_group()


def exercise(binary: Path, participants: tuple[int, ...], expected_success: bool) -> None:
    base = select_base_port()
    with tempfile.TemporaryDirectory(prefix="spider-phase2-native-") as temp:
        procs = []
        try:
            for index in participants:
                procs.append(subprocess.Popen(
                    [str(binary), str(index), str(base), temp],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    text=True,
                ))
            fingerprints = set()
            with concurrent.futures.ThreadPoolExecutor(max_workers=len(procs)) as pool:
                futures = [pool.submit(p.communicate, timeout=29) for p in procs]
                results = [future.result() for future in futures]
            for index, proc, (out, err) in zip(participants, procs, results):
                success = proc.returncode == 0 and "CERTIFIED_LEDGER_COMMIT" in out
                proof = Path(temp) / f"validator-{index}" / "certified" / "00000000000000000001.json"
                if expected_success and success and not proof.is_file():
                    raise AssertionError(f"validator {index} reported commit without durable evidence file")
                if expected_success and success:
                    evidence = __import__("json").loads(proof.read_text(encoding="utf-8"))
                    block = evidence["proposal"]["block"]
                    fingerprints.add((block["hash"], block["state_root"], block["height"]))
                if not expected_success:
                    require_no_quorum_exit(index, proc.returncode, out, err)
                if not expected_success and proof.exists():
                    raise AssertionError(f"validator {index} wrote an unjustified certified block")
                if success != expected_success:
                    raise AssertionError(
                        f"validator {index}: success={success}, expected={expected_success}, "
                        f"rc={proc.returncode}\nstdout={out[-1600:]}\nstderr={err[-1600:]}"
                    )
            if expected_success and len(fingerprints) != 1:
                raise AssertionError(f"validator evidence disagreed: {fingerprints}")
        finally:
            for proc in procs:
                if proc.poll() is None:
                    proc.kill()
            for proc in procs:
                proc.wait(timeout=3)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path, help="built native Rust research executable")
    args = parser.parse_args()
    binary = args.binary.resolve(strict=True)
    if not binary.is_file():
        raise SystemExit("missing native Rust research executable")
    start = time.monotonic()
    exercise(binary, (0, 1, 2, 3), True)
    exercise(binary, (0, 1), False)
    print(f"PASS: 4 Rust processes independently commit one evidenced block; 2/4 cannot, {time.monotonic()-start:.1f}s")
    print("SCOPE: one localhost research height with public keys; not production consensus")


if __name__ == "__main__":
    main()
