#!/usr/bin/env python3
"""SPU v2 release builder and guarded Heimdall installation. No repartition."""
import argparse, contextlib, fcntl, hashlib, json, os, pathlib, re, shutil, stat, struct, subprocess, sys, tempfile, zipfile
import spu
from spu import require, Invalid
DOMAIN=b'SPYDER-SPU-INSTALL-V2\x00'
PARTS={'boot':'BOOT','rootfs':'SYSTEM','recovery':'RECOVERY'}
HEIMDALL=['/usr/local/bin/heimdall','/opt/homebrew/bin/heimdall','/opt/local/bin/heimdall']
PIT_LIMIT=1024*1024

def hash_bytes(b): return hashlib.sha256(b).hexdigest()
def hexhash(s): return type(s) is str and re.fullmatch('[0-9a-f]{64}',s) is not None

def pit_entries(raw):
    # libpit header 28 bytes, entry 132 bytes. Names at byte 36; block count at 24.
    require(28<=len(raw)<=PIT_LIMIT,'Некорректный размер PIT')
    magic,count=struct.unpack_from('<II',raw)
    require(magic==0x12349876 and 0<count<=512 and len(raw)>=28+132*count,'Некорректный заголовок PIT')
    entries={}
    for i in range(count):
        e=raw[28+i*132:28+(i+1)*132]
        name=e[36:68].split(b'\0',1)[0].decode('ascii')
        binary,device,identifier,attrs,update,offset,blocks,_,_=struct.unpack_from('<9I',e)
        if name in PARTS.values():
            require(name not in entries and blocks>0,'Неоднозначный раздел PIT: '+name)
            entries[name]={'blocks':blocks,'id':identifier,'offset':offset}
    return entries

def validate(m):
    require(type(m) is dict and set(m)=={'schema','product','model','codename','version','build','purpose','images','pit_sha256','block_bytes'},'Неверные поля SPU v2')
    require(type(m['schema']) is int and m['schema']==2 and m['purpose']=='heimdall-install','Не release SPU v2')
    require(hexhash(m['pit_sha256']) and type(m['block_bytes']) is int and m['block_bytes'] in (512,4096),'Не утверждён PIT / размер блока')
    require(type(m['images']) is list and all(type(x) is dict and set(x)=={'role','path','size','sha256','partition'} for x in m['images']),'Неверный список образов')
    for x in m['images']: require(x['role'] in PARTS and x['partition']==PARTS[x['role']],'Запрещённая роль/раздел')
    roles={x['role'] for x in m['images']}; require({'boot','rootfs'}<=roles,'Для установки нужны BOOT и SYSTEM')
    review={k:v for k,v in m.items() if k not in ('pit_sha256','block_bytes')};review.update(schema=1,purpose='review-only',images=[{k:v for k,v in x.items() if k!='partition'} for x in m['images']]);spu.validate_manifest(review)
    return m

def check_image(role,path):
    with path.open('rb') as f: head=f.read(2048)
    if role in ('boot','recovery'): require(head.startswith(b'ANDROID!'),'Нужен Android boot image для '+role+' (не произвольный kernel)')
    else: require(len(head)>=1082 and head[1080:1082]==b'\x53\xef','SYSTEM должен быть raw ext4, не tar/sparse/rootfs ZIP')

def check_pit(m,raw):
    require(hash_bytes(raw)==m['pit_sha256'],'PIT устройства не совпадает с подписанным release-профилем')
    entries=pit_entries(raw)
    for x in m['images']:
        e=entries.get(x['partition']);require(e is not None,'Раздел отсутствует: '+x['partition'])
        require(x['size']<=e['blocks']*m['block_bytes'],'Образ больше раздела: '+x['partition'])

def stage(package,key,d):
    d=pathlib.Path(d);key=pathlib.Path(key)
    require(key.is_file() and key.stat().st_size==32,'Нужен публичный ключ 32 байта')
    with zipfile.ZipFile(package) as z:
        names=spu.inspect_archive(z);raw=spu.read_bounded(z,'manifest.json',65536);sig=spu.read_bounded(z,'signature.ed25519',64);require(len(sig)==64,'Неверная подпись')
        (d/'message').write_bytes(DOMAIN+raw);(d/'sig').write_bytes(sig);(d/'public').write_bytes(key.read_bytes());spu.crypto('verify',d/'public',d/'message',d/'sig')
        m=validate(json.loads(raw.decode(),object_pairs_hook=spu.json_unique));require(names=={'manifest.json','signature.ed25519',*(x['path'] for x in m['images'])},'Несовпадение содержимого')
        require(shutil.disk_usage(d).free>=sum(x['size'] for x in m['images'])+64*1024**2,'Недостаточно места на Mac для проверенной копии')
        for x in m['images']:
            require(z.getinfo(x['path']).file_size==x['size'],'Неверный размер')
            dest=d/(x['role']+'.img');h=hashlib.sha256();n=0
            with z.open(x['path']) as f,dest.open('xb') as out:
                while True:
                    b=f.read(spu.CHUNK)
                    if not b:break
                    n+=len(b);require(n<=x['size'],'Образ превышает заявленный размер');h.update(b);out.write(b)
            require(n==x['size'] and h.hexdigest()==x['sha256'],'SHA-256 не совпадает: '+x['role']);check_image(x['role'],dest)
        return m

def pack(output,private,version,build,images,pit,block_bytes):
    output=pathlib.Path(output);private=pathlib.Path(private);require(output.suffix=='.spu' and not output.exists(),'Нужен новый .spu');require(private.is_file() and private.stat().st_size==32,'Неверный private key')
    pit=pathlib.Path(pit);require(pit.stat().st_size<=PIT_LIMIT,'PIT слишком большой');rawpit=pit.read_bytes();pit_entries(rawpit)
    output.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.release-',dir=output.parent) as tmp:
        d=pathlib.Path(tmp);entries=[];seen=set();total=0
        for item in images:
            role,sep,path=item.partition('=');require(sep and role in PARTS and role not in seen,'Неверная/повторная роль');seen.add(role)
            dest=d/(role+'.img');h=hashlib.sha256();n=0
            with pathlib.Path(path).open('rb') as f,dest.open('xb') as out:
                while True:
                    b=f.read(spu.CHUNK)
                    if not b:break
                    n+=len(b);total+=len(b);require(n<=spu.LIMIT and total<=spu.TOTAL,'Слишком большой образ');h.update(b);out.write(b)
            check_image(role,dest);entries.append(dict(role=role,path='images/'+role+'.img',size=n,sha256=h.hexdigest(),partition=PARTS[role]))
        m=validate(dict(schema=2,product='Spyder OS',model=spu.TARGET,codename=spu.CODENAME,version=version,build=build,purpose='heimdall-install',images=entries,pit_sha256=hash_bytes(rawpit),block_bytes=block_bytes));check_pit(m,rawpit)
        raw=json.dumps(m,sort_keys=True,separators=(',',':')).encode();(d/'message').write_bytes(DOMAIN+raw);spu.crypto('sign',private,d/'message',d/'sig')
        with zipfile.ZipFile(d/'package.spu','w',compression=zipfile.ZIP_STORED,allowZip64=True) as z:
            z.writestr('manifest.json',raw);z.write(d/'sig','signature.ed25519')
            for x in entries:z.write(d/(x['role']+'.img'),x['path'])
        os.link(d/'package.spu',output)
    return dict(ok=True,manifest=m,message='Создан подписанный release SPU. Загрузочная совместимость требует аппаратного теста.')

def verify_any(package,key):
    with zipfile.ZipFile(package) as z:
        spu.inspect_archive(z);m=json.loads(spu.read_bounded(z,'manifest.json',65536),object_pairs_hook=spu.json_unique)
    if type(m) is dict and m.get('schema')==1:return spu.verify(package,key)
    with tempfile.TemporaryDirectory(prefix='spu-release-') as d:m=stage(package,key,d)
    return dict(ok=True,manifest=m,release_id=release_id(m),message='Release SPU проверен. Для записи нужны Download Mode и подтверждение.')

def heimdall():
    for p in HEIMDALL:
        if os.path.isfile(p) and os.access(p,os.X_OK):return p
    raise Invalid('Heimdall не установлен. Установите проверенную версию, затем повторите.')

def run(args,log,timeout=None):
    with open(log,'ab',buffering=0) as f:
        f.write(('\n$ '+str(args[0])+' '+str(args[1])+'\n').encode())
        r=subprocess.run(args,stdout=f,stderr=subprocess.STDOUT,stdin=subprocess.DEVNULL,timeout=timeout)
    require(r.returncode==0,'Heimdall завершился с кодом '+str(r.returncode)+'. Смотрите журнал; не повторяйте запись автоматически.')

def single_samsung():
    import plistlib
    r=subprocess.run(['/usr/sbin/ioreg','-a','-r','-c','IOUSBHostDevice','-l'],capture_output=True,timeout=12,check=True)
    found=set()
    def walk(o):
        if isinstance(o,list):
            for x in o:walk(x)
        elif isinstance(o,dict):
            if o.get('idVendor')==0x04e8:
                require('locationID' in o,'Не удалось определить USB location');found.add((o['locationID'],o.get('idProduct')))
            walk(o.get('IORegistryEntryChildren',[]))
    walk(plistlib.loads(r.stdout));require(len(found)==1,'Подключите ровно одно Samsung USB-устройство');return next(iter(found))

@contextlib.contextmanager
def exclusive():
    base=pathlib.Path.home()/ 'Library/Application Support/SpiderConnect';base.mkdir(mode=0o700,parents=True,exist_ok=True)
    with (base/'usb.lock').open('a') as f:
        try:fcntl.flock(f,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:raise Invalid('Другая USB-операция уже выполняется')
        yield

def capture(output,log):
    with exclusive():
        h=heimdall();single_samsung();run([h,'detect'],log,20)
        with tempfile.TemporaryDirectory(prefix='spu-pit-') as d:
            p=pathlib.Path(d)/'device.pit';run([h,'download-pit','--output',str(p),'--no-reboot'],log,90)
            require(p.stat().st_size<=PIT_LIMIT,'PIT слишком большой');raw=p.read_bytes();pit_entries(raw)
            with pathlib.Path(output).open('xb') as f:f.write(raw)
    return dict(ok=True,message='PIT сохранён. Перезапустите Download Mode перед следующей USB-операцией.',pit_sha256=hash_bytes(raw))

def release_id(m):return hash_bytes(json.dumps(m,sort_keys=True,separators=(',',':')).encode())

def install(package,key,log,confirmed,expected_build,expected_id,expected_key=None):
    require(confirmed=='SM-G960F-UNLOCKED-BACKUP','Нет подтверждения оператора')
    require(pathlib.Path(package).suffix.lower()=='.spu','Для записи нужен файл .spu, не обычный ZIP')
    with exclusive(),tempfile.TemporaryDirectory(prefix='spu-install-') as t:
        d=pathlib.Path(t); public=pathlib.Path(key).read_bytes();require(len(public)==32 and (expected_key is None or hash_bytes(public)==expected_key),'Доверенный ключ изменился'); (d/'pinned.pub').write_bytes(public);m=stage(package,d/'pinned.pub',d);require(m['build']==expected_build and release_id(m)==expected_id,'Пакет изменился после подтверждения');h=heimdall();identity=single_samsung();run([h,'detect'],log,20)
        p=d/'device.pit';run([h,'download-pit','--output',str(p),'--no-reboot'],log,90)
        require(p.stat().st_size<=PIT_LIMIT,'PIT слишком большой');check_pit(m,p.read_bytes());require(single_samsung()==identity,'USB-устройство изменилось')
        args=[h,'flash','--resume']
        # Only approved fixed names; no --pit, no --repartition, no bootloader/modem/userdata.
        for x in m['images']:args.extend(['--'+x['partition'],str(d/(x['role']+'.img'))])
        # No host timeout or automatic retry during a destructive write. Heimdall reboots by default.
        run(args,log)
    return dict(ok=True,manifest=m,message='Heimdall завершил запись и запросил перезагрузку. Проверьте фактическую загрузку Spyder OS на телефоне.')

def main():
    p=argparse.ArgumentParser(description=__doc__);s=p.add_subparsers(dest='cmd',required=True)
    for cmd in ('verify','install'):
        a=s.add_parser(cmd);a.add_argument('package');a.add_argument('--public-key',required=True)
        if cmd=='install':a.add_argument('--log',required=True);a.add_argument('--confirm',required=True);a.add_argument('--expected-build',required=True,type=int);a.add_argument('--expected-id',required=True);a.add_argument('--expected-key',required=True)
    a=s.add_parser('capture-pit');a.add_argument('output');a.add_argument('--log',required=True)
    a=s.add_parser('pack');a.add_argument('output');a.add_argument('--private-key',required=True);a.add_argument('--version',required=True);a.add_argument('--build',type=int,required=True);a.add_argument('--image',action='append',required=True);a.add_argument('--pit',required=True);a.add_argument('--block-bytes',required=True,type=int,choices=[512,4096])
    a=p.parse_args()
    try:
        if a.cmd=='verify':r=verify_any(a.package,a.public_key)
        elif a.cmd=='install':r=install(a.package,a.public_key,a.log,a.confirm,a.expected_build,a.expected_id,a.expected_key)
        elif a.cmd=='capture-pit':r=capture(a.output,a.log)
        else:r=pack(a.output,a.private_key,a.version,a.build,a.image,a.pit,a.block_bytes)
        print(json.dumps(r,ensure_ascii=False));return 0
    except (OSError,ValueError,RuntimeError,zipfile.BadZipFile,subprocess.SubprocessError,KeyError,TypeError,struct.error) as e:
        print(json.dumps(dict(ok=False,message=str(e)),ensure_ascii=False));return 1
if __name__=='__main__':sys.exit(main())
