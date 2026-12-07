import sys, pathlib, tempfile, unittest, struct, zipfile, json, unittest.mock as mock, contextlib
backend=pathlib.Path(sys.argv.pop(1)).resolve();sys.path.insert(0,str(backend.parent));import install as i;import spu
import install_guard as g
import preflight_011 as pf

def pit():
    raw=bytearray(28+132*5);struct.pack_into('<II',raw,0,0x12349876,5)
    for n,name in enumerate(('BOOT','SYSTEM','RECOVERY','DTB','DTBO')):
        off=28+n*132;struct.pack_into('<9I',raw,off,0,2,n+1,0,0,0,64,0,0);raw[off+36:off+36+len(name)]=name.encode()
    return bytes(raw)
class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.t=tempfile.TemporaryDirectory();self.addCleanup(self.t.cleanup);self.d=pathlib.Path(self.t.name);spu.keygen(self.d/'keys');self.pub=self.d/'keys/release-public.key';self.priv=self.d/'keys/release-private.key';self.pit=self.d/'device.pit';self.pit.write_bytes(pit());self.boot=self.d/'boot.img';self.boot.write_bytes(b'ANDROID!'+bytes(2040));self.root=self.d/'root.img';self.root.write_bytes(bytes(1080)+b'\x53\xef'+bytes(966));self.package=self.d/'release.spu';self.m=i.pack(self.package,self.priv,'0.2.0',2,['boot='+str(self.boot),'rootfs='+str(self.root)],self.pit,512)['manifest'];self.log=self.d/'log';self.journals=self.d/'journals';self.journals.mkdir();self.jpatch=mock.patch.object(g,'journal_dir',return_value=self.journals);self.jpatch.start();self.addCleanup(self.jpatch.stop)
    def ready(self):
        d=self.d/'prepared';d.mkdir();(d/'backup').mkdir();data=pit();(d/'device.pit').write_bytes(data)
        parts={k:{'bytes':32768,'path':'/dev/block/'+v} for k,v in pf.PARTS.items()};device=dict(model='SM-G960F',codename='starlte',serial_sha256='a'*64,partitions=parts,battery=dict(preflight_range=True,health='Good',capacity=85,temp=270))
        records={}
        for name in parts:
            b=(name.encode()*32768)[:32768];b=(self.boot.read_bytes().ljust(32768,b'\0') if name=='BOOT' else self.root.read_bytes().ljust(32768,b'\0') if name=='SYSTEM' else b);p=d/'backup'/(name+'.img');p.write_bytes(b);records[name]=dict(path=p.name,bytes=len(b),sha256=g.sha(b))
        bm=dict(schema=1,model='SM-G960F',codename='starlte',serial_sha256='a'*64,partitions=records);(d/'backup/backup.json').write_text(json.dumps(bm));(d/'backup/BACKUP_READ_COMPLETE').touch()
        build=dict(model='SM-G960F',variant='005',shell_watchdog_fix_reported=True)
        for name,path in [('BOOT',self.boot),('SYSTEM',self.root)]:
            b=path.read_bytes();(d/(name+'.img')).write_bytes(b);build[name]=dict(path=name,bytes=len(b),sha256=g.sha(b))
        c=dict(schema=1,status='INSTALLATION_016_REVIEW_ONLY',target='SM-G960F/starlte',first_profile='005',build_identity=dict(build=2),flash_allowed=False,install_allowed=False,hardware_verified=False,boot=dict(path='BOOT',size=build['BOOT']['bytes'],sha256=build['BOOT']['sha256']),rootfs=dict(path='SYSTEM',size=build['SYSTEM']['bytes'],sha256=build['SYSTEM']['sha256']))
        handoff=dict(status='PREPARED_REVIEW_ONLY',variant='005',build=build,device=device,pit=pf.pit_units(data,parts),backup=pf.backup_verify(d/'backup',device),flash_allowed=False,install_allowed=False,hardware_verified=False,restore_verified=False);(d/'handoff.json').write_text(json.dumps(handoff))
        p=dict(schema=1,status='PREPARED_016_REVIEW_ONLY',contract=c,handoff_sha256=g.sha((d/'handoff.json').read_bytes()),pit_sha256=g.sha(data),backup_manifest_sha256=g.sha((d/'backup/backup.json').read_bytes()),flash_allowed=False,install_allowed=False,hardware_verified=False);(d/'preparation-016.json').write_text(json.dumps(p))
        v=i.pack_prepared(d,self.priv,self.pub,'0.1.0',g.ACK);self.package=d/'candidate.spu';self.m=v['manifest'];self.auth=v['authorization_id'];return d
    def install_args(self):return (self.package,self.pub,self.log,'SM-G960F-UNLOCKED-BACKUP',2,i.release_id(self.m),g.sha(self.pub.read_bytes()),self.auth)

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
        self.ready();calls=[]
        def run(args,log,timeout=None):
            calls.append(args)
            if args[1]=='download-pit':pathlib.Path(args[args.index('--output')+1]).write_bytes(pit())
        with mock.patch.object(i,'exclusive',contextlib.nullcontext),mock.patch.object(i,'heimdall',return_value='/fake/heimdall'),mock.patch.object(i,'single_samsung',return_value=(1,2)),mock.patch.object(i,'run',side_effect=run):
            result=i.install(*self.install_args());self.assertTrue(result['ok']);self.assertEqual([a[1] for a in calls],['detect','download-pit','flash']);self.assertIn('--resume',calls[-1]);self.assertNotIn('--repartition',calls[-1]);self.assertIn('--BOOT',calls[-1]);self.assertIn('--SYSTEM',calls[-1])
    def test_mock_wrong_pit_no_flash(self):
        self.ready();calls=[]
        def run(args,log,timeout=None):
            calls.append(args)
            if args[1]=='download-pit':pathlib.Path(args[args.index('--output')+1]).write_bytes(pit()+b'changed')
        with mock.patch.object(i,'exclusive',contextlib.nullcontext),mock.patch.object(i,'heimdall',return_value='/fake/heimdall'),mock.patch.object(i,'single_samsung',return_value=(1,2)),mock.patch.object(i,'run',side_effect=run):
            self.assertRaises(spu.Invalid,i.install,*self.install_args());self.assertEqual([a[1] for a in calls],['detect','download-pit'])
    def test_changed_release(self):
        self.ready()
        with mock.patch.object(i,'exclusive',contextlib.nullcontext),mock.patch.object(i,'heimdall') as h:
            self.assertRaises(spu.Invalid,i.install,self.package,self.pub,self.log,'SM-G960F-UNLOCKED-BACKUP',2,'0'*64,g.sha(self.pub.read_bytes()),self.auth);h.assert_not_called()
    def test_no_consent(self):self.assertRaises(spu.Invalid,i.install,self.package,self.pub,self.log,'',2,i.release_id(self.m))
    def test_signed_zip_not_flashable(self):
        p=self.d/'release.zip';p.write_bytes(self.package.read_bytes())
        with mock.patch.object(i,'heimdall') as h:
            self.assertRaises(spu.Invalid,i.install,p,self.pub,self.log,'SM-G960F-UNLOCKED-BACKUP',2,i.release_id(self.m));h.assert_not_called()
    def test_no_authorization(self):
        self.assertFalse(i.verify_any(self.package,self.pub)['install_ready'])
        with mock.patch.object(i,'heimdall') as h:
            self.assertRaises((spu.Invalid,FileNotFoundError),i.install,self.package,self.pub,self.log,'SM-G960F-UNLOCKED-BACKUP',2,i.release_id(self.m),g.sha(self.pub.read_bytes()),'a'*64);h.assert_not_called()
    def test_backup_corruption(self):
        d=self.ready();(d/'backup/BOOT.img').write_bytes(b'bad')
        with mock.patch.object(i,'heimdall') as h:
            self.assertRaises(ValueError,i.install,*self.install_args());h.assert_not_called()
    def test_authorization_tamper(self):
        self.ready();j,_=g.receipt_paths(self.package);j.write_bytes(j.read_bytes()+b' ');self.assertRaises(spu.Invalid,i.verify_any,self.package,self.pub)
    def test_expired_authorization(self):
        self.ready()
        with mock.patch.object(g.time,'time',return_value=g.time.time()+90000):self.assertRaises(spu.Invalid,i.verify_any,self.package,self.pub)
    def test_pending_and_replay(self):
        self.ready();p=g.begin(self.auth,i.release_id(self.m));self.assertRaises(spu.Invalid,g.available,self.auth);g.returned(p);g.close(i.release_id(self.m),'BOOT-CHECKED');self.assertRaises(spu.Invalid,g.available,self.auth)
    def test_flash_failure_keeps_journal(self):
        self.ready()
        def run(args,log,timeout=None):
            if args[1]=='download-pit':pathlib.Path(args[args.index('--output')+1]).write_bytes(pit())
            if args[1]=='flash':raise spu.Invalid('simulated disconnect')
        with mock.patch.object(i,'exclusive',contextlib.nullcontext),mock.patch.object(i,'heimdall',return_value='/fake/heimdall'),mock.patch.object(i,'single_samsung',return_value=(1,2)),mock.patch.object(i,'run',side_effect=run):
            self.assertRaises(spu.Invalid,i.install,*self.install_args());self.assertTrue(g.pending().exists());self.assertRaises(spu.Invalid,g.available,self.auth)
    def test_restore_same_session(self):
        self.ready();g.begin(self.auth,i.release_id(self.m));calls=[]
        def run(args,log,timeout=None):
            calls.append(args)
            if args[1]=='download-pit':pathlib.Path(args[args.index('--output')+1]).write_bytes(pit())
            if args[1]=='flash':
                self.assertEqual(pathlib.Path(args[args.index('--BOOT')+1]).read_bytes(),(self.package.parent/'backup/BOOT.img').read_bytes())
                self.assertEqual(pathlib.Path(args[args.index('--SYSTEM')+1]).read_bytes(),(self.package.parent/'backup/SYSTEM.img').read_bytes())
        with mock.patch.object(i,'exclusive',contextlib.nullcontext),mock.patch.object(i,'heimdall',return_value='/fake/heimdall'),mock.patch.object(i,'single_samsung',return_value=(1,2)),mock.patch.object(i,'run',side_effect=run):
            args=(self.package,self.pub,self.log,'SM-G960F-RESTORE-ORIGINAL-BOOT-SYSTEM',g.sha(self.pub.read_bytes()));self.assertTrue(i.restore(*args)['ok']);self.assertEqual([a[1] for a in calls],['detect','download-pit','flash']);self.assertEqual(json.loads(g.pending().read_text())['status'],'RESTORE_RETURNED_BOOT_UNVERIFIED');self.assertRaises(spu.Invalid,i.restore,*args)
    def test_restore_no_pending(self):
        self.ready()
        with mock.patch.object(i,'heimdall') as h:
            self.assertRaises((ValueError,FileNotFoundError),i.restore,self.package,self.pub,self.log,'SM-G960F-RESTORE-ORIGINAL-BOOT-SYSTEM',g.sha(self.pub.read_bytes()));h.assert_not_called()
if __name__=='__main__':unittest.main(verbosity=2)
