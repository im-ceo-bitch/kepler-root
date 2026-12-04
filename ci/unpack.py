from pathlib import Path, PurePosixPath
import os, shutil, stat, tempfile, zipfile
repo = Path.cwd().resolve()
archives = sorted(repo.glob('root-update*.zip'))
if len(archives) != 1:
    raise SystemExit('Upload exactly ONE root-update*.zip in the repository root, then run again.')
archive = archives[0]
if archive.stat().st_size > 256 * 1024 * 1024:
    raise SystemExit('Archive exceeds 256 MiB')
with tempfile.TemporaryDirectory() as folder, zipfile.ZipFile(archive) as z:
    base = Path(folder)
    total = 0
    seen = set()
    items = []
    for info in z.infolist():
        name = info.filename
        p = PurePosixPath(name)
        if '\\' in name or '\x00' in name or p.is_absolute() or '..' in p.parts or ':' in name:
            raise SystemExit('Unsafe ZIP path')
        if any(part in ('.git',) for part in p.parts):
            raise SystemExit('ZIP cannot contain Git internals')
        mode = info.external_attr >> 16
        if stat.S_ISLNK(mode) or (stat.S_IFMT(mode) not in (0, stat.S_IFREG, stat.S_IFDIR)):
            raise SystemExit('Only regular files and directories are allowed')
        if not p.parts or '__MACOSX' in p.parts or p.name == '.DS_Store':
            continue
        normalized = str(p).casefold()
        if normalized in seen:
            raise SystemExit('Duplicate ZIP paths')
        seen.add(normalized)
        total += info.file_size
        if total > 1024 * 1024 * 1024 or len(seen) > 20000:
            raise SystemExit('Expanded archive exceeds limits')
        if info.flag_bits & 1:
            raise SystemExit('Encrypted ZIP is unsupported')
        items.append((info, p))
    for info, p in items:
        target = base.joinpath(*p.parts)
        if info.is_dir():
            target.mkdir(parents=True, exist_ok=True)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            with z.open(info) as source, target.open('wb') as output:
                shutil.copyfileobj(source, output)
    tops = list(base.iterdir())
    source = tops[0] if len(tops) == 1 and tops[0].is_dir() and not (base/'project.yml').exists() else base
    if not (source/'project.yml').is_file() or not (source/'App/SpyderRootApp.swift').is_file():
        if any(source.glob('*.patch')) or any(source.glob('*.diff')):
            raise SystemExit('This ZIP contains source patches, not a complete Spyder Root project. No files were applied. Review and integrate the patches on the current branch, then use the manual TestFlight workflow.')
        raise SystemExit('Not a Spyder Root update: project.yml and App/SpyderRootApp.swift are required')
    copied = 0
    for item in sorted(source.rglob('*')):
        if not item.is_file():
            continue
        rel = item.relative_to(source)
        if rel.parts[0] in ('.git', '.github'):
            continue
        if rel.suffix.lower() in ('.p8', '.p12', '.mobileprovision') or rel.name == '.env':
            raise SystemExit('Private signing/configuration file found in update')
        target = repo/rel
        for ancestor in [target, *target.parents]:
            if ancestor == repo: break
            if ancestor.is_symlink(): raise SystemExit('Refusing existing symlink in repository')
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(item, target)
        copied += 1
    if not copied: raise SystemExit('Empty update')
archive.unlink()
print(f'Applied {copied} files. Workflows were not modified.')
