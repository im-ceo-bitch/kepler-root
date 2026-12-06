#!/usr/bin/env python3
import importlib.util, json, pathlib, sys, tempfile, unittest, warnings, zipfile
BACKEND=pathlib.Path(sys.argv.pop(1)).resolve()
spec=importlib.util.spec_from_file_location('spu',BACKEND); spu=importlib.util.module_from_spec(spec);spec.loader.exec_module(spu)
class PackageTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup);self.d=pathlib.Path(self.tmp.name)
        spu.keygen(self.d/'keys');self.priv=self.d/'keys/release-private.key';self.pub=self.d/'keys/release-public.key'
        self.image=self.d/'test.img';self.image.write_bytes(b'SPYDER TEST ONLY\x00'*4096)
        self.package=self.d/'good.spu';spu.pack(self.package,self.priv,'0.1.0',30,['rootfs='+str(self.image)])
    def change(self,filename,fn=None,extra=None,compression=zipfile.ZIP_STORED):
        output=self.d/filename
        with zipfile.ZipFile(self.package) as z,zipfile.ZipFile(output,'w',compression=compression) as out:
            for i in z.infolist():
                b=z.read(i);b=fn(i.filename,b) if fn else b
                if b is not None:out.writestr(i.filename,b)
            if extra:
                with warnings.catch_warnings():
                    warnings.simplefilter('ignore');out.writestr(*extra)
        return output
    def test_valid(self): self.assertTrue(spu.verify(self.package,self.pub)['ok'])
    def test_wrong_key(self):
        spu.keygen(self.d/'other');self.assertRaises(spu.Invalid,spu.verify,self.package,self.d/'other/release-public.key')
    def test_payload_tamper(self):
        f=self.change('tamper.spu',lambda n,b:b'X'+b[1:] if n.startswith('images/') else b);self.assertRaises(spu.Invalid,spu.verify,f,self.pub)
    def test_manifest_tamper(self):
        f=self.change('manifest.spu',lambda n,b:b.replace(b'"build":30',b'"build":31') if n=='manifest.json' else b);self.assertRaises(spu.Invalid,spu.verify,f,self.pub)
    def test_duplicate_entry(self):
        f=self.change('duplicate.spu',extra=('manifest.json',b'{}'));self.assertRaises(spu.Invalid,spu.verify,f,self.pub)
    def test_path_traversal(self):
        f=self.change('traversal.spu',extra=('../boot.img',b'bad'));self.assertRaises(spu.Invalid,spu.verify,f,self.pub)
    def test_compressed(self):
        f=self.change('compressed.spu',compression=zipfile.ZIP_DEFLATED);self.assertRaises(spu.Invalid,spu.verify,f,self.pub)
    def test_wrong_signed_target(self):
        with zipfile.ZipFile(self.package) as z: m=json.loads(z.read('manifest.json'))
        m['model']='SM-G960U';raw=json.dumps(m).encode();msg=self.d/'msg';msg.write_bytes(spu.DOMAIN+raw);sig=self.d/'sig';spu.crypto('sign',self.priv,msg,sig)
        f=self.change('wrongmodel.spu',lambda n,b:raw if n=='manifest.json' else sig.read_bytes() if n=='signature.ed25519' else b);self.assertRaises(spu.Invalid,spu.verify,f,self.pub)
    def test_missing_image(self):
        f=self.change('missing.spu',lambda n,b:None if n.startswith('images/') else b);self.assertRaises(spu.Invalid,spu.verify,f,self.pub)
    def test_refuse_overwrite(self): self.assertRaises(spu.Invalid,spu.pack,self.package,self.priv,'0.1.0',30,['rootfs='+str(self.image)])
    def test_refuse_key_overwrite(self): self.assertRaises(spu.Invalid,spu.keygen,self.d/'keys')
    def test_zip_review_only_rejected(self):
        f=self.d/'rootfs.zip'
        with zipfile.ZipFile(f,'w') as z:z.writestr('rootfs.img',b'not a signed package')
        self.assertRaises(spu.Invalid,spu.verify,f,self.pub)
if __name__=='__main__':unittest.main(verbosity=2)
