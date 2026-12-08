"""Fail before upload if the device Lab framework is missing its loader contract."""
import subprocess
import sys
from pathlib import Path


def verify(binary):
    binary = Path(binary)
    assert binary.is_file(), binary
    install = subprocess.check_output(['otool', '-D', str(binary)], text=True).splitlines()[1:]
    expected = '@rpath/SpyderLabKit.framework/SpyderLabKit'
    if expected not in [s.strip() for s in install]:
        raise SystemExit(f'Unexpected Lab install name: {install}')
    links = subprocess.check_output(['otool', '-L', str(binary)], text=True).splitlines()[1:]
    for line in links:
        lib = line.strip().split(' (', 1)[0]
        if lib and lib != expected and not lib.startswith(('/System/Library/Frameworks/', '/usr/lib/')):
            raise SystemExit(f'Lab dependency is not self-contained: {lib}')
    symbols = subprocess.check_output(['nm', '-gU', str(binary)], text=True)
    if not any(line.endswith(' _SpyderLabPresent') for line in symbols.splitlines()):
        raise SystemExit('Lab entry point SpyderLabPresent is not exported')
    if any(line.split()[-1:] == ['_main'] for line in symbols.splitlines()):
        raise SystemExit('Lab must not export an application main symbol')
    undefined = subprocess.check_output(['nm', '-u', str(binary)], text=True)
    if any(line.split()[-1:] == ['_main'] for line in undefined.splitlines()):
        raise SystemExit('Lab has an unresolved application main symbol')
    print('Lab framework: install name, system dependencies and exported entry point verified.')


if __name__ == '__main__':
    verify(sys.argv[1])
