#!/usr/bin/env python3
"""Prepare a host-side engineering bundle using live Recovery and exact PIT. No writes to phone."""
import argparse, hashlib, json, os, sys
from pathlib import Path
import contract016 as contract
import preflight_011 as pf
import recovery_backup as bk
import prepare_012 as prep

def prepare(build,adb,pit,out):
    c=contract.from_zip(build)
    if not pit.is_file() or pit.is_symlink() or not 28<=pit.stat().st_size<=1024**2:raise ValueError('Invalid PIT file')
    raw=pit.read_bytes()
    # Pin PIT bytes in a private temporary file; never reread operator source mid-operation.
    import tempfile
    with tempfile.TemporaryDirectory(prefix='spyder-pit-') as t:
        pinned=Path(t)/'device.pit';pinned.write_bytes(raw)
        r=prep.prepare(build,adb,out,pf,bk,pinned)
    contract.need(r['pit'] is not None and r['device'].get('serial_sha256'),'Missing device/PIT binding')
    for name,key in [('BOOT','boot'),('SYSTEM','rootfs')]:
        actual=r['build'][name];expected=c[key]
        contract.need(actual['sha256']==expected['sha256'] and actual['bytes']==expected['size'],'Artifact contract mismatch')
    (out/'device.pit').write_bytes(raw)
    bound=dict(schema=1,status='PREPARED_016_REVIEW_ONLY',contract=c,handoff_sha256=contract.sha((out/'handoff.json').read_bytes()),pit_sha256=contract.sha(raw),backup_manifest_sha256=contract.sha((out/'backup/backup.json').read_bytes()),flash_allowed=False,install_allowed=False,hardware_verified=False)
    with (out/'preparation-016.json').open('x') as f:json.dump(bound,f,indent=2);f.write('\n');f.flush();os.fsync(f.fileno())
    return dict(ok=True,message='BOOT 005, SYSTEM, PIT and Recovery backup prepared. Not authorized to flash.',directory=str(out))

def main():
    p=argparse.ArgumentParser();p.add_argument('--build',type=Path,required=True);p.add_argument('--adb',type=Path,required=True);p.add_argument('--pit',type=Path,required=True);p.add_argument('--output',type=Path,required=True);a=p.parse_args()
    try: print(json.dumps(prepare(a.build.resolve(strict=True),a.adb.resolve(strict=True),a.pit,a.output.absolute())));return 0
    except (ValueError,RuntimeError,OSError,KeyError,TypeError) as e:print(json.dumps(dict(ok=False,message=str(e))));return 1
if __name__=='__main__':sys.exit(main())
