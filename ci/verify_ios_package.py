"""Validate the shipped iOS framework metadata and matching debug symbols.

The CMake product is unsigned when prepared; stamping is permitted only on that
staging copy, before Xcode embeds it. Archive/upload verification is read-only.
"""
import argparse
import plistlib
import re
import subprocess
from pathlib import Path

NAME = 'SpyderLabKit'
IDENTIFIER = 'com.spyder.root.labkit'
VERSION = '1.0.0'
VERSION_PATTERN = re.compile(r'[0-9]+(?:\.[0-9]+){0,2}')
UUID_PATTERN = re.compile(r'^UUID: ([0-9A-Fa-f-]{36}) \(([^)]+)\)', re.MULTILINE)


def read_plist(path):
    with path.open('rb') as f:
        value = plistlib.load(f)
    if not isinstance(value, dict):
        raise ValueError(f'Not a plist dictionary: {path}')
    return value


def version(value, key):
    if not isinstance(value, str) or not VERSION_PATTERN.fullmatch(value):
        raise ValueError(f'Missing or invalid {key}: {value!r}')
    return value


def verify_framework(framework, expected_build=None):
    framework = Path(framework)
    info = read_plist(framework / 'Info.plist')
    for key, value in {'CFBundleIdentifier': IDENTIFIER, 'CFBundleExecutable': NAME,
                       'CFBundlePackageType': 'FMWK'}.items():
        if info.get(key) != value:
            raise ValueError(f'Invalid {key}: {info.get(key)!r}; expected {value!r}')
    short = version(info.get('CFBundleShortVersionString'), 'CFBundleShortVersionString')
    build = version(info.get('CFBundleVersion'), 'CFBundleVersion')
    if short != VERSION:
        raise ValueError(f'Unexpected Lab release version: {short}')
    if expected_build is not None and build != str(expected_build):
        raise ValueError(f'Lab build {build} does not match reserved build {expected_build}')
    if not (framework / NAME).is_file():
        raise ValueError(f'Missing framework executable: {framework / NAME}')
    return info


def stamp_framework(framework, build):
    framework = Path(framework)
    build = version(str(build), 'CFBundleVersion')
    if not (framework / NAME).is_file():
        raise ValueError('Missing framework executable')
    path = framework / 'Info.plist'
    info = read_plist(path)
    # Do not replace the SDK-generated platform metadata or identifier.
    info.update(CFBundleVersion=build, CFBundleShortVersionString=VERSION)
    with path.open('wb') as f:
        plistlib.dump(info, f, fmt=plistlib.FMT_BINARY)
    verify_framework(framework, build)


def uuids(path):
    if not path.is_file():
        raise ValueError(f'Missing binary or DWARF file: {path}')
    result = subprocess.check_output(['xcrun', 'dwarfdump', '--uuid', str(path)], text=True)
    values = {(uuid.upper(), arch) for uuid, arch in UUID_PATTERN.findall(result)}
    if not values:
        raise ValueError(f'No Mach-O UUIDs found: {path}')
    return values


def verify_symbols(binary, dsym):
    binary, dsym = Path(binary), Path(dsym)
    dwarf = dsym / 'Contents/Resources/DWARF' / binary.name
    actual, debug = uuids(binary), uuids(dwarf)
    if actual != debug or not any(arch == 'arm64' for _, arch in actual):
        raise ValueError(f'dSYM UUID/architecture mismatch for {binary}: {actual} != {debug}')


def verify_archive(archive, build=None):
    archive = Path(archive)
    app = archive / 'Products/Applications/SpyderRoot.app'
    info = read_plist(app / 'Info.plist')
    if info.get('CFBundleIdentifier') != 'com.spyder.root':
        raise ValueError('Unexpected application bundle identifier')
    app_build = version(info.get('CFBundleVersion'), 'CFBundleVersion')
    version(info.get('CFBundleShortVersionString'), 'CFBundleShortVersionString')
    if build is not None and app_build != str(build):
        raise ValueError('Application build does not match reserved build')
    framework = app / 'Frameworks' / (NAME + '.framework')
    verify_framework(framework, app_build)
    verify_symbols(framework / NAME, archive / 'dSYMs' / (NAME + '.framework.dSYM'))
    verify_symbols(app / 'SpyderRoot', archive / 'dSYMs/SpyderRoot.app.dSYM')


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest='command', required=True)
    for name in ('stamp', 'framework', 'archive'):
        p = sub.add_parser(name)
        p.add_argument('path', type=Path)
        p.add_argument('--build', required=name == 'stamp')
    p = sub.add_parser('symbols')
    p.add_argument('path', type=Path)
    p.add_argument('dsym', type=Path)
    args = parser.parse_args()
    if args.command == 'stamp':
        stamp_framework(args.path, args.build)
    elif args.command == 'framework':
        verify_framework(args.path, args.build)
    elif args.command == 'archive':
        verify_archive(args.path, args.build)
    else:
        verify_symbols(args.path, args.dsym)
    print(f'iOS package {args.command}: verified {args.path}')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        raise SystemExit(f'iOS package verification failed: {exc}') from exc
