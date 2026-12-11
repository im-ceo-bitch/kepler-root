#!/usr/bin/env python3
"""Read-only inventory. Comparison does not authorize replacing the embedded Engine."""
from pathlib import Path
import argparse
import hashlib
import json
import contextlib
import sys
from verify_engine_snapshot import check

ROOT = Path(__file__).resolve().parents[1]
ROOT_ONLY = {'src/bin/spider-root-validate.rs', 'tests/mainnet_domain_guard.rs'}


def compare(upstream, root=ROOT):
    with contextlib.redirect_stdout(sys.stderr):
        check(root=root)
    upstream = Path(upstream).resolve()
    if not (upstream/'Cargo.toml').is_file() or not (upstream/'docs/MONETARY_POLICY_1.0.json').is_file():
        raise ValueError('expected extracted Blockchain source')
    pin = json.loads((root/'ci/engine_snapshot.json').read_text())['files']
    def digest(path): return hashlib.sha256(path.read_bytes()).hexdigest()
    entries = {'matching': [], 'different': [], 'missing_upstream': [], 'root_only': [], 'new_upstream_source': []}
    for name, expected in sorted(pin.items()):
        path = upstream/name
        if name in ROOT_ONLY: entries['root_only'].append(name)
        elif not path.is_file() or path.is_symlink(): entries['missing_upstream'].append(name)
        elif digest(path) == expected: entries['matching'].append(name)
        else: entries['different'].append({'path': name, 'root_sha256': expected, 'upstream_sha256': digest(path)})
    for folder in ('src', 'tests', 'testnet', 'research/native_mtls'):
        for path in sorted((upstream/folder).rglob('*')):
            if path.is_file() and not path.is_symlink() and path.suffix in {'.rs','.py','.sh','.json','.toml'} and '__pycache__' not in path.parts and 'target' not in path.parts:
                name = path.relative_to(upstream).as_posix()
                if name not in pin: entries['new_upstream_source'].append(name)
    return {'schema': 1, 'status': 'COMPARISON_ONLY', 'production_authorized': False,
            'policy_equal': digest(upstream/'docs/MONETARY_POLICY_1.0.json') == pin['docs/MONETARY_POLICY_1.0.json'],
            'counts': {k: len(v) for k,v in entries.items()}, **entries}


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('upstream',type=Path)
    args=parser.parse_args()
    print(json.dumps(compare(args.upstream),indent=2))
