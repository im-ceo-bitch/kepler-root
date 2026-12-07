#!/usr/bin/env python3
"""Read-only backup of fixed partitions from a single TWRP device. Never restores or flashes."""
import argparse, hashlib, json, os, re, selectors, shutil, subprocess
from pathlib import Path
PARTS={'BOOT':128*1024**2,'SYSTEM':12*1024**3,'RECOVERY':128*1024**2,'DTB':128*1024**2,'DTBO':128*1024**2}
BASE='/dev/block/by-name/'
def need(ok,msg):
    if not ok:raise RuntimeError(msg)
def command(adb,*args):return subprocess.check_output([str(adb),*args],timeout=30,text=True).strip()
def backup(adb,out):
    adb=adb.resolve(strict=True);need(adb.is_file() and os.access(adb,os.X_OK),'ADB not executable');need(not out.exists(),'Output must be new')
    rows=command(adb,'devices').splitlines()[1:];rows=[r.split() for r in rows if r.strip()];need(len(rows)==1 and len(rows[0])==2 and rows[0][1]=='recovery','Exactly one Recovery device required');serial=rows[0][0];need(re.fullmatch(r'[A-Za-z0-9._:-]+',serial),'Invalid serial');a=['-s',serial]
    model=command(adb,*a,'shell','getprop ro.product.model');device=command(adb,*a,'shell','getprop ro.product.device');need(model=='SM-G960F' and device=='starlte',f'Unexpected target: {model}/{device}');need(command(adb,*a,'shell','id -u')=='0','Recovery root required')
    sizes={};resolved={}
    for part,limit in PARTS.items():
        dest=command(adb,*a,'shell','readlink -f '+BASE+part);need(re.fullmatch(r'/dev/block/sda[0-9]+',dest),'Unexpected partition path');resolved[part]=dest
        n=int(command(adb,*a,'shell','blockdev --getsize64 '+dest));need(0<n<=limit,'Unexpected partition size');sizes[part]=n
    need(len(set(resolved.values()))==len(PARTS),'Aliased partitions');mounts=command(adb,*a,'shell','cat /proc/mounts');
    for line in mounts.splitlines():
        fields=line.split();need(len(fields)>=4,'Malformed mount table');dev,mnt,_,opts=fields[:4];need(not (('rw' in opts.split(',')) and (dev in resolved.values() or dev in [BASE+k for k in PARTS] or mnt in ('/system','/system_root','/system_root/system'))),'Unmount SYSTEM in TWRP before backup')
    need(shutil.disk_usage(out.parent).free>sum(sizes.values())+128*1024**2,'Insufficient local space');out.mkdir(mode=0o700)
    records={}
    for part,n in sizes.items():
        target=out/(part+'.img');h=hashlib.sha256();count=0
        # Fixed read-only command, serial pinned. Never dd of=, never mount or write.
        with target.open('xb') as f, subprocess.Popen([str(adb),*a,'exec-out','dd if='+resolved[part]+' bs=1048576 2>/dev/null'],stdout=subprocess.PIPE) as p:
            try:
                with selectors.DefaultSelector() as sel:
                    sel.register(p.stdout,selectors.EVENT_READ)
                    while True:
                        need(sel.select(timeout=60),'ADB backup stalled')
                        b=os.read(p.stdout.fileno(),1024*1024)
                        if not b:break
                        count+=len(b);need(count<=n,'Backup overflow');h.update(b);f.write(b)
                need(p.wait(timeout=30)==0 and count==n,'Incomplete backup');f.flush();os.fsync(f.fileno())
            except BaseException:p.kill();p.wait();raise
        records[part]={'bytes':count,'sha256':h.hexdigest(),'path':target.name}
    m={'schema':1,'model':model,'codename':device,'serial_sha256':hashlib.sha256(serial.encode()).hexdigest(),'partitions':records,'flash_allowed':False,'restore_verified':False,'note':'Read-only snapshots; not a complete personal data backup or validated restore.'}
    with (out/'backup.json').open('x') as f:json.dump(m,f,indent=2);f.flush();os.fsync(f.fileno())
    # No READY marker for partial reads or failed commands.
    (out/'BACKUP_READ_COMPLETE').write_text('Read complete, restore unverified.\n')
    print(json.dumps(m,indent=2))
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--adb',type=Path,required=True);p.add_argument('output',type=Path);a=p.parse_args();backup(a.adb,a.output.absolute())
