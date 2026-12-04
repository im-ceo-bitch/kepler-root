"""Offline compatibility verifier for recovery from the shipped v1 client.

The local operator supplies a fresh random challenge as the owner field in
v1's device proof. It is deliberately NOT a real owner key. Verification
never calls the API, changes the binding, or touches the live database.
"""
import argparse
import json
import re
import time
from pathlib import Path

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from service import device_proof_message


def is_hex(value, size):
    return isinstance(value, str) and re.fullmatch(f"[0-9a-f]{{{size}}}", value) is not None


def verify(challenge, proof, now):
    if not isinstance(challenge, dict) or set(challenge) != {"challenge", "issued", "server_id", "public_key"}:
        raise ValueError("invalid local challenge")
    if not isinstance(proof, dict) or set(proof) != {"public_key", "timestamp", "nonce", "signature"}:
        raise ValueError("invalid proof fields")
    context, issued = challenge["challenge"], challenge["issued"]
    server, key = challenge["server_id"], challenge["public_key"]
    if not (is_hex(context, 64) and is_hex(server, 32) and is_hex(key, 64) and context != key):
        raise ValueError("invalid local challenge context")
    stamp = proof["timestamp"]
    if (type(issued) is not int or type(stamp) is not int or not 0 <= now - issued <= 3600
            or not issued <= stamp <= now + 30 or now - stamp > 300):
        raise ValueError("expired or premature proof")
    if proof["public_key"] != key or not is_hex(proof["nonce"], 32) or not is_hex(proof["signature"], 128):
        raise ValueError("wrong key or malformed proof")
    message = device_proof_message(server, context, key, stamp, proof["nonce"])
    try:
        Ed25519PublicKey.from_public_bytes(bytes.fromhex(key)).verify(bytes.fromhex(proof["signature"]), message)
    except InvalidSignature:
        raise ValueError("invalid recovery signature") from None
    return key


def load_json(path):
    def reject_duplicates(pairs):
        result = dict(pairs)
        if len(result) != len(pairs):
            raise ValueError("duplicate JSON fields")
        return result

    with path.open("rb") as f:
        raw = f.read(2049)
    if len(raw) > 2048:
        raise ValueError("proof exceeds size limit")
    return json.loads(raw, object_pairs_hook=reject_duplicates)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("challenge", type=Path)
    parser.add_argument("proof", type=Path)
    args = parser.parse_args()
    try:
        verify(load_json(args.challenge), load_json(args.proof), int(time.time()))
    except (ValueError, OSError) as exc:
        parser.exit(1, f"Recovery verification failed: {exc}\n")
    print("Recovery signature verified; no server state changed.")


if __name__ == "__main__":
    main()
