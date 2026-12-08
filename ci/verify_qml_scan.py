"""Qt 6.10 qmlimportscanner reports parse errors on stderr but can exit 0.
Reject project QML parser diagnostics even after successful CMake configuration.
"""
import re
import sys
from pathlib import Path

# Format emitted by Qt 6.10.2: /path/to/file.qml:112:Unexpected token `;'
DIAGNOSTIC = re.compile(r'(?im)^.*?\.(?:qml|js|mjs):\d+:(?:\d+:)?[^\r\n]+')


def verify(log):
    errors = DIAGNOSTIC.findall(log)
    if errors:
        raise SystemExit('QML import scan failed; refusing to ship broken Lab:\n' + '\n'.join(dict.fromkeys(errors)))
    print('QML configure log: no parser diagnostics.')


if __name__ == '__main__':
    verify(Path(sys.argv[1]).read_text(errors='replace'))
