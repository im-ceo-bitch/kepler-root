#!/usr/bin/env python3
"""Prepare exact BOOT 005/SYSTEM images and a read-only recovery backup. Never signs or flashes."""
import argparse
import contextlib
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import sys
import zipfile


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def extract(z, record, target):
    h = hashlib.sha256()
    count = 0
    with z.open(record['path']) as src, target.open('xb') as dst:
        for chunk in iter(lambda: src.read(1024**2), b''):
            count += len(chunk)
            if count > record['bytes']:
                raise ValueError('Image length changed')
            h.update(chunk)
            dst.write(chunk)
        if count != record['bytes'] or h.hexdigest() != record['sha256']:
            raise ValueError('Image changed during extraction')
        dst.flush()
        os.fsync(dst.fileno())


def prepare(build, adb, out, preflight, backup, pit=None):
    # Only conservative 005 is selected; CPUFreq and GPU candidates are separate.
    image = preflight.artifact(build, '005')
    if not image['shell_watchdog_fix_reported']:
        raise ValueError('Hardware 011 watchdog fix missing from build')
    device = preflight.adb_query(adb)
    layout = None
    if pit is not None:
        if pit.stat().st_size > 1024**2:
            raise ValueError('Oversized PIT')
        layout = preflight.pit_units(pit.read_bytes(), device['partitions'])
    assessment = preflight.assess(image, device, layout)
    if not assessment['battery_preflight_range']:
        raise ValueError('Battery outside engineering preflight range; no backup started')
    needed = sum(r['bytes'] for r in device['partitions'].values()) + sum(image[k]['bytes'] for k in ('BOOT', 'SYSTEM'))
    if shutil.disk_usage(out.parent).free < needed + 256*1024**2:
        raise ValueError('Insufficient disk space for images and complete backup')
    out.mkdir(mode=0o700)  # Existing directories are never overwritten.
    # No completion marker until all reads and hashes succeed. Keep partial data for diagnosis.
    with zipfile.ZipFile(build) as z:
        for name in ('BOOT', 'SYSTEM'):
            extract(z, image[name], out/(name+'.img'))
    with contextlib.redirect_stdout(sys.stderr):
        backup.backup(adb, out/'backup')
    current = preflight.adb_query(adb)
    if current['partitions'] != device['partitions'] or current.get('serial_sha256') != device.get('serial_sha256'):
        raise ValueError('Recovery layout changed during preparation')
    if not current['battery']['preflight_range']:
        raise ValueError('Battery outside engineering preflight range after backup')
    verified = preflight.backup_verify(out/'backup', current)
    report = {'schema':1,'status':'PREPARED_REVIEW_ONLY','variant':'005','build':image,'device':current,'pit':layout,'backup':verified,'flash_allowed':False,'install_allowed':False,'restore_verified':False,'hardware_verified':False,'next':'Independent review of exact images, verified PIT, restore procedure, trusted key and explicit engineering authorization. Do not import as install SPU.'}
    with (out/'handoff.json').open('x') as f:
        json.dump(report,f,indent=2);f.write('\n');f.flush();os.fsync(f.fileno())
    return report


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--build',type=Path,required=True);p.add_argument('--adb',type=Path,required=True);p.add_argument('--output',type=Path,required=True);p.add_argument('--pit',type=Path)
    a=p.parse_args();here=Path(__file__).resolve().parent
    pf=module('preflight',here/'preflight-011.py');bk=module('recovery_backup',here/'recovery-backup.py')
    result=prepare(a.build.resolve(strict=True),a.adb.resolve(strict=True),a.output.absolute(),pf,bk,a.pit)
    print(json.dumps(result,indent=2))

if __name__=='__main__': main()
