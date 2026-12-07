#!/usr/bin/env python3
"""Host-only Installation 016 build contract. Does not grant flash permission."""
import hashlib, json, re, sys, zipfile
from pathlib import Path

def need(ok, message):
    if not ok: raise ValueError(message)

def unique(pairs):
    d={}
    for k,v in pairs:
        need(k not in d, 'Duplicate key: '+k);d[k]=v
    return d

def decode(b): return json.loads(b, object_pairs_hook=unique)
def sha(b): return hashlib.sha256(b).hexdigest()
def digest_record(b): return {'bytes':len(b),'sha256':sha(b)}

def read_info(b):
    lines=b.decode('ascii').splitlines();need(len(lines)==3,'Invalid build-info')
    d=dict(line.split('=',1) for line in lines)
    need(set(d)=={'commit','run','attempt'} and re.fullmatch('[0-9a-f]{40}',d['commit']) and all(re.fullmatch('[1-9][0-9]{0,9}',d[k]) for k in ('run','attempt')),'Invalid build identity')
    need(int(d['run'])<=2**31-1,'Invalid build number')
    return dict(commit=d['commit'],build=int(d['run']),attempt=int(d['attempt']))

FILES=('manifest.json','release-009.json','activation-002.json','build-info.txt')

def make(read):
    data={n:read(n) for n in FILES}
    need(all(len(b)<=1024**2 for b in data.values()),'Oversized metadata')
    inv=decode(data['release-009.json']);m=decode(data['manifest.json']);a=decode(data['activation-002.json'])
    need(inv.get('model')=='SM-G960F' and inv.get('codename')=='starlte' and inv.get('install_allowed') is False and inv.get('hardware_verified') is False and inv.get('flash_allowed') is False,'Wrong release policy')
    need(m.get('target')=='starlte-arm64' and m.get('flash_allowed') is False,'Wrong manifest policy')
    need(a.get('shell_sd_notify_watchdog_disabled') is True and a.get('usb_review_report_configured') is True,'Missing mandatory RootFS checks')
    need(set(inv['boot'])=={'005','006','007','013','014','015'},'Missing candidate profiles')
    return dict(schema=1, status='INSTALLATION_016_REVIEW_ONLY', target='SM-G960F/starlte', first_profile='005', build_identity=read_info(data['build-info.txt']), metadata={n:digest_record(b) for n,b in data.items()}, boot=inv['boot']['005'], rootfs=inv['rootfs'], flash_allowed=False, install_allowed=False, hardware_verified=False, required=['verified_recovery_backup','live_pit_match','offline_signed_engineering_authorization','operator_verified_recovery_path'])

def from_zip(path):
    with zipfile.ZipFile(path) as z:
        names=z.namelist();need(len(set(names))==len(names),'Duplicate archive names')
        def read(n):
            need(z.getinfo(n).file_size<=1024**2,'Oversized '+n);return z.read(n)
        expected=make(read);need(decode(read('installation-016.json'))==expected,'Missing or mismatched installation contract')
        return expected

def main():
    root=Path(sys.argv[1]);record=make(lambda n:(root/n).read_bytes())
    with (root/'installation-016.json').open('x') as f:json.dump(record,f,indent=2);f.write('\n')
if __name__=='__main__':main()
