import base64, hashlib, json, os, secrets, sys, tempfile, time, unittest
from pathlib import Path
from unittest.mock import patch
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, ed25519
from cryptography.hazmat.primitives.asymmetric.utils import encode_dss_signature
ROOT=Path(__file__).resolve().parents[2]
sys.path[:0]=[str(ROOT/'Node'),str(ROOT/'Engine/testnet'),str(ROOT/'Engine/gateway')]
from notifications import Notifications, APNs, validate_subscription, wallet_message
from local_testnet import verify_block, transaction_id, encode_str, u64, pubkey_address
from consensus import FINALITY
from supervisor import last_network_exit, sample_processes
from backup_local import backup

GENESIS='a'*64;TOKEN='b'*64;ENV='sandbox';MANIFEST={'genesis_hash':GENESIS}
VECTOR=json.loads((ROOT/'Engine/test-vectors/transfer-v1.json').read_text())
# Actual Ed25519 signed SPD transfer, not the repository's tUSD test vector.
key=ed25519.Ed25519PrivateKey.from_private_bytes(bytes(range(32)))
pk=key.public_key().public_bytes(serialization.Encoding.Raw,serialization.PublicFormat.Raw)
transfer=dict(VECTOR['payload'],sender=pubkey_address(pk),asset_id='SPD')
preimage=b'SPIDER/TX/TRANSFER/V1\0'+b''.join(encode_str(transfer[k]) for k in ('chain_id','sender','recipient','asset_id'))+b''.join(u64(transfer[k]) for k in ('amount','nonce','gas_limit','max_fee_per_gas','expiry_height'))
TX={'payload':transfer,'public_key':pk.hex(),'signature':key.sign(preimage).hex()}

def block(height,prev,txs):
    assert len(txs)<=1
    root=hashlib.sha256(b'SPIDER/TX_TREE/LEAF/V1\0'+encode_str(transaction_id(txs[0])) if txs else b'SPIDER/TX_TREE/EMPTY/V1\0').hexdigest()
    value={'height':height,'prev_hash':prev,'timestamp_ms':height*1000,'transactions':txs,'transactions_root':root,'state_root':'b'*64}
    value['hash']=hashlib.sha256(b'SPIDER/BLOCK/V1\0'+u64(height)+encode_str(prev)+u64(height*1000)+encode_str(root)+encode_str(value['state_root'])).hexdigest()
    return value

class NotificationTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.home=Path(self.temp.name);self.n=Notifications(self.home);self.addCleanup(lambda:self.n.close())
    def signed(self,action='register'):
        key=ed25519.Ed25519PrivateKey.generate();pk=key.public_key().public_bytes(serialization.Encoding.Raw,serialization.PublicFormat.Raw)
        body={'address':pubkey_address(pk),'public_key':pk.hex(),'device_token':TOKEN,'environment':ENV,'timestamp':int(time.time()),'nonce':secrets.token_hex(16),'genesis_hash':GENESIS}
        body['signature']=key.sign(wallet_message(GENESIS,action,body['address'],TOKEN,ENV,body['timestamp'],body['nonce'])).hex()
        return body
    def test_signed_subscription_bound_to_address_genesis_token_environment_and_action(self):
        b=self.signed();validate_subscription(b,GENESIS,'register',pubkey_address,int(time.time()))
        for field,value in [('device_token','c'*64),('environment','production'),('genesis_hash','c'*64),('address',TX['payload']['recipient']),('timestamp',0),('nonce','c'*32)]:
            with self.assertRaises(ValueError):validate_subscription(dict(b,**{field:value}),GENESIS,'register',pubkey_address,int(time.time()))
        with self.assertRaises(ValueError):validate_subscription(b,GENESIS,'unregister',pubkey_address,int(time.time()))
    def test_nonce_survives_restart_and_unsubscribe_removes_queue(self):
        b=self.signed();args=('wallet',b['address'],TOKEN,ENV,GENESIS,1,'register',b['nonce']);self.n.subscribe(*args)
        self.n.close();self.n=Notifications(self.home)
        with self.assertRaises(ValueError):self.n.subscribe(*args)
        self.n.subscribe('root','owner',TOKEN,ENV,'',0,'register');self.n.observe('network','down','network_unavailable')
        self.assertEqual(self.n.status()['queued'],1);self.n.subscribe('root','owner',TOKEN,ENV,'',0,'unregister');self.assertEqual(self.n.status()['queued'],0)
    def test_four_matching_blocks_only_and_persistent_deduplication(self):
        a=block(1,GENESIS,[]);b=block(2,a['hash'],[TX]);blocks={1:a,2:b}
        for who in ('sender','recipient'):self.n.subscribe('wallet',TX['payload'][who],TOKEN,ENV,GENESIS,1,'register')
        health={'state':'agreed','common_height':2,'block_hash':b['hash']}
        def read(path):return [{'block':blocks[int(path.rsplit('/',1)[1])],'finality':FINALITY}]*4
        self.n.scan(MANIFEST,dict(health,state='unavailable'),read,verify_block,transaction_id);self.assertEqual(self.n.status()['queued'],0)
        self.n.scan(MANIFEST,health,lambda p:read(p)[:3],verify_block,transaction_id);self.assertEqual(self.n.status()['queued'],0)
        self.n.scan(MANIFEST,health,read,verify_block,transaction_id);self.assertEqual(self.n.status()['queued'],2)
        seen=[];self.n.deliver(lambda row:seen.append(json.loads(row['payload'])) or 200)
        self.assertEqual({p['kind'] for p in seen},{'incoming','outgoing'});self.assertNotIn(TX['payload']['sender'],str(seen));self.assertNotIn(transaction_id(TX),str(seen))
        self.n.close();self.n=Notifications(self.home);self.n.scan(MANIFEST,health,read,verify_block,transaction_id);self.assertEqual(self.n.status()['queued'],0)
    def test_conflicting_fourth_block_never_advances_cursor(self):
        a=block(1,GENESIS,[]);b=block(1,GENESIS,[TX]);self.n.subscribe('wallet',TX['payload']['sender'],TOKEN,ENV,GENESIS,1,'register')
        self.n.scan(MANIFEST,{'state':'agreed','common_height':1,'block_hash':a['hash']},lambda p:[{'block':a,'finality':FINALITY}]*3+[{'block':b,'finality':FINALITY}],verify_block,transaction_id)
        self.assertIsNone(self.n.db.execute('SELECT * FROM cursor').fetchone())
    def test_root_transition_retry_and_invalid_device(self):
        self.n.subscribe('root','owner',TOKEN,ENV,'',0,'register');self.n.observe('network','down','network_unavailable');self.n.observe('network','down','network_unavailable')
        self.assertEqual(self.n.status()['queued'],1)
        now=int(time.time());self.n.deliver(lambda row:503,now);self.assertEqual(self.n.status()['queued'],1)
        self.n.deliver(lambda row:410,now+31);self.assertEqual(self.n.status()['queued'],0);self.assertEqual(self.n.status()['subscriptions'],0)
    def test_inflight_410_does_not_remove_new_registration(self):
        self.n.subscribe('root','owner',TOKEN,ENV,'',0,'register');self.n.observe('network','down','network_unavailable')
        def send(row):self.n.subscribe('root','owner',TOKEN,ENV,'',0,'register');return 410
        self.n.deliver(send);self.assertEqual(self.n.status()['subscriptions'],1);self.assertEqual(self.n.status()['queued'],1)
    def test_apns_es256_token_and_private_configuration(self):
        key=ec.generate_private_key(ec.SECP256R1());p=self.home/'apns-key.p8';p.write_bytes(key.private_bytes(serialization.Encoding.PEM,serialization.PrivateFormat.PKCS8,serialization.NoEncryption()));p.chmod(0o600)
        c=self.home/'apns.json';c.write_text(json.dumps({'team_id':'A'*10,'key_id':'B'*10,'wallet_topic':'com.example.wallet','root_topic':'com.example.root'}));c.chmod(0o600)
        provider=APNs(self.home);jwt=provider.bearer(1000);self.assertEqual(jwt,provider.bearer(1100));self.assertNotEqual(jwt,provider.bearer(4000))
        h,b,s=jwt.split('.');sig=base64.urlsafe_b64decode(s+'==');key.public_key().verify(encode_dss_signature(int.from_bytes(sig[:32],'big'),int.from_bytes(sig[32:],'big')),(h+'.'+b).encode(),ec.ECDSA(hashes.SHA256()))
        import httpx
        def receive(request):
            self.assertEqual(request.url.host,'api.sandbox.push.apple.com')
            self.assertEqual(request.headers['apns-topic'],'com.example.wallet')
            self.assertEqual(request.headers['apns-push-type'],'alert')
            self.assertTrue(request.headers['authorization'].startswith('bearer '))
            self.assertEqual(request.url.path,'/3/device/'+TOKEN)
            return httpx.Response(200,extensions={'http_version':b'HTTP/2'})
        provider.clients['sandbox']=httpx.Client(transport=httpx.MockTransport(receive))
        try:self.assertEqual(provider.send({'environment':'sandbox','role':'wallet','token':TOKEN,'payload':'{"aps":{"alert":"test"}}','expires':100,'id':'1234'}),200)
        finally:provider.close()
        c.chmod(0o644)
        with self.assertRaises(ValueError):APNs(self.home)
    def test_backup_rejects_symlink_and_preserves_private_data(self):
        home=self.home/'data';home.mkdir(mode=0o700);(home/'ledger').write_bytes(b'unchanged')
        with patch('backup_local.assert_ports_free'):
            dest=backup(home,self.home/'backups');self.assertEqual((dest/'ledger').read_bytes(),b'unchanged')
            (home/'link').symlink_to(home/'ledger')
            with self.assertRaises(ValueError):backup(home,self.home/'backups')
    def test_supervisor_only_new_exact_terminal_network_error(self):
        log=self.home/'validator.log';log.write_bytes(b'Error: "Broken pipe (os error 32)"\n');size=log.stat().st_size
        self.assertFalse(last_network_exit(log,size,1));self.assertTrue(last_network_exit(log,0,1));self.assertFalse(last_network_exit(log,0,-9))
        with log.open('ab') as stream:stream.write(b'Error: "Ledger corrupt"\n')
        self.assertFalse(last_network_exit(log,size,1))

if __name__=='__main__':unittest.main()
