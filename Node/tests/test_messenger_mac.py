"""Isolated launchd contract tests (no real macOS launchctl calls)."""
import hashlib, json, os, plistlib, secrets, struct, sys, tempfile, threading, time, unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch, Mock
from urllib.request import Request, urlopen
from urllib.error import HTTPError
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives import serialization
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'Node'))
from messenger_mac import MessengerMac, ControlError, JOBS, PREFIX, CHAIN, BASE, public_manifest, public_config, install_agent, write_new, rpc_node
from service import RootService, initialize, encoded, preimage, Server, Handler


def manifest_data():
    g='a'*64
    members=[{'public_key':f'{i:064x}','power':1} for i in range(1,5)]
    def text(s):return struct.pack('>I',len(s))+s.encode()
    data=b'SPIDER/BFT/VALIDATORS/V1\0'+text(CHAIN)+text(g)+struct.pack('>Q',4)
    for m in members:data+=text(m['public_key'])+struct.pack('>Q',1)
    return {'chain_id':CHAIN,'genesis_hash':g,'validator_set_hash':hashlib.sha256(data).hexdigest(),'base_port':BASE,'validators':{'chain_id':CHAIN,'genesis_hash':g,'members':members}}


def config_data(manifest):
    return {'version':1,'anchor':{k:manifest[k] for k in ('chain_id','genesis_hash','validator_set_hash')},'validators':manifest['validators'],
            'proof_origins':['https://proof.example'], 'directory_origins':['https://directory.example'], 'identity_submit_origin':'https://id.example',
            'relay_addresses':['/ip4/192.0.2.1/tcp/443/p2p/test'],'listen_addresses':['/ip4/0.0.0.0/tcp/0'],
            'max_age_ms':300000,'max_future_ms':10000,'minimum_height':0}


class FakeLaunchd:
    def __init__(self):self.calls=[];self.loaded=set();self.disabled=set();self.fail=None
    def __call__(self,args,**kwargs):
        self.calls.append(args)
        op=args[1];target=args[2] if len(args)>2 else ''
        if args[0]=='/bin/ps':return SimpleNamespace(returncode=0,stdout='123 1.25 2048\n',stderr='')
        if self.fail==op:return SimpleNamespace(returncode=1,stdout='',stderr='Permission denied')
        if op=='print':
            if target in self.loaded:return SimpleNamespace(returncode=0,stdout='state = running\n pid = 123\n runs = 2\n last exit code = 0\n secret = do-not-export\n',stderr='')
            return SimpleNamespace(returncode=1,stdout='',stderr='Could not find service')
        if op=='disable':self.disabled.add(target)
        if op=='enable':self.disabled.discard(target)
        if op=='bootout':self.loaded.discard(target)
        if op=='bootstrap':self.loaded.add(target+'/'+Path(args[3]).stem)
        return SimpleNamespace(returncode=0,stdout='',stderr='')


class MacControlTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        home=Path(self.temp.name);self.fake=FakeLaunchd()
        self.m=MessengerMac(home,agents=home/'agents',run=self.fake,platform='darwin')
        self.m.agents.mkdir()
    def provision(self,job='relay'):
        install_agent(self.m,job,['/bin/echo','local-only-secret'])
    def pins(self):
        self.m.home.mkdir(mode=0o700,exist_ok=True);d=self.m.home/'names';d.mkdir(mode=0o700)
        data=manifest_data();write_new(d/'network.json',encoded(data));return data
    def test_provision_is_disabled_and_never_overwrites(self):
        self.provision();label=self.m.domain+'/'+PREFIX+'relay'
        self.assertIn(label,self.fake.disabled);self.assertNotIn(label,self.fake.loaded)
        before=self.m.path('relay').read_bytes()
        with self.assertRaises(SystemExit):self.provision()
        self.assertEqual(before,self.m.path('relay').read_bytes())
        self.assertEqual(self.m.path('relay').stat().st_mode&0o777,0o600)
    def test_start_stop_restart_and_status(self):
        self.provision();self.assertEqual(self.m.observed('relay')['state'],'stopped')
        self.assertEqual(self.m.action('relay','start')['status'],'start_requested')
        result=self.m.status();job=next(j for j in result['jobs'] if j['id']=='relay')
        self.assertEqual((job['state'],job['pid'],job['cpu_pct'],job['rss_bytes']),('running',123,1.25,2097152))
        self.assertNotIn('secret',json.dumps(result))
        self.assertEqual(self.m.action('relay','restart')['status'],'restart_requested')
        self.assertEqual(self.m.action('relay','stop')['status'],'stop_requested')
        self.assertEqual(self.m.observed('relay')['state'],'stopped')
        self.assertTrue(all(c[0] in ('/bin/launchctl','/bin/ps') for c in self.fake.calls))
    def test_invalid_agent_action_and_unknown_state_fail_closed(self):
        with self.assertRaises(ControlError):self.m.action('com.spyder.root.node','stop')
        with self.assertRaises(ControlError):self.m.action('mailbox','start')
        self.provision();self.fake.fail='print'
        with self.assertRaises(ControlError):self.m.action('relay','start')
        self.assertEqual(self.m.observed('relay')['state'],'unknown')
        self.fake.fail=None
        self.m.path('relay').chmod(0o644)
        with self.assertRaises(ControlError):self.m.action('relay','start')
    def test_failed_bootout_never_bootstraps(self):
        self.provision();self.m.action('relay','start');self.fake.calls.clear();self.fake.fail='bootout'
        with self.assertRaises(ControlError):self.m.action('relay','restart')
        self.assertFalse(any(c[1]=='bootstrap' for c in self.fake.calls))
    def test_names_requires_valid_manifest_before_start(self):
        self.provision('names')
        with self.assertRaises(ControlError):self.m.action('names','start')
        data=self.pins();self.assertEqual(self.m.manifest()['genesis_hash'],data['genesis_hash'])
        self.assertEqual(self.m.action('names','start')['status'],'start_requested')
        data['validators']['members'][0]['power']=2;(self.m.home/'names/network.json').write_bytes(encoded(data))
        self.assertIsNone(self.m.manifest())
        with self.assertRaises(ControlError):self.m.action('names','restart')
        self.assertEqual(self.m.action('names','stop')['status'],'stop_requested')
    def test_export_requires_matching_public_config_and_safe_permissions(self):
        m=self.pins();c=config_data(m)
        with self.assertRaises(ControlError):self.m.export()
        path=self.m.home/'network-config.json';write_new(path,encoded(c))
        self.assertEqual(json.loads(self.m.export()),c)
        for field,value in [('token','private'),('identity_submit_origin','https://secret:pw@example.com'),('identity_submit_origin','https://id.example/?key=secret'),('anchor',{'chain_id':'spider-devnet-1'})]:
            path.write_bytes(encoded({**c,field:value}))
            with self.assertRaises(ControlError):self.m.export()
        path.write_bytes(encoded(c));path.chmod(0o644)
        with self.assertRaises(ControlError):self.m.export()
    def test_symlinks_rejected(self):
        self.provision();path=self.m.path('relay');outside=path.with_name('other.plist');path.rename(outside);path.symlink_to(outside)
        with self.assertRaises(ControlError):self.m.action('relay','start')
    def test_rpc_observation_never_claims_finality(self):
        manifest=self.pins();response=Mock(status=200);response.read.return_value=encoded({'chain_id':CHAIN,'genesis_hash':manifest['genesis_hash'],'real_spd':False,'height':10})
        with patch('messenger_mac.http.client.HTTPConnection') as connection:
            connection.return_value.getresponse.return_value=response
            self.assertEqual(rpc_node(0,manifest),{'id':0,'state':'responding','height':10})
            connection.assert_called_once_with('127.0.0.1',BASE+20,timeout=1.25)
            response.read.return_value=encoded({'chain_id':'spider-devnet-1','genesis_hash':manifest['genesis_hash'],'real_spd':False,'height':10})
            self.assertEqual(rpc_node(0,manifest)['state'],'mismatch')


def pub(key):return key.public_key().public_bytes(serialization.Encoding.Raw,serialization.PublicFormat.Raw).hex()
class MessengerRouteTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.home=Path(self.temp.name)/'data';self.key=Ed25519PrivateKey.generate();initialize(self.home,pub(self.key))
        self.root=RootService(self.home,ROOT/'Engine');self.root.messenger=Mock();self.root.messenger.status.return_value={'jobs':[]};self.root.messenger.action.return_value={'status':'start_requested'}
        self.server=Server(('127.0.0.1',0),Handler);self.server.root=self.root
        self.thread=threading.Thread(target=self.server.serve_forever,daemon=True);self.thread.start()
    def tearDown(self):
        self.server.shutdown();self.server.server_close();self.thread.join();self.root.close();self.root.notifications.close();self.root.db.close();self.temp.cleanup()
    def request(self,method,path,payload=None,sid=None,key=None,nonce=None):
        key=key or self.key;body=b'' if payload is None else encoded(payload);stamp=str(int(time.time()));nonce=nonce or secrets.token_hex(16)
        h={'X-Root-Key':pub(key),'X-Root-Time':stamp,'X-Root-Nonce':nonce,'X-Root-Signature':key.sign(preimage(self.root.server_id,stamp,nonce,method,path,body,sid)).hex(),'Content-Type':'application/json'}
        if sid:h['X-Root-Session']=sid
        r=Request(f'http://127.0.0.1:{self.server.server_port}'+path,data=body if method=='POST' else None,headers=h,method=method)
        try:
            with urlopen(r,timeout=3) as f:return f.status,json.load(f)
        except HTTPError as e:return e.code,json.load(e)
    def open(self):
        status,body=self.request('POST','/admin/sessions/open',{'label':'iPhone','platform':'iphone'});self.assertEqual(status,200);return body['session_id']
    def test_requires_signed_managed_session_and_rejects_replay(self):
        path='/admin/messenger/action';data={'service':'names','action':'start'}
        self.assertEqual(self.request('POST',path,data)[0],401)
        sid=self.open();nonce=secrets.token_hex(16)
        self.assertEqual(self.request('POST',path,data,sid,key=Ed25519PrivateKey.generate())[0],401)
        self.assertEqual(self.request('POST',path,data,sid,nonce=nonce),(200,{'status':'start_requested'}))
        self.assertEqual(self.request('POST',path,data,sid,nonce=nonce)[0],409)
        self.root.messenger.action.assert_called_once_with('names','start')
        result=self.request('GET','/admin/messenger/status',sid=sid)[1];self.assertEqual(result['events'][0]['action'],path+'/names/start')
        self.assertEqual(self.request('POST','/admin/sessions/end',{'session_id':sid},sid)[0],200)
        self.assertEqual(self.request('GET','/admin/messenger/status',sid=sid)[0],401)
    def test_no_remote_shell_paths_or_extra_fields(self):
        sid=self.open();path='/admin/messenger/action'
        for data in ({'service':'../../etc','action':'start'},{'service':'relay','action':'rm -rf /'},{'service':'relay','action':'start','argv':['/bin/sh']},{'service':'relay','action':{}},{}):
            self.assertEqual(self.request('POST',path,data,sid)[0],400)
        self.root.messenger.action.assert_not_called()
        self.assertFalse(self.root.network.exists())
    def test_failure_audited_and_config_not_exposed_without_session(self):
        self.root.messenger.export.return_value='{"version":1}'
        self.assertEqual(self.request('GET','/admin/messenger/config')[0],401)
        sid=self.open();self.assertEqual(self.request('GET','/admin/messenger/config',sid=sid),(200,{'json':'{"version":1}'}))
        self.root.messenger.action.side_effect=ControlError('unknown_agent_state')
        self.assertEqual(self.request('POST','/admin/messenger/action',{'service':'relay','action':'stop'},sid),(409,{'error':'unknown_agent_state'}))
        self.assertEqual(self.request('GET','/admin/messenger/status',sid=sid)[1]['events'][0]['result'],'unknown_agent_state')

if __name__=='__main__':unittest.main()
