import sys, pathlib, tempfile, unittest, struct, zipfile, json, unittest.mock as mock, contextlib
backend=pathlib.Path(sys.argv.pop(1)).resolve();sys.path.insert(0,str(backend.parent));import install as i;import spu

def pit():
    raw=bytearray(28+132*3);struct.pack_into('<II',raw,0,0x12349876,3)
    for n,name in enumerate(('BOOT','SYSTEM','RECOVERY')):
        off=28+n*132;struct.pack_into('<9I',raw,off,0,2,n+1,0,0,0,64,0,0);raw[off+36:off+36+len(name)]=name.encode()
    return bytes(raw)
class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.t=tempfile.TemporaryDirectory();self.addCleanup(self.t.cleanup);self.d=pathlib.Path(self.t.name);spu.keygen(self.d/'keys');self.pub=self.d/'keys/release-public.key';self.priv=self.d/'keys/release-private.key';self.pit=self.d/'device.pit';self.pit.write_bytes(pit());self.boot=self.d/'boot.img';self.boot.write_bytes(b'ANDROID!'+bytes(2040));self.root=self.d/'root.img';self.root.write_bytes(bytes(1080)+b'\x53\xef'+bytes(966));self.package=self.d/'release.spu';self.m=i.pack(self.package,self.priv,'0.2.0',2,['boot='+str(self.boot),'rootfs='+str(self.root)],self.pit,512)['manifest'];self.log=self.d/'log'
    def test_release_verify(self):self.assertEqual(i.verify_any(self.package,self.pub)['release_id'],i.release_id(self.m))
    def test_wrong_pit(self):self.assertRaises(spu.Invalid,i.check_pit,self.m,pit()+b'x')
    def test_bad_pit(self):self.assertRaises(spu.Invalid,i.pit_entries,b'bad')
    def test_capacity(self):
        self.m['images'][0]['size']=1000000;self.assertRaises(spu.Invalid,i.check_pit,self.m,pit())
    def test_bad_boot(self):
        self.boot.write_bytes(b'not boot');self.assertRaises(spu.Invalid,i.pack,self.d/'bad.spu',self.priv,'0.2.0',2,['boot='+str(self.boot),'rootfs='+str(self.root)],self.pit,512)
    def test_review_only(self):
        p=self.d/'review.spu';spu.pack(p,self.priv,'0.2.0',2,['rootfs='+str(self.root)]);self.assertTrue(i.verify_any(p,self.pub)['ok']);
        with tempfile.TemporaryDirectory() as t:self.assertRaises(spu.Invalid,i.stage,p,self.pub,t)
    def test_tampered(self):
        p=self.d/'tamper.spu'
        with zipfile.ZipFile(self.package) as z,zipfile.ZipFile(p,'w') as w:
            for n in z.namelist():w.writestr(n,z.read(n)+(b'X' if n=='images/boot.img' else b''))
        self.assertRaises(spu.Invalid,i.verify_any,p,self.pub)
    def test_partition_allowlist(self):
        self.m['images'][0]['partition']='USERDATA';self.assertRaises(spu.Invalid,i.validate,self.m)
    def test_mock_flash(self):
        calls=[]
        def run(args,log,timeout=None):
            calls.append(args)
            if args[1]=='download-pit':pathlib.Path(args[args.index('--output')+1]).write_bytes(pit())
        with mock.patch.object(i,'exclusive',contextlib.nullcontext),mock.patch.object(i,'heimdall',return_value='/fake/heimdall'),mock.patch.object(i,'single_samsung',return_value=(1,2)),mock.patch.object(i,'run',side_effect=run):
            result=i.install(self.package,self.pub,self.log,'SM-G960F-UNLOCKED-BACKUP',2,i.release_id(self.m));self.assertTrue(result['ok']);self.assertEqual([a[1] for a in calls],['detect','download-pit','flash']);self.assertIn('--resume',calls[-1]);self.assertNotIn('--repartition',calls[-1]);self.assertIn('--BOOT',calls[-1]);self.assertIn('--SYSTEM',calls[-1])
    def test_mock_wrong_pit_no_flash(self):
        calls=[]
        def run(args,log,timeout=None):
            calls.append(args)
            if args[1]=='download-pit':pathlib.Path(args[args.index('--output')+1]).write_bytes(pit()+b'changed')
        with mock.patch.object(i,'exclusive',contextlib.nullcontext),mock.patch.object(i,'heimdall',return_value='/fake/heimdall'),mock.patch.object(i,'single_samsung',return_value=(1,2)),mock.patch.object(i,'run',side_effect=run):
            self.assertRaises(spu.Invalid,i.install,self.package,self.pub,self.log,'SM-G960F-UNLOCKED-BACKUP',2,i.release_id(self.m));self.assertEqual([a[1] for a in calls],['detect','download-pit'])
    def test_changed_release(self):
        with mock.patch.object(i,'exclusive',contextlib.nullcontext),mock.patch.object(i,'heimdall') as h:
            self.assertRaises(spu.Invalid,i.install,self.package,self.pub,self.log,'SM-G960F-UNLOCKED-BACKUP',2,'0'*64);h.assert_not_called()
    def test_no_consent(self):self.assertRaises(spu.Invalid,i.install,self.package,self.pub,self.log,'',2,i.release_id(self.m))
    def test_signed_zip_not_flashable(self):
        p=self.d/'release.zip';p.write_bytes(self.package.read_bytes())
        with mock.patch.object(i,'heimdall') as h:
            self.assertRaises(spu.Invalid,i.install,p,self.pub,self.log,'SM-G960F-UNLOCKED-BACKUP',2,i.release_id(self.m));h.assert_not_called()
if __name__=='__main__':unittest.main(verbosity=2)
