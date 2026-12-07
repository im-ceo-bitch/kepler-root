#!/usr/bin/env python3
"""Installation 016: bind the SPU v2 to actual prepared backup/layout and offline approval."""
import hashlib, json, os, stat, tempfile, time
from pathlib import Path
import spu
import preflight_011 as pf
from contract016 import sha, decode

DOMAIN=b'SPYDER-INSTALL-AUTHORIZATION-016\0'
ACK='SM-G960F-RECOVERY-TESTED-ENGINEERING-005'

def raw(m):return json.dumps(m,sort_keys=True,separators=(',',':')).encode()
def need(ok,msg):spu.require(ok,msg)
def bounded(p,max_size):
    need(p.is_file() and not p.is_symlink() and p.stat().st_size<=max_size,'Invalid or missing '+p.name)
    b=p.read_bytes();need(len(b)<=max_size,'Oversized '+p.name);return b

def file_hash(p,size):
    need(type(size) is int and 0<size<=spu.LIMIT and p.is_file() and not p.is_symlink() and p.stat().st_size==size,'Missing/wrong image '+p.name)
    with p.open('rb') as f:n,h=spu.digest(f,size)
    need(n==size,'Wrong image length');return h

def prepared(directory,check_source=False):
    d=Path(directory);need(d.is_dir() and not d.is_symlink(),'Missing preparation directory')
    b=bounded(d/'preparation-016.json',1024**2);p=decode(b)
    need(p.get('schema')==1 and p.get('status')=='PREPARED_016_REVIEW_ONLY' and all(p.get(k) is False for k in ('flash_allowed','install_allowed','hardware_verified')),'Invalid preparation policy')
    h=bounded(d/'handoff.json',1024**2);pit=bounded(d/'device.pit',1024**2);backup=d/'backup';need(backup.is_dir() and not backup.is_symlink(),'Missing backup directory')
    bm=bounded(backup/'backup.json',1024**2)
    for name,data in [('handoff_sha256',h),('pit_sha256',pit),('backup_manifest_sha256',bm)]:need(p.get(name)==sha(data),'Preparation changed: '+name)
    m=decode(h);c=p['contract'];device=m['device'];build=m['build'];parts=device['partitions'];battery=device['battery']
    need(c.get('schema')==1 and c.get('status')=='INSTALLATION_016_REVIEW_ONLY' and c.get('target')=='SM-G960F/starlte' and c.get('first_profile')=='005' and all(c.get(k) is False for k in ('flash_allowed','install_allowed','hardware_verified')),'Wrong artifact contract')
    need(m.get('status')=='PREPARED_REVIEW_ONLY' and m.get('variant')=='005' and all(m.get(k) is False for k in ('flash_allowed','install_allowed','restore_verified','hardware_verified')),'Wrong handoff policy')
    need(device.get('model')=='SM-G960F' and device.get('codename')=='starlte' and spu.re.fullmatch('[0-9a-f]{64}',device.get('serial_sha256','')) is not None,'Wrong Recovery identity')
    need(set(parts)==set(pf.PARTS) and all(parts[k]['path']=='/dev/block/'+pf.PARTS[k] for k in parts),'Wrong partition map')
    need(battery.get('preflight_range') is True and battery.get('health')=='Good' and 60<=battery['capacity']<=100 and 50<=battery['temp']<=400,'Battery outside recorded preflight range')
    layout=pf.pit_units(pit,parts);need(layout==m['pit'],'PIT units/hash mismatch')
    need(build.get('shell_watchdog_fix_reported') is True and build.get('variant')=='005' and build.get('model')=='SM-G960F','Wrong BOOT candidate')
    for name,key in [('BOOT','boot'),('SYSTEM','rootfs')]:
        image=build[name];rec=c[key];need(image['sha256']==rec['sha256'] and image['bytes']==rec['size'] and image['path']==rec['path'] and image['bytes']<=parts[name]['bytes'],'Image not bound to prepared build')
        if check_source:need(file_hash(d/(name+'.img'),image['bytes'])==image['sha256'],'Prepared image changed')
    # Re-read full backups; never accept just a marker or an operator checkbox.
    checked=pf.backup_verify(backup,device);need(checked==m['backup'],'Backup no longer matches prepared handoff')
    need(sha(bounded(backup/'backup.json',1024**2))==sha(bm),'Backup manifest changed during check')
    return {'preparation_sha256':sha(b),'contract':c,'layout':layout,'device':device,'build':build,'backup_records':decode(bm)['partitions'],'backup_manifest_sha256':sha(bm)}

def receipt_paths(package):
    return Path(str(package)+'.authorization.json'),Path(str(package)+'.authorization.sig')

def expected(m,p):
    need(m['pit_sha256']==p['layout']['sha256'] and m['block_bytes']==p['layout']['block_bytes'],'SPU PIT not bound')
    need(m['build']==p['contract']['build_identity']['build'],'SPU build number not bound')
    need({x['partition'] for x in m['images']}=={'BOOT','SYSTEM'} and len(m['images'])==2,'016 permits only BOOT and SYSTEM')
    for x in m['images']:
        b=p['build'][x['partition']];need(x['size']==b['bytes'] and x['sha256']==b['sha256'],'SPU image differs from reviewed build')
    return {'schema':1,'purpose':'engineering-install-005','release_id':sha(raw(m)),'preparation_sha256':p['preparation_sha256'],'pit_sha256':p['layout']['sha256'],'recovery_serial_sha256':p['device']['serial_sha256'],'operator_recovery_attestation':ACK,'hardware_verified':False,'automatic_rollback':False}

def authorize(package,m,p,private):
    r=expected(m,p);now=int(time.time());r.update(issued_at=now,expires_at=now+86400)
    b=raw(r);j,s=receipt_paths(package)
    need(not j.exists() and not s.exists(),'Authorization already exists')
    with tempfile.TemporaryDirectory(prefix='spu-auth-') as t:
        t=Path(t);(t/'message').write_bytes(DOMAIN+b);spu.crypto('sign',private,t/'message',t/'sig');sig=bounded(t/'sig',64);need(len(sig)==64,'Wrong signature length')
        # Publish signature last, partial authorization is always rejected.
        with j.open('xb') as f:f.write(b);f.flush();os.fsync(f.fileno())
        with s.open('xb') as f:f.write(sig);f.flush();os.fsync(f.fileno())
    return sha(b)

def verify_authorization(package,m,key,for_recovery=False,return_evidence=False):
    j,s=receipt_paths(package);b=bounded(j,65536);sig=bounded(s,64);need(len(sig)==64,'Wrong authorization signature')
    with tempfile.TemporaryDirectory(prefix='spu-auth-verify-') as t:
        t=Path(t);(t/'message').write_bytes(DOMAIN+b);(t/'sig').write_bytes(sig);(t/'pub').write_bytes(bounded(Path(key),32));spu.crypto('verify',t/'pub',t/'message',t/'sig')
    r=decode(b);now=int(time.time());start=r.get('issued_at');end=r.get('expires_at');need(type(start) is int and type(end) is int and start<=now and (for_recovery or now<end) and end-start==86400,'Authorization expired or invalid')
    p=prepared(Path(package).parent);e=expected(m,p);e.update(issued_at=start,expires_at=end);need(r==e,'Authorization does not match prepared evidence')
    return (sha(b),p) if return_evidence else sha(b)

def journal_dir():
    d=Path.home()/'Library/Application Support/SpiderConnect/Transactions';d.mkdir(mode=0o700,parents=True,exist_ok=True);need(not d.is_symlink(),'Invalid journal directory');return d

def pending():return journal_dir()/'pending.json'

def available(auth):
    need(not pending().exists(),'Previous USB write unresolved; check boot or restore before another installation')
    need(not (journal_dir()/(auth+'.json')).exists(),'Authorization already consumed; prepare and authorize again')

def begin(auth,release_id):
    available(auth);p=pending();r={'schema':1,'authorization_id':auth,'release_id':release_id,'status':'WRITE_STARTED_BOOT_UNVERIFIED','created_at':int(time.time())}
    with p.open('x') as f:json.dump(r,f);f.flush();os.fsync(f.fileno())
    return p

def set_status(p,status):
    r=decode(bounded(p,65536));r['status']=status;tmp=p.with_suffix('.tmp')
    with tmp.open('x') as f:json.dump(r,f);f.flush();os.fsync(f.fileno())
    os.replace(tmp,p)

def returned(p):set_status(p,'HEIMDALL_RETURNED_BOOT_UNVERIFIED')

def recovery_pending(auth,release_id):
    p=pending();r=decode(bounded(p,65536))
    need(r.get('authorization_id')==auth and r.get('release_id')==release_id and r.get('status') in ('WRITE_STARTED_BOOT_UNVERIFIED','HEIMDALL_RETURNED_BOOT_UNVERIFIED'),'No matching unresolved write or recovery already attempted')
    return p

def close(release_id,result):
    p=pending();r=decode(bounded(p,65536));need(r.get('release_id')==release_id and result in ('BOOT-CHECKED','RECOVERY-CHECKED'),'Wrong operator acknowledgment')
    auth=r['authorization_id'];need(spu.re.fullmatch('[0-9a-f]{64}',auth) is not None,'Invalid authorization id');r['operator_report']=result;r['closed_at']=int(time.time());r['hardware_verified']=False
    with (journal_dir()/(auth+'.json')).open('x') as f:json.dump(r,f);f.flush();os.fsync(f.fileno())
    p.unlink()
