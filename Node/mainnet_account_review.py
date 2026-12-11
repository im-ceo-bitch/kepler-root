"""Operator-published OFFLINE M-01 review, never a live balance or authority.
No remote execution or remote import. The local Root OS account is trusted.
The separate Blockchain verifier and all inputs must be independently pinned.
Separate native commands are required for legacy and signed-funded rehearsals.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import tempfile
import time

CAP = 2 * 1024 * 1024
MAX_SUPPLY = 9_999_999_999_000_000_000
GENESIS = 7_499_999_999_250_000_000
RESERVE = MAX_SUPPLY - GENESIS
HEX = re.compile(r'[0-9a-f]{64}')
CHAIN = re.compile(r'spider-mainnet-v1-[0-9a-f]{64}')
ADDRESS = re.compile(r'spider1[023456789acdefghjklmnpqrstuvwxyz]{38}')
AMOUNT = re.compile(r'0|[1-9][0-9]{0,19}')
FLAGS = ('live_issuance_authorized', 'transfer_enabled', 'live_balance_available')
NUMBERS = ('timestamp_ms', 'balance_atomic', 'vesting_locked_atomic', 'bonded_atomic',
           'model_available_atomic', 'nonce', 'issued_atomic', 'unpaid_reward_pool_atomic', 'max_supply_atomic')
FIELDS = {'schema', 'status', 'asset', 'decimals', 'checkpoint', 'address', *FLAGS, *NUMBERS}
INPUT_NAMES = ('candidate', 'proofs', 'policy', 'history', 'checkpoint')
REPORT = 'mainnet-account-review.json'
MODES = {
    'legacy': ('--secured-wallet-view', 'LEGACY_SECURED_REHEARSAL_ONLY', 'OFFLINE_SECURED_REHEARSAL_ONLY'),
    'signed-funded': ('--signed-funded-wallet-view', 'SIGNED_FUNDED_REHEARSAL_ONLY', 'OFFLINE_SIGNED_FUNDED_REHEARSAL_ONLY'),
}


def parse(raw):
    def unique(pairs):
        obj = {}
        for key, value in pairs:
            if key in obj:
                raise ValueError('duplicate JSON key')
            obj[key] = value
        return obj
    def invalid(_):
        raise ValueError('invalid JSON constant')
    return json.loads(raw.decode('utf-8'), object_pairs_hook=unique, parse_constant=invalid)


def read_regular(path, cap, private=False):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, 'rb') as stream:
        meta = os.fstat(stream.fileno())
        if not stat.S_ISREG(meta.st_mode) or meta.st_size > cap:
            raise ValueError('invalid file')
        if private and (meta.st_uid != os.getuid() or meta.st_mode & 0o077):
            raise ValueError('review must be private and owned by service user')
        raw = stream.read(cap + 1)
        if len(raw) > cap:
            raise ValueError('file exceeds limit')
        return raw


def pinned(path, expected, cap=CAP):
    raw = read_regular(path, cap)
    if not isinstance(expected, str) or not HEX.fullmatch(expected) or hashlib.sha256(raw).hexdigest() != expected:
        raise ValueError('independent SHA-256 pin mismatch')
    return raw


def number(value):
    if not isinstance(value, str) or not AMOUNT.fullmatch(value) or int(value) > 2**64 - 1:
        raise ValueError('invalid atomic integer')
    return int(value)


def checkpoint(value):
    if (not isinstance(value, dict) or set(value) != {'chain_id', 'genesis_hash', 'height', 'tip', 'state_root'}
        or not isinstance(value['chain_id'], str) or not CHAIN.fullmatch(value['chain_id'])
        or type(value['height']) is not int or not 0 <= value['height'] <= 1024
        or any(not isinstance(value[k], str) or not HEX.fullmatch(value[k]) for k in ('genesis_hash', 'tip', 'state_root'))):
        raise ValueError('invalid checkpoint')
    return value


def validate_view(view):
    if (not isinstance(view, dict) or set(view) != FIELDS or type(view['schema']) is not int or view['schema'] != 1
        or view['status'] not in {v[2] for v in MODES.values()} or view['asset'] != 'SPD' or type(view['decimals']) is not int or view['decimals'] != 9
        or any(view[k] is not False for k in FLAGS) or not isinstance(view['address'], str) or not ADDRESS.fullmatch(view['address'])):
        raise ValueError('unexpected verifier scope')
    checkpoint(view['checkpoint'])
    n = {k: number(view[k]) for k in NUMBERS}
    if (n['max_supply_atomic'] != MAX_SUPPLY or not GENESIS <= n['issued_atomic'] <= MAX_SUPPLY
        or n['unpaid_reward_pool_atomic'] > n['issued_atomic'] - GENESIS or n['balance_atomic'] > n['issued_atomic'] - n['unpaid_reward_pool_atomic']
        or n['vesting_locked_atomic'] + n['bonded_atomic'] + n['model_available_atomic'] != n['balance_atomic']
        or n['timestamp_ms'] == 0):
        raise ValueError('inconsistent monetary view')
    return view


def validate_report(report):
    if (not isinstance(report, dict) or set(report) != {'schema', 'mode', 'published_at', 'verifier_sha256', 'input_sha256', 'view'}
        or type(report['schema']) is not int or report['schema'] != 1 or report['mode'] not in {v[1] for v in MODES.values()}
        or type(report['published_at']) is not int or not 0 < report['published_at'] <= 2**53 - 1
        or not isinstance(report['verifier_sha256'], str) or not HEX.fullmatch(report['verifier_sha256'])
        or not isinstance(report['input_sha256'], dict) or set(report['input_sha256']) != set(INPUT_NAMES)
        or any(not isinstance(v, str) or not HEX.fullmatch(v) for v in report['input_sha256'].values())):
        raise ValueError('invalid review report')
    validate_view(report['view'])
    if not any(report['mode'] == m[1] and report['view']['status'] == m[2] for m in MODES.values()):
        raise ValueError('review mode mismatch')
    return report


def load_review(home):
    """Fail closed, no side effects, no process execution during status polling."""
    try:
        return validate_report(parse(read_regular(Path(home) / REPORT, 32 * 1024, private=True)))
    except (OSError, ValueError, TypeError, KeyError, RecursionError):
        return None


def publish(home, binary, pins, paths, address, trusted_max_ms, mode="signed-funded"):
    if (mode not in MODES or set(paths) != set(INPUT_NAMES) or set(pins) != {*INPUT_NAMES, 'verifier'}
        or not ADDRESS.fullmatch(address) or type(trusted_max_ms) is not int or not 0 < trusted_max_ms <= 2**64 - 1):
        raise ValueError('invalid operator parameters')
    command, report_mode, view_status = MODES[mode]
    home = Path(home).resolve(strict=True)
    meta = home.stat()
    if not stat.S_ISDIR(meta.st_mode) or meta.st_uid != os.getuid() or meta.st_mode & 0o077:
        raise ValueError('Root data directory must be private')
    program = pinned(binary, pins['verifier'], 128 * 1024 * 1024)
    inputs = {name: pinned(paths[name], pins[name]) for name in INPUT_NAMES}
    expected = checkpoint(parse(inputs['checkpoint']))
    # Snapshot bytes before execution: the verifier cannot consume files swapped
    # between the hash check and invocation. A trusted executable is required.
    with tempfile.TemporaryDirectory(prefix='spyder-review-') as tmp:
        work = Path(tmp)
        exe = work / 'verifier'
        exe.write_bytes(program)
        exe.chmod(0o700)
        for name, raw in inputs.items():
            (work / name).write_bytes(raw)
        cmd = [str(exe), str(work/'candidate'), str(work/'proofs'), command,
               str(work/'policy'), str(work/'history'), str(trusted_max_ms), str(work/'checkpoint'), address]
        # The pinned binary is trusted local code. No shell, no server input.
        result = subprocess.run(cmd, cwd=work, capture_output=True, timeout=60, check=True)
        if len(result.stdout) > 32 * 1024:
            raise ValueError('verifier output too large')
        lines = result.stdout.splitlines()
        if len(lines) != 2 or not lines[0].startswith(b'OFFLINE_CANDIDATE_VERIFIED '):
            raise ValueError('unexpected verifier output')
        view = validate_view(parse(lines[1]))
    if view['status'] != view_status or view['checkpoint'] != expected or view['address'] != address or number(view['timestamp_ms']) > trusted_max_ms:
        raise ValueError('verifier output differs from operator pins')
    report = validate_report({'schema': 1, 'mode': report_mode, 'published_at': int(time.time()),
                              'verifier_sha256': pins['verifier'], 'input_sha256': {k: pins[k] for k in INPUT_NAMES}, 'view': view})
    # The previous successful report survives any failed review or interrupted write.
    fd, name = tempfile.mkstemp(prefix='.mainnet-review-', dir=home)
    try:
        with os.fdopen(fd, 'wb') as stream:
            stream.write(json.dumps(report, sort_keys=True).encode('utf-8'))
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(name, home / REPORT)
        dirfd = os.open(home, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(dirfd)
        finally:
            os.close(dirfd)
    finally:
        if os.path.exists(name):
            os.unlink(name)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--mode', choices=sorted(MODES), default='signed-funded')
    parser.add_argument('--home', type=Path, required=True)
    parser.add_argument('--verifier', type=Path, required=True)
    parser.add_argument('--verifier-sha256', required=True)
    for name in INPUT_NAMES:
        parser.add_argument('--'+name, type=Path, required=True)
        parser.add_argument('--'+name+'-sha256', required=True)
    parser.add_argument('--address', required=True)
    parser.add_argument('--trusted-max-ms', type=int, required=True)
    args = parser.parse_args()
    pins = {name: getattr(args, name+'_sha256') for name in (*INPUT_NAMES, 'verifier')}
    paths = {name: getattr(args, name) for name in INPUT_NAMES}
    try:
        publish(args.home, args.verifier, pins, paths, args.address, args.trusted_max_ms, args.mode)
    except (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError) as exc:
        parser.exit(1, f'Review rejected ({type(exc).__name__}); no activation performed.\n')
    print('OFFLINE_REHEARSAL_REVIEW_PUBLISHED; no live balance or issuance authorized')


if __name__ == '__main__':
    main()
