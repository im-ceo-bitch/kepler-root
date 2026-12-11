import importlib.util,json,secrets,sys,tempfile,threading,time,unittest
from pathlib import Path
from unittest.mock import patch
from urllib.request import Request,urlopen
from urllib.error import HTTPError
from types import SimpleNamespace
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives import serialization
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'Node'))
from service import RootService,Rejected,initialize,encoded,preimage,Server,Handler,device_proof_message

def public(key):return key.public_key().public_bytes(serialization.Encoding.Raw,serialization.PublicFormat.Raw).hex()
class ServiceTests(unittest.TestCase):
 def setUp(self):
  self.temp=tempfile.TemporaryDirectory();self.home=Path(self.temp.name)/'data';self.key=Ed25519PrivateKey.generate()
  initialize(self.home,public(self.key));self.root=RootService(self.home,ROOT/'Engine')
 def tearDown(self):self.root.close();self.root.notifications.close();self.root.db.close();self.temp.cleanup()
 def headers(self,method='GET',path='/admin/status',body=b'',**kwargs):
  key=kwargs.get('key',self.key);stamp=str(kwargs.get('stamp',int(time.time())));nonce=kwargs.get('nonce',secrets.token_hex(16))
  msg=preimage(kwargs.get('server',self.root.server_id),stamp,nonce,method,path,body)
  return {'X-Root-Key':public(key),'X-Root-Time':stamp,'X-Root-Nonce':nonce,'X-Root-Signature':key.sign(msg).hex()}
 def test_explorer_and_audit_signed_read_routes(self):
  for path in ['/admin/explorer/blocks/latest','/admin/audit/before/100']:
   self.assertEqual(self.root.authorize(self.headers(path=path),'GET',path,b''),public(self.key))
   with self.assertRaises(Rejected):self.root.authorize(self.headers(path=path,key=Ed25519PrivateKey.generate()),'GET',path,b'')
   with self.assertRaises(Rejected):self.root.handle('POST',path,b'{}',actor=public(self.key))
  for i in range(105):self.root.log('test/read',str(i))
  latest=self.root.handle('GET','/admin/audit',b'',actor=public(self.key))
  self.assertEqual(len(latest['entries']),100)
  old=self.root.handle('GET','/admin/audit/before/'+str(latest['next_before_id']),b'',actor=public(self.key))
  self.assertEqual(len(old['entries']),5)
  self.assertIsNone(old['next_before_id'])
  self.assertFalse(set(x['id'] for x in latest['entries']) & set(x['id'] for x in old['entries']))
 def test_valid_signature_and_persistent_replay_protection(self):
  h=self.headers();self.root.authorize(h,'GET','/admin/status',b'')
  with self.assertRaises(Rejected):self.root.authorize(h,'GET','/admin/status',b'')
  other=RootService(self.home,ROOT/'Engine')
  try:
   with self.assertRaises(Rejected):other.authorize(h,'GET','/admin/status',b'')
  finally:other.notifications.close();other.db.close()
 def test_wrong_key_expired_wrong_origin_and_modified_payload_are_rejected(self):
  cases=[self.headers(key=Ed25519PrivateKey.generate()),self.headers(stamp=int(time.time())-120),self.headers(server='other-server')]
  for h in cases:
   with self.assertRaises(Rejected):self.root.authorize(h,'GET','/admin/status',b'')
  h=self.headers('POST','/admin/network/start',b'{}')
  with self.assertRaises(Rejected):self.root.authorize(h,'POST','/admin/network/stop',b'{}')
  with self.assertRaises(Rejected):self.root.authorize(h,'POST','/admin/network/start',b'{"a":1}')
 def test_device_enrollment_revocation_and_restart(self):
  self.create()
  device=Ed25519PrivateKey.generate();key=public(device);stamp=int(time.time());nonce=secrets.token_hex(16)
  message=device_proof_message(self.root.server_id,public(self.key),key,stamp,nonce)
  payload={'public_key':key,'timestamp':stamp,'nonce':nonce,'signature':device.sign(message).hex()}
  enroll='/admin/devices/enroll';revoke='/admin/devices/revoke';owner=public(self.key)
  with self.assertRaises(Rejected):self.root.authorize(self.headers(key=device),'GET','/admin/status',b'')
  with self.assertRaises(Rejected):self.root.handle('POST',enroll,encoded(payload),actor=key)
  self.assertEqual(self.root.handle('POST',enroll,encoded(payload),actor=owner)['status'],'device_enrolled')
  reopened=RootService(self.home,ROOT/'Engine')
  try:
   self.assertEqual(reopened.authorize(self.headers(key=device),'GET','/admin/status',b''),key)
   for path in [revoke,'/admin/wallet-access','/admin/network/create']:
    with self.assertRaises(Rejected):reopened.authorize(self.headers('POST',path,key=device),'POST',path,b'')
   with self.assertRaises(Rejected):reopened.handle('POST',revoke,encoded({'public_key':owner}),actor=owner)
   self.assertEqual(reopened.handle('POST',revoke,encoded({'public_key':key}),actor=owner)['status'],'device_revoked')
   with self.assertRaises(Rejected):reopened.authorize(self.headers(key=device),'GET','/admin/status',b'')
   with self.assertRaises(Rejected):reopened.handle('POST',enroll,encoded(payload),actor=owner)
   self.assertEqual(reopened.db.execute("SELECT COUNT(*) FROM audit WHERE action LIKE '/admin/devices/%'").fetchone()[0],2)
   self.assertEqual(reopened.authorize(self.headers(),'GET','/admin/status',b''),owner)
  finally:reopened.notifications.close();reopened.db.close()
 def test_local_owner_cannot_be_replaced_silently(self):
  initialize(self.home,public(self.key))
  with self.assertRaises(SystemExit):initialize(self.home,public(Ed25519PrivateKey.generate()))
 def create(self):
  spec=importlib.util.spec_from_file_location('gateway',ROOT/'Engine/gateway/spider_wallet_gateway.py');gateway=importlib.util.module_from_spec(spec);spec.loader.exec_module(gateway)
  self.gateway=gateway;address=gateway.pubkey_address(bytes.fromhex(public(self.key)))
  def validator_run(args,**kwargs):
   value=json.loads(kwargs['input']);digest=self.root.canonical_genesis(value['genesis']);return SimpleNamespace(stdout=encoded({'genesis_hash':digest,'validators':{'chain_id':'spider-devnet-1','genesis_hash':digest,'members':value['members']}}))
  with patch.object(Path,'is_file',return_value=True),patch('service.subprocess.run',side_effect=validator_run):
   return self.root.configure({'treasury':address,'supply_spd':'1000000'})
 def test_network_creation_is_one_time_and_preserves_four_distinct_keys(self):
  self.create();configs=[json.loads((self.root.network/f'validator-{i}.json').read_text()) for i in range(4)]
  self.assertEqual(len(set(c['key_hex'] for c in configs)),4)
  self.assertEqual(len(set(c['listen'] for c in configs)),4)
  self.assertTrue(all(c['wallet_devnet_live'] for c in configs))
  self.assertTrue(all(c['genesis']==configs[0]['genesis'] for c in configs))
  self.assertEqual(configs[0]['genesis']['assets'][0]['initial_supply'],1000000*10**9)
  for p in self.root.network.glob('*.json'):self.assertEqual(p.stat().st_mode&0o777,0o600)
  before=(self.root.network/'manifest.json').read_bytes()
  with self.assertRaises(Rejected):self.root.configure({'treasury':'x','supply_spd':'1'})
  self.assertEqual(before,(self.root.network/'manifest.json').read_bytes())
 def test_startup_checks_genesis_keys_and_ports(self):
  self.create();self.assertEqual(self.root.validate_network()['network'],'DEVNET')
  p=self.root.network/'validator-0.json';original=p.read_bytes();cfg=json.loads(original)
  for field,value in [('listen','0.0.0.0:27000'),('key_hex','0'*64),('directory','/tmp/other')]:
   changed=dict(cfg);changed[field]=value;p.write_bytes(encoded(changed))
   with self.assertRaises(Rejected) as e:self.root.validate_network()
   self.assertEqual(e.exception.code,'local_network_integrity_check_failed')
  p.write_bytes(original);p.chmod(0o644)
  with self.assertRaises(Rejected):self.root.validate_network()
  p.chmod(0o600);self.assertEqual(self.root.validate_network()['network'],'DEVNET')
 def test_existing_network_missing_one_or_all_stores_fails_closed(self):
  self.create();manifest=self.root.manifest()
  # A fresh, not-yet-started network is valid.
  self.assertEqual(self.root.validate_network(),manifest)
  (self.root.home/'autostart').write_text('1')
  with self.assertRaises(Rejected) as err:self.root.validate_network()
  self.assertEqual(err.exception.code,'persisted_validator_state_missing_or_unsafe')
  (self.root.home/'autostart').unlink()
  for i in range(4):
   ledger=self.root.network/f'ledger-{i}'
   for directory in ('certified','signer/votes','signer/locks'):(ledger/directory).mkdir(parents=True)
   for name in ('certified/manifest.json','signer/identity.json','reactor.json'):(ledger/name).write_text('{}')
  self.assertEqual(self.root.validate_network(),manifest)
  (self.root.network/'ledger-0'/'signer'/'identity.json').unlink()
  with self.assertRaises(Rejected) as err:self.root.validate_network()
  self.assertEqual(err.exception.code,'persisted_validator_state_missing_or_unsafe')
 def test_first_start_marker_precedes_signer_launch_and_blocks_silent_recreate(self):
  self.create();manifest=self.root.manifest();marker=self.root.network/'started-genesis'
  def spawn(*args):self.assertEqual(marker.read_text(),manifest['genesis_hash'])
  with patch.object(Path,'is_file',return_value=True),patch.object(self.root,'spawn',side_effect=spawn) as launch:
   self.root.start();self.assertEqual(launch.call_count,5)
  (self.root.home/'autostart').unlink()
  with self.assertRaises(Rejected) as err:self.root.validate_network()
  self.assertEqual(err.exception.code,'persisted_validator_state_missing_or_unsafe')
 def test_initial_supply_bounds_and_runtime_validation_fail_closed(self):
  for bad in ['0','-1','1.5','10000000000','nan']:
   with self.assertRaises(Rejected):self.root.configure({'treasury':'spider1'+'q'*38,'supply_spd':bad})
  with patch.object(Path,'is_file',return_value=True),patch('service.subprocess.run',side_effect=ValueError()):
   with self.assertRaises(Rejected):self.root.configure({'treasury':'spider1'+'q'*38,'supply_spd':'1'})
  self.assertFalse(self.root.network.exists())
 def test_invalid_signature_never_creates_treasury_pending(self):
  self.create()
  with self.assertRaises(Rejected):self.root.transfer({'payload':{},'signature':'00','public_key':public(self.key)})
  self.assertIsNone(self.root.db.execute('SELECT * FROM pending').fetchone())
 def test_failed_restart_preflight_does_not_stop_existing_nodes(self):
  with patch.object(self.root,'validate_network',side_effect=Rejected('local_network_integrity_check_failed',409)),patch.object(self.root,'stop') as stop:
   with self.assertRaises(Rejected):self.root.handle('POST','/admin/network/restart',b'{}')
   stop.assert_not_called()
 def test_process_exit_is_visible_without_false_online(self):
  proc=SimpleNamespace(pid=123,poll=lambda: 1)
  self.root.processes['validator-0']=proc
  try:self.assertEqual(self.root.process_status(0),{'id':0,'running':False,'exit_code':1,'pid':None})
  finally:self.root.processes.clear()
 def test_unconfigured_status_is_truthful(self):
  data=self.root.status();self.assertFalse(data['configured']);self.assertIsNone(data['chain'])
  self.assertEqual(sum(v['running'] for v in data['validators']),0)
  with self.assertRaises(Rejected):self.root.start()
 def test_mainnet_readiness_is_blocked_even_for_existing_devnet(self):
  for configured in (False,True):
   if configured:self.create()
   info=self.root.status()['mainnet_readiness']
   self.assertEqual(info['controller_network'],'DEVNET')
   self.assertEqual(info['status'],'blocked')
   self.assertIs(info['live_issuance_authorized'],False)
   self.assertIn('consensus_monetary_integration',info['blockers'])
 def test_wallet_notification_subscription_requires_bearer_and_wallet_signature(self):
  from notifications import wallet_message
  self.create();self.root.desired_running=True;m=self.root.manifest();token=(self.root.network/'gateway.token').read_text().strip()
  pk=public(self.key);address=self.gateway.pubkey_address(bytes.fromhex(pk));stamp=int(time.time());nonce=secrets.token_hex(16)
  data={'address':address,'public_key':pk,'device_token':'ab'*32,'environment':'sandbox','timestamp':stamp,'nonce':nonce,'genesis_hash':m['genesis_hash']}
  data['signature']=self.key.sign(wallet_message(m['genesis_hash'],'register',address,data['device_token'],'sandbox',stamp,nonce)).hex()
  path='/v1/notifications/register';headers={'Authorization':'Bearer '+token}
  with self.assertRaises(Rejected):self.root.wallet_notifications({},path,encoded(data))
  with patch.object(self.root,'consensus',return_value={'state':'unavailable'}):
   with self.assertRaises(Rejected):self.root.wallet_notifications(headers,path,encoded(data))
  with patch.object(self.root,'consensus',return_value={'state':'agreed','common_height':12,'block_hash':'a'*64}):
   result=self.root.wallet_notifications(headers,path,encoded(data));self.assertEqual(result,{'status':'registered','delivery_configured':False})
   with self.assertRaises(ValueError):self.root.wallet_notifications(headers,path,encoded(data))
  self.assertEqual(self.root.notifications.status()['subscriptions'],1)
  self.assertEqual(self.root.notifications.db.execute('SELECT height FROM cursor').fetchone()[0],12)
 def test_root_notification_subscription_signed_admin_path(self):
  self.assertEqual(self.root.handle('POST','/admin/notifications/register',encoded({'device_token':'ab'*32,'environment':'sandbox'}))['status'],'registered')
  self.assertEqual(self.root.handle('GET','/admin/notifications',b'{}')['subscriptions'],1)
  self.assertEqual(self.root.handle('POST','/admin/notifications/unregister',encoded({'device_token':'ab'*32,'environment':'sandbox'}))['status'],'unregistered')
  self.assertEqual(self.root.notifications.status()['subscriptions'],0)
 def test_http_health_and_signed_admin_roundtrip(self):
  server=Server(('127.0.0.1',0),Handler);server.root=self.root
  thread=threading.Thread(target=server.serve_forever,daemon=True);thread.start();base=f'http://127.0.0.1:{server.server_port}'
  try:
   with urlopen(base+'/health') as res:self.assertEqual(json.load(res)['service'],'spyder-root')
   with self.assertRaises(HTTPError) as e:urlopen(base+'/admin/status')
   self.assertEqual(e.exception.code,401)
   h=self.headers()
   with urlopen(Request(base+'/admin/status',headers=h)) as res:
    status=json.load(res);self.assertFalse(status['configured']);self.assertIs(status['mainnet_readiness']['live_issuance_authorized'],False)
   with self.assertRaises(HTTPError) as e:urlopen(Request(base+'/admin/status',headers=h))
   self.assertEqual(e.exception.code,409)
  finally:server.shutdown();server.server_close();thread.join()

class TreasuryPendingTests(unittest.TestCase):
 setUp=ServiceTests.setUp
 tearDown=ServiceTests.tearDown
 create=ServiceTests.create
 def signed(self,recipient=None):
  sender=self.gateway.pubkey_address(bytes.fromhex(public(self.key)))
  dest=recipient or self.gateway.pubkey_address(bytes.fromhex(public(Ed25519PrivateKey.generate())))
  payload={'chain_id':'spider-devnet-1','sender':sender,'recipient':dest,'asset_id':'SPD','amount':10,'nonce':0,'gas_limit':21000,'max_fee_per_gas':1,'expiry_height':50}
  fields=['chain_id','sender','recipient','asset_id','amount','nonce','gas_limit','max_fee_per_gas','expiry_height']
  data=b'SPIDER/TX/TRANSFER/V1\0'
  for field in fields[:4]:
   text=payload[field].encode();data+=len(text).to_bytes(4,'big')+text
  for field in fields[4:]:data+=payload[field].to_bytes(8,'big')
  return {'payload':payload,'public_key':public(self.key),'signature':self.key.sign(data).hex()}
 def test_no_new_pending_when_four_node_agreement_missing(self):
  self.create();self.root.desired_running=True;first=self.signed()
  with patch.object(self.root,'consensus',return_value={'state':'mismatch'}),patch('service.urlopen') as remote:
   with self.assertRaises(Rejected) as e:self.root.transfer(first)
   self.assertEqual(e.exception.code,'four_validator_agreement_required');remote.assert_not_called()
  self.assertIsNone(self.root.db.execute('SELECT * FROM pending').fetchone())
 def test_lost_gateway_response_keeps_signed_payload_and_blocks_new_nonce_use(self):
  self.create();self.root.desired_running=True;first=self.signed();second=self.signed()
  with patch.object(self.root,'consensus',return_value={'state':'agreed','common_height':2}),patch('service.read_all',return_value=[None]*4),patch('service.urlopen',side_effect=OSError()):
   with self.assertRaises(Rejected):self.root.transfer(first)
   row=self.root.db.execute('SELECT payload FROM pending').fetchone();self.assertIsNotNone(row)
   stored=json.loads(row[0]);self.assertEqual(stored['signed'],first)
   with self.assertRaises(Rejected) as e:self.root.transfer(second)
   self.assertEqual(e.exception.code,'pending_transfer_exists')
 def test_finality_clears_pending_but_queued_status_does_not(self):
  self.create();self.root.desired_running=True;first=self.signed()
  with patch.object(self.root,'consensus',return_value={'state':'agreed','common_height':2}),patch('service.read_all',return_value=[None]*4),patch('service.urlopen',side_effect=OSError()):
   with self.assertRaises(Rejected):self.root.transfer(first)
  with patch.object(self.root,'consensus',return_value={'state':'agreed','common_height':2}),patch('service.read_all',return_value=[None]*4):self.assertIsNotNone(self.root.pending_state())
  with patch('service.receipt_state',return_value='finalized'):self.assertIsNone(self.root.pending_state())
  row=self.root.db.execute('SELECT result FROM audit ORDER BY id DESC LIMIT 1').fetchone()
  self.assertEqual(row[0],'finalized')

if __name__=='__main__':unittest.main()
