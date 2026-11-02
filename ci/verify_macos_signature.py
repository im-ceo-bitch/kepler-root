"""Fail closed if a macOS archive loses the App Sandbox entitlement.

The plist on disk is not sufficient: App Store Connect verifies the
entitlements embedded in the executable's *code signature* (ITMS-90296).
"""
from __future__ import annotations

import plistlib
import subprocess
import sys
from pathlib import Path

REQUIRED = {
    'com.apple.security.app-sandbox': True,
    'com.apple.security.network.client': True,
}


def verify(app: Path) -> None:
    app = app.resolve()
    executable = app / 'Contents' / 'MacOS' / 'SpyderRoot'
    if not executable.is_file():
        raise RuntimeError(f'Missing macOS executable: {executable}')

    proc = subprocess.run(
        ['codesign', '--display', '--entitlements', '-', '--xml', str(executable)],
        capture_output=True, check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError('macOS executable has no readable code-signing entitlements: '
                           + proc.stderr.decode('utf-8', 'replace')[-900:])
    try:
        # `codesign --entitlements -` writes plist bytes to stdout.
        entitlements = plistlib.loads(proc.stdout)
    except (ValueError, plistlib.InvalidFileException) as exc:
        raise RuntimeError('Unable to parse signed entitlements; refusing to upload') from exc
    for key, expected in REQUIRED.items():
        if entitlements.get(key) is not expected:
            raise RuntimeError(f'Mac executable signature missing {key}=true; refusing to upload')
    subprocess.run(['codesign', '--verify', '--strict', '--verbose=2', str(app)],
                   check=True, capture_output=True)
    print('Signed macOS executable contains App Sandbox + network client entitlements.')


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit('Usage: python3 ci/verify_macos_signature.py /path/to/SpyderRoot.app')
    try:
        verify(Path(sys.argv[1]))
    except (OSError, RuntimeError, subprocess.CalledProcessError) as exc:
        print(f'::error::{exc}', file=sys.stderr)
        raise SystemExit(1)
