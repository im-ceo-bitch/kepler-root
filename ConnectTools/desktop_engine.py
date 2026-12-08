#!/usr/bin/env python3
"""Desktop engineering pipeline; only independently pinned ZIPs, existing SPU guards.
No remote downloads, no repartition, no automatic retries or false recovery attestation.
"""
import argparse, hashlib, json, os, shutil, subprocess, sys, tempfile, zipfile
from pathlib import Path
import contract016 as contract
import install as installer
import install_guard as guard
import prepare_install as preparation
import preflight_011 as pf
import spu

BASE = Path.home() / 'Library/Application Support/SpiderConnect/Desktop017'
RES = Path(__file__).resolve().parent / 'desktop'

def need(ok, message):
    if not ok: raise ValueError(message)

def digest(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f,'sha256').hexdigest()

def event(message):
    print(json.dumps({'event':message},ensure_ascii=False),flush=True)

def adb_path():
    for p in (Path.home()/'spyder-tools/platform-tools/adb',Path.home()/'Library/Android/sdk/platform-tools/adb',Path('/usr/local/bin/adb'),Path('/opt/homebrew/bin/adb'),Path('/opt/local/bin/adb')):
        if p.is_file() and os.access(p,os.X_OK):return p.resolve()
    raise ValueError('ADB не найден. Нужны официальные Android Platform Tools.')

def base():
    BASE.mkdir(mode=0o700,parents=True,exist_ok=True)
    need(not BASE.is_symlink(),'Invalid working directory')
    return BASE

def read_json(path):
    need(path.is_file() and not path.is_symlink() and path.stat().st_size<=1024**2,'Invalid metadata: '+path.name)
    return contract.decode(path.read_bytes())

def save_json(path, value):
    with path.open('x') as f:json.dump(value,f);f.flush();os.fsync(f.fileno())

def approved(path):
    need(path.is_file() and not path.is_symlink() and path.suffix.lower()=='.zip' and path.stat().st_size<=4*1024**3,'Выберите исходный Build ZIP')
    h=digest(path); registry=read_json(RES/'approved-builds.json');need(h in registry,'Этот ZIP ещё не включён в список проверенных сборок. Неизвестный образ не разрешён к записи.')
    c=contract.from_zip(path); entry=registry[h];need(c['build_identity']['build']==entry['build'] and c['build_identity']['attempt']==entry['attempt'] and c['first_profile']==entry['profile']=='005' and c==entry['contract'],'Build identity mismatch')
    return h,c

def prepare(build):
    with installer.exclusive():
        need(not guard.pending().exists(),'Предыдущая запись не закрыта. Не начинайте новую установку.')
        event('Проверка доверенного Build ZIP и USB…')
        adb=adb_path();installer.heimdall();location=installer.single_samsung()[0];device=pf.adb_query(adb)
        event('Проверка аккумулятора и размеров разделов…')
        need(device['battery']['preflight_range'],'Нужны заряд не ниже 60%, нормальная температура и исправная батарея.')
        pit=RES/'reference.pit';pf.pit_units(pit.read_bytes(),device['partitions'])
        session=Path(tempfile.mkdtemp(prefix='session-',dir=base()));snapshot=session/'build.zip'
        need(shutil.disk_usage(session).free>=16*1024**3,'Требуется минимум 16 ГиБ свободного места для образов, копии и подписанного пакета')
        shutil.copyfile(build,snapshot);h,c=approved(snapshot)
        previous=base()/'last-confirmed.json'
        if previous.exists():
            last=read_json(previous);need(c['build_identity']['build']>last['build'] or (c['build_identity']['build']==last['build'] and c['build_identity']['attempt']>last['attempt']),'Разрешены только более новые сборки')
        event('Резервное копирование BOOT, SYSTEM, RECOVERY, DTB, DTBO. Не отключайте кабель.')
        out=session/'prepared';preparation.prepare(snapshot,adb,pit,out)
        need(pf.adb_query(adb)['serial_sha256']==device['serial_sha256'] and installer.single_samsung()[0]==location,'USB device changed during preparation')
        save_json(session/'session.json',{'zip_sha256':h,'build':c['build_identity']['build'],'attempt':c['build_identity']['attempt'],'location':location,'serial_sha256':device['serial_sha256']})
        snapshot.unlink()
        return {'ok':True,'session':str(session),'message':'Резервная копия проверена. Переведите этот же телефон в Download Mode, не меняя USB-порт.'}

def load_session(path):
    path=path.resolve(strict=True);need(path.parent==base().resolve() and path.name.startswith('session-'),'Unknown installation session')
    s=read_json(path/'session.json');r=read_json(RES/'approved-builds.json');need(s['zip_sha256'] in r and r[s['zip_sha256']]['build']==s['build'],'Unapproved build')
    p=guard.prepared(path/'prepared',check_source=True);need(p['contract']==r[s['zip_sha256']]['contract'] and p['contract']['build_identity']['build']==s['build'] and p['device']['serial_sha256']==s['serial_sha256'],'Session evidence mismatch')
    return s,p

def flash(path,ack):
    need(ack=='OPERATOR-VERIFIED-RECOVERY-AND-UNLOCKED','Требуется подтверждение реальной готовности устройства и пути восстановления.')
    need(not guard.pending().exists(),'Предыдущая запись не закрыта.')
    s,p=load_session(path);need(installer.single_samsung()[0]==s['location'],'USB-порт изменился. Подготовьте заново.')
    h=installer.heimdall();log=path/'install.log';installer.run([h,'detect'],log,20)
    d=path/'prepared';keys=path/'keys';pub=keys/'release-public.key';priv=keys/'release-private.key'
    event('Формирование локально подписанного инженерного пакета…')
    if not (d/'candidate.spu').exists():
        spu.keygen(keys)
        try: installer.pack_prepared(d,priv,pub,'0.1.0',guard.ACK)
        finally: priv.unlink(missing_ok=True)
    v=installer.verify_any(d/'candidate.spu',pub);need(v['install_ready'],'Пакет не авторизован')
    need(installer.single_samsung()[0]==s['location'],'USB-порт изменился')
    receipt=path/'write-release.json'
    if receipt.exists():need(read_json(receipt)=={'release_id':v['release_id'],'build':s['build'],'attempt':s['attempt']},'Release identity changed')
    else:save_json(receipt,{'release_id':v['release_id'],'build':s['build'],'attempt':s['attempt']})
    event('Проверка живого PIT и запись BOOT/SYSTEM. Не закрывайте приложение и не отключайте USB.')
    result=installer.install(d/'candidate.spu',pub,log,'SM-G960F-UNLOCKED-BACKUP',s['build'],v['release_id'],digest(pub),v['authorization_id'])
    result['release_id']=v['release_id'];return result

def close(release):
    with installer.exclusive():
        pending=read_json(guard.pending());need(pending.get('status')=='HEIMDALL_RETURNED_BOOT_UNVERIFIED' and pending.get('release_id')==release,'Запись не завершилась штатно; требуется инженерная проверка')
        records=[]
        for receipt in base().glob('session-*/write-release.json'):
            r=read_json(receipt)
            if r.get('release_id')==release:records.append(r)
        need(len(records)==1,'Missing unique desktop release receipt')
        r=records[0];last=base()/'last-confirmed.json'
        import uuid
        tmp=base()/('last-confirmed-'+uuid.uuid4().hex+'.tmp')
        save_json(tmp,r);os.replace(tmp,last)
        guard.close(release,'BOOT-CHECKED')
    return {'ok':True,'message':'Запуск подтверждён оператором. Это не автоматическая аппаратная сертификация.'}

def main():
    p=argparse.ArgumentParser();sub=p.add_subparsers(dest='cmd',required=True)
    a=sub.add_parser('prepare');a.add_argument('build',type=Path)
    a=sub.add_parser('flash');a.add_argument('session',type=Path);a.add_argument('--ack',required=True)
    a=sub.add_parser('close');a.add_argument('release')
    sub.add_parser('self-test');sub.add_parser('status')
    a=p.parse_args()
    try:
        if a.cmd=='prepare':r=prepare(a.build)
        elif a.cmd=='flash':r=flash(a.session.resolve(strict=True),a.ack)
        elif a.cmd=='close':r=close(a.release)
        elif a.cmd=='status':
            pending=guard.pending();details=[]
            for label,fn in [('ADB',adb_path),('Heimdall',installer.heimdall)]:
                try:fn();details.append(label+': найден')
                except (ValueError,RuntimeError,OSError) as exc:details.append(str(exc))
            r={'ok':True,'pending':read_json(pending) if pending.exists() else None,'message':' · '.join(details)}
        else:
            need(len(read_json(RES/'approved-builds.json'))>0,'Missing approved builds');installer.pit_entries((RES/'reference.pit').read_bytes());r={'ok':True,'message':'Embedded resources verified'}
        print(json.dumps(r,ensure_ascii=False),flush=True);return 0
    except Exception as e:
        print(json.dumps({'ok':False,'message':str(e)},ensure_ascii=False),flush=True);return 1
if __name__=='__main__':sys.exit(main())
