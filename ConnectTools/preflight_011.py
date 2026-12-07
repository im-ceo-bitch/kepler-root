#!/usr/bin/env python3
"""Read-only build/device preflight. No flashing, signing, repartition or mount commands."""
import argparse
import hashlib
import json
import re
import struct
import subprocess
import zipfile
from pathlib import Path

PARTS = {'BOOT': 'sda10', 'SYSTEM': 'sda18', 'RECOVERY': 'sda11', 'DTB': 'sda8', 'DTBO': 'sda9'}
LIMIT = 12 * 1024**3

def require(ok, message):
    if not ok:
        raise ValueError(message)

def unique(pairs):
    d = {}
    for k,v in pairs:
        require(k not in d, 'Duplicate JSON key: '+k)
        d[k] = v
    return d

def meta(z, name):
    require(z.getinfo(name).file_size <= 1024**2, 'Oversized metadata')
    return json.loads(z.read(name), object_pairs_hook=unique)

def digest(z, name, size, sha, magic, offset):
    require(type(size) is int and 0 < size <= LIMIT and z.getinfo(name).file_size == size, 'Wrong image length: '+name)
    require(isinstance(sha,str) and re.fullmatch('[0-9a-f]{64}',sha), 'Invalid digest')
    h = hashlib.sha256(); count = 0
    with z.open(name) as f:
        head = f.read(4096); require(head[offset:offset+len(magic)] == magic, 'Wrong image format: '+name)
        h.update(head); count += len(head)
        while True:
            data = f.read(1024**2)
            if not data: break
            count += len(data); require(count <= size, 'Image overflow'); h.update(data)
    require(count == size and h.hexdigest() == sha, 'Image digest mismatch: '+name)
    return {'path':name, 'bytes':count, 'sha256':sha}

def artifact(path, variant='005'):
    require(variant in ('005','006','007','013','014','015'), 'Unknown profile')
    with zipfile.ZipFile(path) as z:
        names = z.namelist(); require(len(names) == len(set(names)), 'Duplicate archive names')
        m = meta(z,'manifest.json'); r = meta(z,'release-009.json'); a = meta(z,'activation-002.json')
        require(m['target']=='starlte-arm64' and m['flash_allowed'] is False and r['model']=='SM-G960F' and r['codename']=='starlte' and r['install_allowed'] is False, 'Unexpected artifact target/policy')
        b = meta(z,f'hardware-{variant}/validation.json'); require(b['target']=='SM-G960F/starlte' and b['kernel_rebuilt'] is True and b['flash_allowed'] is False, 'Unexpected BOOT policy')
        f = m['files']['spyder-rootfs.ext4']; root = digest(z,'spyder-rootfs.ext4',f['bytes'],f['sha256'],b'\x53\xef',1080)
        boot = digest(z,f'hardware-{variant}/starlte-container-{variant}-REVIEW-ONLY.bin',b['container_bytes'],b['container_sha256'],b'ANDROID!',0)
        require(r['rootfs']['sha256']==root['sha256'] and r['rootfs']['size']==root['bytes'] and r['rootfs']['path']==root['path'], 'RootFS release mismatch')
        require(r['boot'][variant]['sha256']==boot['sha256'] and r['boot'][variant]['size']==boot['bytes'] and r['boot'][variant]['path']==boot['path'], 'BOOT release mismatch')
        return {'model':'SM-G960F','variant':variant,'BOOT':boot,'SYSTEM':root,'shell_watchdog_fix_reported':a.get('shell_sd_notify_watchdog_disabled') is True,'flash_allowed':False}

def adb_query(adb):
    adb = Path(adb).resolve(strict=True)
    def run(*args): return subprocess.check_output([str(adb),*args],text=True,timeout=25).strip()
    rows = [line.split() for line in run('devices').splitlines()[1:] if line.strip()]
    require(len(rows)==1 and len(rows[0])==2 and rows[0][1]=='recovery','Exactly one TWRP device required')
    serial = rows[0][0]; require(re.fullmatch(r'[A-Za-z0-9._:-]+',serial),'Invalid ADB serial')
    def shell(command): return run('-s',serial,'shell',command)
    require(shell('id -u')=='0','Recovery root required')
    model = shell('getprop ro.product.model'); device = shell('getprop ro.product.device')
    require(model=='SM-G960F' and device=='starlte',f'Unexpected recovery identity: {model}/{device}')
    out = {}
    for part, expected in PARTS.items():
        path = shell('readlink -f /dev/block/by-name/'+part)
        require(path == '/dev/block/'+expected,'Unexpected partition path for '+part)
        size = int(shell('blockdev --getsize64 '+path)); require(0<size<=LIMIT,'Invalid partition size')
        out[part] = {'bytes':size,'path':path}
    # Fail closed if battery readings are unavailable; no charge/discharge writes.
    power = {}
    for k in ('capacity','temp','health','status'):
        power[k] = shell('cat /sys/class/power_supply/battery/'+k)
    power['capacity'] = int(power['capacity']); power['temp'] = int(power['temp'])
    power['preflight_range'] = 60<=power['capacity']<=100 and 50<=power['temp']<=400 and power['health']=='Good'
    return {'model':model,'codename':device,'serial_sha256':hashlib.sha256(serial.encode()).hexdigest(),'partitions':out,'battery':power,'flash_allowed':False}

def pit_units(raw, sizes):
    require(28<=len(raw)<=1024**2,'Invalid PIT length')
    magic,count=struct.unpack_from('<II',raw)
    require(magic==0x12349876 and 0<count<=512 and len(raw)>=28+132*count,'Invalid PIT header')
    found={}
    for i in range(count):
        entry=raw[28+132*i:28+132*(i+1)]
        name=entry[36:68].split(b'\0',1)[0].decode('ascii')
        if name in sizes:
            require(name not in found,'Duplicate PIT partition')
            found[name]=struct.unpack_from('<I',entry,24)[0]
    require(set(found)==set(sizes),'PIT missing expected partitions')
    units=[n for n in (512,4096) if all(found[k]*n==sizes[k]['bytes'] for k in sizes)]
    require(len(units)==1,'PIT sizes do not match actual Recovery partition lengths')
    return {'sha256':hashlib.sha256(raw).hexdigest(),'block_bytes':units[0]}

def backup_verify(directory, device):
    directory = Path(directory)
    manifest=directory/'backup.json'; marker=directory/'BACKUP_READ_COMPLETE'
    require(manifest.is_file() and not manifest.is_symlink() and manifest.stat().st_size<=1024**2,'Missing or invalid backup manifest')
    require(marker.is_file() and not marker.is_symlink(),'Incomplete backup: completion marker missing')
    m=json.loads(manifest.read_text(),object_pairs_hook=unique)
    require(m.get('schema')==1 and m.get('model')==device['model'] and m.get('codename')==device['codename'],'Backup target mismatch')
    require(not device.get('serial_sha256') or m.get('serial_sha256')==device['serial_sha256'],'Backup device identity mismatch')
    require(set(m['partitions'])==set(PARTS),'Backup partition inventory mismatch')
    results={}
    for name in PARTS:
        rec=m['partitions'][name]; filename=name+'.img'; file=directory/filename
        require(rec['path']==filename and file.is_file() and not file.is_symlink(),'Missing regular backup image: '+name)
        size=device['partitions'][name]['bytes']
        require(type(rec['bytes']) is int and rec['bytes']==size and file.stat().st_size==size,'Backup length mismatch: '+name)
        h=hashlib.sha256()
        with file.open('rb') as f:
            while chunk:=f.read(1024**2):h.update(chunk)
        require(h.hexdigest()==rec['sha256'],'Backup hash mismatch: '+name)
        results[name]={'bytes':size,'sha256':h.hexdigest()}
    return {'partitions':results,'read_verified':True,'restore_verified':False,'flash_allowed':False}

def assess(build,device,pit=None):
    require(build['model']==device['model'],'Model mismatch')
    for name in ('BOOT','SYSTEM'):
        require(build[name]['bytes']<=device['partitions'][name]['bytes'],'Image exceeds '+name)
    return {'images_fit':True,'shell_watchdog_fix_reported':build['shell_watchdog_fix_reported'],'battery_preflight_range':device['battery']['preflight_range'],'pit':pit,'flash_allowed':False,'hardware_verified':False,'remaining':['independent_restore_test','hardware_boot_and_power_acceptance','trusted_install_key','explicit_engineering_install_authorization']}

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--build',type=Path); p.add_argument('--adb',type=Path);p.add_argument('--pit',type=Path);p.add_argument('--backup',type=Path);p.add_argument('--variant',default='005',choices=('005','006','007','013','014','015'))
    a=p.parse_args(); require(a.build or a.adb,'Provide --build and/or --adb');require(not (a.pit or a.backup) or a.adb,'PIT and backup checks require independent Recovery sizes')
    report={'schema':1,'flash_allowed':False}
    if a.build:report['build']=artifact(a.build,a.variant)
    if a.adb:report['device']=adb_query(a.adb)
    pit=None
    if a.pit:
        require(a.pit.stat().st_size<=1024**2,'Oversized PIT');pit=pit_units(a.pit.read_bytes(),report['device']['partitions']);report['pit']=pit
    if a.backup:report['backup']=backup_verify(a.backup,report['device'])
    if a.build and a.adb:report['assessment']=assess(report['build'],report['device'],pit)
    print(json.dumps(report,indent=2))
if __name__=='__main__': main()
