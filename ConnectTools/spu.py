#!/usr/bin/env python3
"""Spider Connect review package tools. No device-write functionality."""
import argparse, hashlib, json, os, pathlib, re, stat, subprocess, sys, tempfile, zipfile
SCHEMA=1
TARGET='SM-G960F'
CODENAME='starlte'
ROLES={'boot','rootfs','recovery'}
LIMIT=8*1024**3
TOTAL=12*1024**3
CHUNK=1024*1024
DOMAIN=b'SPYDER-SPU-REVIEW-V1\x00'
class Invalid(ValueError): pass

def require(condition, message):
    if not condition: raise Invalid(message)

def crypto(op,*args):
    # Fixed helper adjacent to this script; never resolved from PATH.
    binary=pathlib.Path(__file__).resolve().parent/'spu-crypto'
    p=subprocess.run([str(binary),op,*map(str,args)],capture_output=True,timeout=30)
    require(p.returncode==0, 'CryptoKit: '+(p.stderr.decode('utf-8','replace').strip() or 'операция отклонена'))
    return p.stdout

def json_unique(pairs):
    d={}
    for k,v in pairs:
        require(k not in d,'Повторяющийся ключ JSON: '+k); d[k]=v
    return d

def read_bounded(z,name,limit):
    info=z.getinfo(name)
    require(info.file_size<=limit, 'Слишком большой '+name)
    with z.open(info) as f: data=f.read(limit+1)
    require(len(data)<=limit and len(data)==info.file_size,'Неверный размер '+name)
    return data

def digest(f, limit=LIMIT):
    h=hashlib.sha256(); n=0
    while True:
        b=f.read(CHUNK)
        if not b: break
        n+=len(b); require(n<=limit,'Превышен допустимый размер образа'); h.update(b)
    return n,h.hexdigest()

def validate_manifest(m):
    require(type(m) is dict and set(m)=={'schema','product','model','codename','version','build','purpose','images'},'Неверные поля manifest')
    require(type(m['schema']) is int and m['schema']==SCHEMA and m['product']=='Spyder OS','Неподдерживаемый формат')
    require(m['model']==TARGET and m['codename']==CODENAME,'Пакет не для Galaxy S9 SM-G960F (starlte)')
    require(m['purpose']=='review-only','Эта версия принимает только review-only пакеты')
    require(type(m['version']) is str and re.fullmatch(r'[0-9]+(?:\.[0-9]+){1,3}(?:-[A-Za-z0-9.-]+)?',m['version']) and len(m['version'])<=64,'Неверная версия')
    require(type(m['build']) is int and 0<m['build']<=2**31-1,'Неверный build')
    require(type(m['images']) is list and 1<=len(m['images'])<=3,'Нет образов или слишком много образов')
    seen=set(); total=0
    for x in m['images']:
        require(type(x) is dict and set(x)=={'role','path','size','sha256'},'Неверное описание образа')
        role=x['role']; require(type(role) is str and role in ROLES and role not in seen,'Неизвестная или повторная роль')
        seen.add(role); require(x['path']==f'images/{role}.img','Недопустимый путь образа')
        require(type(x['size']) is int and 0<x['size']<=LIMIT,'Неверный размер образа')
        require(type(x['sha256']) is str and re.fullmatch(r'[0-9a-f]{64}',x['sha256']),'Неверный SHA-256')
        total+=x['size']
    require(total<=TOTAL,'Пакет слишком большой')
    return m

def inspect_archive(z):
    infos=z.infolist(); require(3<=len(infos)<=5,'Неподдерживаемый архив: нужен подписанный SPU v1, не ZIP RootFS')
    names=set()
    for i in infos:
        name=i.filename
        require(name==i.orig_filename and name not in names,'Дублирующееся или повреждённое имя ZIP')
        require(name in {'manifest.json','signature.ed25519',*(f'images/{r}.img' for r in ROLES)},'Запрещённый элемент ZIP: '+repr(name))
        require(not i.is_dir() and not (i.flag_bits & 1) and i.compress_type==zipfile.ZIP_STORED,'Поддерживаются только обычные незашифрованные ZIP_STORED элементы')
        mode=(i.external_attr>>16)&0xffff
        require(stat.S_IFMT(mode) in (0,stat.S_IFREG),'Ссылки и специальные файлы запрещены')
        require(i.file_size==i.compress_size and i.file_size<=LIMIT,'Неверный размер ZIP')
        names.add(name)
    require({'manifest.json','signature.ed25519'}<=names,'Нет manifest или подписи')
    return names

def verify(package, public_key):
    public_key=pathlib.Path(public_key); require(public_key.is_file() and public_key.stat().st_size==32,'Нужен доверенный публичный ключ Ed25519 (32 байта)')
    with zipfile.ZipFile(package,'r') as z:
        names=inspect_archive(z)
        raw=read_bounded(z,'manifest.json',65536)
        sig=read_bounded(z,'signature.ed25519',64); require(len(sig)==64,'Неверная длина подписи')
        with tempfile.TemporaryDirectory(prefix='spu-verify-') as t:
            t=pathlib.Path(t); (t/'message').write_bytes(DOMAIN+raw); (t/'sig').write_bytes(sig)
            (t/'public').write_bytes(public_key.read_bytes())
            crypto('verify',t/'public',t/'message',t/'sig')
        m=validate_manifest(json.loads(raw.decode('utf-8'),object_pairs_hook=json_unique))
        require(names=={'manifest.json','signature.ed25519',*(x['path'] for x in m['images'])},'Несовпадение manifest и содержимого ZIP')
        for x in m['images']:
            require(z.getinfo(x['path']).file_size==x['size'],'Размер образа не совпадает: '+x['role'])
            with z.open(x['path']) as f: n,h=digest(f,x['size'])
            require(n==x['size'] and h==x['sha256'],'SHA-256 не совпадает: '+x['role'])
    return {'ok':True,'manifest':m,'message':'Подпись и SHA-256 проверены. Пакет только для проверки; прошивка заблокирована.'}

def keygen(directory):
    directory=pathlib.Path(directory); directory.mkdir(mode=0o700,parents=True,exist_ok=True)
    private=directory/'release-private.key'; public=directory/'release-public.key'
    require(not private.exists() and not public.exists(),'Ключи уже существуют; перезапись запрещена')
    crypto('keygen',private,public)
    return {'ok':True,'public_key':str(public),'message':'Храните приватный ключ отдельно. Не добавляйте его в Git и не передавайте на телефон.'}

def pack(output,private,version,build,images):
    output=pathlib.Path(output); require(output.suffix=='.spu','Выходной файл должен иметь расширение .spu')
    require(not output.exists(),'Выходной файл уже существует')
    private=pathlib.Path(private); require(private.is_file() and private.stat().st_size==32,'Не найден приватный ключ Ed25519')
    require(len(images)<=3,'Слишком много образов')
    output.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.spu-build-',dir=output.parent) as td:
        td=pathlib.Path(td); items=[]; seen=set(); total=0
        # Copy + hash the exact bytes to be archived (source cannot change after hash).
        for item in images:
            role,sep,src=item.partition('='); require(sep and role in ROLES and role not in seen,'Используйте --image boot=/path, rootfs=/path, recovery=/path')
            seen.add(role); src=pathlib.Path(src); require(src.is_file(),'Образ не найден: '+str(src))
            h=hashlib.sha256(); n=0
            with src.open('rb') as f,(td/role).open('xb') as dst:
                while True:
                    b=f.read(CHUNK)
                    if not b:break
                    n+=len(b); total+=len(b); require(n<=LIMIT and total<=TOTAL,'Превышен допустимый размер'); h.update(b); dst.write(b)
            items.append({'role':role,'path':f'images/{role}.img','size':n,'sha256':h.hexdigest()})
        m=validate_manifest({'schema':SCHEMA,'product':'Spyder OS','model':TARGET,'codename':CODENAME,'version':version,'build':build,'purpose':'review-only','images':items})
        raw=json.dumps(m,ensure_ascii=False,sort_keys=True,separators=(',',':')).encode('utf-8'); (td/'message').write_bytes(DOMAIN+raw)
        crypto('sign',private,td/'message',td/'sig')
        tmp=td/'package.spu'
        with zipfile.ZipFile(tmp,'w',compression=zipfile.ZIP_STORED,allowZip64=True) as z:
            z.writestr('manifest.json',raw); z.write(td/'sig','signature.ed25519')
            for x in items:z.write(td/x['role'],x['path'])
        # Atomic publication, fail rather than overwrite an existing package.
        os.link(tmp,output)
    return {'ok':True,'package':str(output),'manifest':m,'message':'Создан подписанный review-only пакет.'}

def main():
    p=argparse.ArgumentParser(description=__doc__); s=p.add_subparsers(dest='command',required=True)
    k=s.add_parser('keygen');k.add_argument('directory')
    v=s.add_parser('verify');v.add_argument('package');v.add_argument('--public-key',required=True)
    b=s.add_parser('pack');b.add_argument('output');b.add_argument('--private-key',required=True);b.add_argument('--version',required=True);b.add_argument('--build',required=True,type=int);b.add_argument('--image',action='append',required=True)
    a=p.parse_args()
    try:
        if a.command=='verify':r=verify(a.package,a.public_key)
        elif a.command=='keygen':r=keygen(a.directory)
        else:r=pack(a.output,a.private_key,a.version,a.build,a.image)
        print(json.dumps(r,ensure_ascii=False));return 0
    except (OSError,ValueError,RuntimeError,zipfile.BadZipFile,subprocess.SubprocessError,KeyError,TypeError) as e:
        print(json.dumps({'ok':False,'message':str(e)},ensure_ascii=False));return 1
if __name__=='__main__':sys.exit(main())
