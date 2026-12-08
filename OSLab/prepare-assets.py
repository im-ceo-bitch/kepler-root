#!/usr/bin/env python3
"""Install verified original fonts into the generated build tree (never source tree)."""
import argparse, hashlib, io, os, tarfile, urllib.request, zipfile
from pathlib import Path

ASSETS = (
    ('Inter-4.1.zip', 'https://github.com/rsms/inter/releases/download/v4.1/Inter-4.1.zip',
     '9883fdd4a49d4fb66bd8177ba6625ef9a64aa45899767dde3d36aa425756b11e',
     'InterVariable.ttf', 'LICENSE.txt', 'InterVariable.ttf', 'Inter-LICENSE.txt'),
    ('cupertino_icons-2.0.0.tar.gz', 'https://pub.dev/api/archives/cupertino_icons-2.0.0.tar.gz',
     'b7cc2390aac296c083bea762859413eb1cf5b630c70e0c7e4d831018f762a8b2',
     'assets/CupertinoIcons.ttf', 'LICENSE', 'CupertinoIcons.ttf', 'Cupertino-LICENSE.txt'),
)

def prepare(output, cache):
    output.mkdir(parents=True, exist_ok=True)
    cache.mkdir(parents=True, exist_ok=True)
    for filename, url, digest, font, license_file, dest, license_dest in ASSETS:
        path = cache / filename
        if not path.exists():
            temp = cache / (filename + '.part')
            try:
                req = urllib.request.Request(url, headers={'User-Agent':'Spyder-OS-Assets/1.0'})
                with urllib.request.urlopen(req, timeout=60) as response:
                    data = response.read(64 * 1024 * 1024 + 1)
                if len(data) > 64 * 1024 * 1024 or hashlib.sha256(data).hexdigest() != digest:
                    raise ValueError(f'Unexpected download hash or size: {filename}')
                temp.write_bytes(data); temp.replace(path)
            finally:
                if temp.exists(): temp.unlink()
        data = path.read_bytes()
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError(f'Asset archive SHA-256 mismatch: {path}')
        if filename.endswith('.zip'):
            with zipfile.ZipFile(io.BytesIO(data)) as archive:
                parts = archive.read(font), archive.read(license_file)
        else:
            with tarfile.open(fileobj=io.BytesIO(data), mode='r:gz') as archive:
                parts = archive.extractfile(font).read(), archive.extractfile(license_file).read()
        for name, content in zip((dest, license_dest), parts):
            (output / name).write_bytes(content)
        print(f'Verified {filename}')

if __name__ == '__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--output',type=Path,required=True)
    parser.add_argument('--cache',type=Path,default=Path(os.environ.get('SPYDER_ASSET_CACHE',str(Path.home()/'.cache/spyder-assets'))))
    args=parser.parse_args(); prepare(args.output,args.cache)
