"""Variant C: Root Authority (admin) vs Treasury Authority (financial).

Fully isolated: a throwaway home in a temp dir, a throwaway Devnet whose genesis
is produced by the real `spider-root-validate` helper, and a fake engine whose
"validators" and "gateway" are inert sleep processes. Nothing binds production
ports (the HTTP API under test listens on an ephemeral loopback port) and no
production file is read or written.
"""
import json, os, secrets, signal, socket, sqlite3, subprocess, sys, tempfile, threading, time, unittest
from pathlib import Path
from unittest.mock import patch
from urllib.request import Request, urlopen
from urllib.error import HTTPError
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives import serialization

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/'Node'))
import service
from service import (RootService, Rejected, initialize, encoded, preimage, Server, Handler,
                     ADMIN_ROUTES, TREASURY_ROUTES, route_authority, treasury_proof_message, device_proof_message)

REAL_ENGINE = ROOT/'Engine'
HELPER = REAL_ENGINE/'target/release/spider-root-validate'
FIELDS = ['chain_id','sender','recipient','asset_id','amount','nonce','gas_limit','max_fee_per_gas','expiry_height']

def public(key): return key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw).hex()

def fake_engine(base):
    """Real genesis tooling + real Python verifiers; inert processes instead of signers/gateway."""
    engine = base/'engine'; (engine/'target/release').mkdir(parents=True); (engine/'gateway').mkdir()
    os.symlink(HELPER, engine/'target/release/spider-root-validate')
    validator = engine/'target/release/spider-validator'
    validator.write_text('#!/bin/sh\nwhile [ ! -f "$SPYDER_ROOT_STOP_FILE" ]; do /bin/sleep 0.05; done\n'); validator.chmod(0o700)
    os.symlink(REAL_ENGINE/'testnet', engine/'testnet')
    real = REAL_ENGINE/'gateway/spider_wallet_gateway.py'
    (engine/'gateway/spider_wallet_gateway.py').write_text(
        'import importlib.util,os,time\n'
        f'_s=importlib.util.spec_from_file_location("_real_gateway",{str(real)!r})\n'
        '_m=importlib.util.module_from_spec(_s);_s.loader.exec_module(_m)\n'
        'pubkey_address=_m.pubkey_address;transaction_id=_m.transaction_id;encode_field=_m.encode_field\n'
        'if __name__=="__main__":\n'
        ' while not os.path.exists(os.environ["SPYDER_ROOT_STOP_FILE"]):time.sleep(0.05)\n')
    return engine

class FakeResponse:
    def __init__(self, status, data): self.status = status; self.raw = encoded(data)
    def read(self, *_): return self.raw
    def __enter__(self): return self
    def __exit__(self, *a): return False

@unittest.skipUnless(HELPER.is_file(), 'spider-root-validate not built')
class AuthorityTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(); base = Path(self.temp.name)
        self.home = base/'data'; self.engine = fake_engine(base)
        self.admin = Ed25519PrivateKey.generate(); self.treasury = Ed25519PrivateKey.generate()
        initialize(self.home, public(self.admin))
        self.root = RootService(self.home, self.engine)
        self.gw = self.root.gateway_module()
        self.treasury_address = self.gw.pubkey_address(bytes.fromhex(public(self.treasury)))
        self.admin_address = self.gw.pubkey_address(bytes.fromhex(public(self.admin)))
        # Real genesis via the chain's own validation helper (no mocks).
        self.created = self.root.configure({'treasury': self.treasury_address, 'supply_spd': '1000'})['manifest']
        # Never touch production RPC ports from tests.
        self.root.rpc = lambda path: None
        self.consensus = {'state': 'unavailable', 'common_height': None, 'block_hash': None, 'nodes': []}
        self.root.consensus = lambda: self.consensus
        self.server = Server(('127.0.0.1', 0), Handler); self.server.root = self.root
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True); self.thread.start()
        self.base = f'http://127.0.0.1:{self.server.server_port}'
    def tearDown(self):
        self.server.shutdown(); self.server.server_close(); self.thread.join()
        self.root.close(); self.root.notifications.close(); self.root.db.close(); self.temp.cleanup()

    # --- HTTP helpers -----------------------------------------------------
    def call(self, method, path, payload=None, key=None, nonce=None, stamp=None, server_id=None, session=None):
        body = b'' if payload is None else encoded(payload)
        key = key or self.admin; stamp = str(stamp or int(time.time())); nonce = nonce or secrets.token_hex(16)
        msg = preimage(server_id or self.root.server_id, stamp, nonce, method, path, body, session)
        headers = {'X-Root-Key': public(key), 'X-Root-Time': stamp, 'X-Root-Nonce': nonce,
                   'X-Root-Signature': key.sign(msg).hex(), 'Content-Type': 'application/json'}
        if session is not None: headers['X-Root-Session']=session
        req = Request(self.base+path, data=body if method == 'POST' else None, headers=headers, method=method)
        try:
            with urlopen(req) as res: return res.status, json.load(res)
        except HTTPError as e: return e.code, json.load(e)
    def signed_transfer(self, key, sender=None, amount=10, nonce=0):
        p = {'chain_id': 'spider-devnet-1', 'sender': sender or self.gw.pubkey_address(bytes.fromhex(public(key))),
             'recipient': self.gw.pubkey_address(bytes.fromhex(public(Ed25519PrivateKey.generate()))),
             'asset_id': 'SPD', 'amount': amount, 'nonce': nonce, 'gas_limit': 21000, 'max_fee_per_gas': 1, 'expiry_height': 50}
        data = b'SPIDER/TX/TRANSFER/V1\0'
        for f in FIELDS[:4]: t = p[f].encode(); data += len(t).to_bytes(4, 'big')+t
        for f in FIELDS[4:]: data += p[f].to_bytes(8, 'big')
        return {'payload': p, 'public_key': public(key), 'signature': key.sign(data).hex()}
    def proof(self, key, stamp=None, nonce=None, server_id=None, admin_key=None):
        m = self.root.manifest(); stamp = stamp or int(time.time()); nonce = nonce or secrets.token_hex(16)
        msg = treasury_proof_message(server_id or self.root.server_id, m['chain_id'], m['genesis_hash'], m['treasury'],
                                     admin_key or self.root.owner, stamp, nonce)
        return {'public_key': public(key), 'signature': key.sign(msg).hex(), 'timestamp': stamp, 'nonce': nonce}
    def pending(self): return self.root.db.execute('SELECT * FROM pending').fetchone()

    # --- Root Authority ---------------------------------------------------
    def open_session(self,key=None,label='Test Mac'):
        code,value=self.call('POST','/admin/sessions/open',{'label':label,'platform':'mac'},key=key)
        self.assertEqual(code,200,value)
        return value['session_id']

    def test_session_enforcement_binding_and_end(self):
        self.root.sessions_required=True
        self.assertEqual(self.call('GET','/admin/status')[0],401)
        sid=self.open_session(); other=self.open_session(label='Second Mac')
        nonce=secrets.token_hex(16)
        self.assertEqual(self.call('GET','/admin/status',session=sid,nonce=nonce)[0],200)
        self.assertEqual(self.call('GET','/admin/status',session=sid,nonce=nonce)[0],409)
        self.assertEqual(self.call('GET','/admin/status',session=sid,server_id='1'*32)[0],401)
        code,value=self.call('GET','/admin/sessions',session=other)
        self.assertEqual(code,200); self.assertEqual({e['id'] for e in value['sessions'] if e['current']},{other})
        self.assertEqual(self.call('POST','/admin/sessions/end',{'session_id':sid},session=other)[0],200)
        self.assertEqual(self.call('GET','/admin/status',session=sid)[0],401)
        self.assertEqual(self.call('GET','/admin/status',session=other)[0],200)
        self.assertEqual(self.call('POST','/admin/devices/revoke',{'public_key':public(self.admin)},session=other)[0],409)

    def test_session_revocation_scope_and_treasury_stay_independent(self):
        key=Ed25519PrivateKey.generate()
        with self.root.lock,self.root.db:self.root.db.execute('INSERT INTO root_devices VALUES (?,?)',(public(key),int(time.time())))
        owner=self.open_session(); device=self.open_session(key)
        self.assertEqual(self.call('GET','/admin/status',key=key,session=owner)[0],401)
        self.assertEqual(self.call('GET','/admin/sessions',key=key,session=device)[1]['sessions'][0]['id'],device)
        self.assertEqual(self.call('POST','/admin/sessions/end',{'session_id':owner},key=key,session=device)[0],404)
        self.assertEqual(self.call('GET','/admin/devices',key=key,session=device)[0],403)
        self.assertNotEqual(self.call('POST','/admin/treasury/authority',self.proof(self.admin),session=owner)[0],200)
        self.assertEqual(self.call('POST','/admin/devices/revoke',{'public_key':public(key)},session=owner)[0],200)
        with self.root.lock,self.root.db:
            self.assertIsNotNone(self.root.db.execute('SELECT ended FROM root_sessions WHERE id=?',(device,)).fetchone()[0])
            self.root.db.execute('INSERT INTO root_devices VALUES (?,?)',(public(key),int(time.time())))
        self.assertEqual(self.call('GET','/admin/status',key=key,session=device)[0],401)

    def test_session_expiry_limit_and_poll_does_not_replace_action(self):
        self.assertEqual(self.call('GET','/admin/status')[0],200)
        sid=self.open_session()
        self.assertEqual(self.call('POST','/admin/network/autostart',{'enabled':False},session=sid)[0],200)
        self.assertEqual(self.call('GET','/admin/status',session=sid)[0],200)
        self.assertEqual(self.call('GET','/admin/sessions',session=sid)[1]['sessions'][0]['last_action'],'/admin/network/autostart')
        with patch.object(service,'SESSION_MAX',1):
            self.assertEqual(self.call('POST','/admin/sessions/open',{'label':'Test','platform':'mac'})[0],409)
        with self.root.lock,self.root.db:self.root.db.execute('UPDATE root_sessions SET expires=0 WHERE id=?',(sid,))
        self.assertEqual(self.call('GET','/admin/status',session=sid)[0],401)
        self.assertNotEqual(self.open_session(),sid)

    def test_qr_pairing_requires_owner_approval_and_is_one_time(self):
        create='/admin/pair/create'; status='/admin/pair/status'; approve='/admin/pair/approve'; claim='/pair/claim'
        device=Ed25519PrivateKey.generate(); other=Ed25519PrivateKey.generate()
        code, invitation=self.call('POST',create,{})
        self.assertEqual(code,200)
        self.assertEqual(invitation['server_id'],self.root.server_id)
        ticket={'invitation':invitation['invitation']}
        self.assertEqual(self.call('POST',claim,ticket,key=device,server_id='0'*32)[0],401)
        self.assertEqual(self.call('POST',claim,ticket,key=self.treasury)[0],422)
        self.assertEqual(self.call('POST',claim,ticket,key=device),(200,{'status':'awaiting_approval'}))
        self.assertEqual(self.call('POST',claim,ticket,key=other)[0],409)
        self.assertEqual(self.call('GET','/admin/status',key=device)[0],401)
        self.assertEqual(self.call('POST',status,ticket,key=device)[0],401)
        self.assertEqual(self.call('POST',status,ticket)[1]['public_key'],public(device))
        self.assertEqual(self.call('POST',approve,dict(ticket,public_key=public(other)))[0],409)
        self.assertEqual(self.call('POST',approve,dict(ticket,public_key=public(device))),(200,{'status':'device_enrolled'}))
        self.assertEqual(self.call('GET','/admin/status',key=device)[0],200)
        self.assertEqual(self.call('POST',create,{},key=device)[0],403)
        self.assertEqual(self.call('POST',claim,ticket,key=other)[0],404)
        self.assertEqual(self.call('POST','/admin/devices/revoke',{'public_key':public(device)})[0],200)
        self.assertEqual(self.call('GET','/admin/status',key=device)[0],401)

    def test_qr_pairing_expiry_and_rotation(self):
        create='/admin/pair/create'; claim='/pair/claim'; approve='/admin/pair/approve'
        first=self.call('POST',create,{})[1]['invitation']
        second=self.call('POST',create,{})[1]['invitation']
        device=Ed25519PrivateKey.generate()
        self.assertEqual(self.call('POST',claim,{'invitation':first},key=device)[0],404)
        self.assertEqual(self.call('POST',claim,{'invitation':second},key=device)[0],200)
        with self.root.lock, self.root.db:
            self.root.db.execute('UPDATE root_pairing SET expires=?',(int(time.time()),))
        self.assertEqual(self.call('POST',approve,{'invitation':second,'public_key':public(device)})[0],404)
        self.assertEqual(self.call('GET','/admin/status',key=device)[0],401)

    def test_foreign_admin_key_is_401(self):
        status, body = self.call('GET', '/admin/status', key=Ed25519PrivateKey.generate())
        self.assertEqual((status, body['error']), (401, 'unauthorized'))
        # Even the treasury key is NOT an admin key.
        status, _ = self.call('GET', '/admin/status', key=self.treasury); self.assertEqual(status, 401)
    def test_replayed_nonce_and_expired_or_wrong_server_are_rejected(self):
        nonce = secrets.token_hex(16)
        self.assertEqual(self.call('GET', '/admin/status', nonce=nonce)[0], 200)
        self.assertEqual(self.call('GET', '/admin/status', nonce=nonce), (409, {'error': 'replayed_request'}))
        self.assertEqual(self.call('GET', '/admin/status', stamp=int(time.time())-61)[0], 401)
        self.assertEqual(self.call('GET', '/admin/status', stamp=int(time.time())+61)[0], 401)
        self.assertEqual(self.call('GET', '/admin/status', server_id='0'*32), (401, {'error': 'invalid_signature'}))
    def test_admin_key_can_view_start_stop_without_treasury(self):
        status, body = self.call('GET', '/admin/status')
        self.assertEqual(status, 200); self.assertTrue(body['configured'])
        self.assertEqual(body['manifest']['genesis_hash'], self.created['genesis_hash'])
        self.assertEqual(body['manifest']['treasury'], self.treasury_address)
        self.assertEqual(sum(v['running'] for v in body['validators']), 0)
        self.assertEqual(self.call('POST', '/admin/network/start', {}), (200, {'status': 'starting'}))
        status, body = self.call('GET', '/admin/status')
        self.assertEqual(sum(v['running'] for v in body['validators']), 4); self.assertTrue(body['gateway_running'])
        self.assertTrue(body['desired_running'])
        self.assertEqual(self.call('POST', '/admin/network/stop', {}), (200, {'status': 'stopping'}))
        deadline = time.monotonic() + 5
        while self.root.stopping and time.monotonic() < deadline:
            self.root.advance_stop(); time.sleep(0.05)
        self.assertFalse(self.root.stopping)
        status, body = self.call('GET', '/admin/status')
        self.assertEqual(sum(v['running'] for v in body['validators']), 0); self.assertFalse(body['desired_running'])
        self.assertFalse(self.root.auto_marker.exists())
        self.assertTrue((self.home/'autostart').exists())  # recovery evidence only
        self.assertEqual(self.call('GET', '/admin/treasury')[0], 200)  # read-only balance view is admin
        status, body = self.call('GET', '/admin/authority')
        self.assertEqual(body['treasury'], {'address': self.treasury_address, 'key_on_server': False, 'proof': 'SPYDER/ROOT/TREASURY-AUTHORITY/V1'})
    def test_second_device_can_control_network_but_not_move_funds_or_enroll(self):
        def request(device):
            key=public(device);stamp=int(time.time());nonce=secrets.token_hex(16)
            signature=device.sign(device_proof_message(self.root.server_id,public(self.admin),key,stamp,nonce)).hex()
            return {'public_key':key,'timestamp':stamp,'nonce':nonce,'signature':signature}
        enroll='/admin/devices/enroll';revoke='/admin/devices/revoke'
        device=Ed25519PrivateKey.generate();proof=request(device)
        self.assertEqual(self.call('POST',enroll,request(self.treasury)),(422,{'error':'treasury_key_cannot_administer'}))
        self.assertEqual(self.call('POST',enroll,proof)[0],200)
        self.assertEqual(self.call('GET','/admin/status',key=device)[0],200)
        self.assertEqual(self.call('POST','/admin/network/start',{},key=device)[0],200)
        self.assertEqual(self.call('POST','/admin/network/stop',{},key=device)[0],200)
        self.assertEqual(self.call('POST',enroll,request(Ed25519PrivateKey.generate()),key=device)[0],403)
        self.assertEqual(self.call('POST','/admin/network/autostart',{'enabled':True},key=device)[0],403)
        self.assertEqual(self.call('POST','/admin/treasury/transfer',self.signed_transfer(device),key=device)[0],403)
        self.assertEqual(self.call('POST','/admin/treasury/authority',self.proof(self.treasury,admin_key=public(device)),key=device)[0],200)
        self.assertEqual(self.call('POST',revoke,{'public_key':public(device)})[0],200)
        self.assertEqual(self.call('GET','/admin/status',key=device)[0],401)
        with self.root.lock:
            self.root.db.close()
            self.root.db = sqlite3.connect(self.home/'admin.sqlite3',check_same_thread=False)
        self.assertEqual(self.call('GET','/admin/status',key=device)[0],401)
        self.assertEqual(self.call('POST',enroll,proof)[0],409)
        self.assertEqual(self.call('GET','/admin/status')[0],200)
    def test_network_create_cannot_replace_existing_manifest(self):
        before = (self.root.network/'manifest.json').read_bytes()
        status, body = self.call('POST', '/admin/network/create', {'treasury': self.admin_address, 'supply_spd': '5'})
        self.assertEqual((status, body['error']), (409, 'network_already_exists'))
        self.assertEqual(before, (self.root.network/'manifest.json').read_bytes())
    def test_unknown_route_is_404_and_routes_are_classified(self):
        self.assertEqual(self.call('POST', '/admin/treasury/mint', {})[0], 404)
        self.assertFalse(ADMIN_ROUTES & TREASURY_ROUTES)
        for r in [('POST', '/admin/treasury/transfer'), ('POST', '/admin/treasury/retry'), ('POST', '/admin/treasury/authority')]:
            self.assertEqual(route_authority(*r), 'treasury')
        for r in [('POST', '/admin/network/start'), ('POST', '/admin/network/stop'), ('GET', '/admin/status')]:
            self.assertEqual(route_authority(*r), 'admin')

    # --- Treasury Authority ----------------------------------------------
    def test_transfer_without_treasury_key_is_rejected(self):
        self.consensus = {'state': 'agreed', 'common_height': 3}
        with patch('service.urlopen') as remote:
            # Admin key signing its own transfer.
            self.assertEqual(self.call('POST', '/admin/treasury/transfer', self.signed_transfer(self.admin)),
                             (403, {'error': 'treasury_authority_required'}))
            # Admin key claiming the treasury as sender.
            forged = self.signed_transfer(self.admin, sender=self.treasury_address)
            self.assertEqual(self.call('POST', '/admin/treasury/transfer', forged)[0], 403)
            # Treasury public key but signature by the admin key.
            good = self.signed_transfer(self.treasury); bad = dict(good); bad['signature'] = forged['signature']
            self.assertEqual(self.call('POST', '/admin/treasury/transfer', bad), (422, {'error': 'invalid_treasury_signature'}))
            # Unsigned / malformed.
            self.assertEqual(self.call('POST', '/admin/treasury/transfer', {})[0], 422)
            # Stopped networks must not retry; an active network still needs a pending transfer.
            self.assertEqual(self.call('POST', '/admin/treasury/retry', {}), (503, {'error': 'network_not_running'}))
            self.root.desired_running = True
            self.assertEqual(self.call('POST', '/admin/treasury/retry', {}), (409, {'error': 'no_pending_transfer'}))
            remote.assert_not_called()
        self.assertIsNone(self.pending())
    def test_transfer_signed_by_wrong_address_key_is_rejected(self):
        self.consensus = {'state': 'agreed', 'common_height': 3}
        other = Ed25519PrivateKey.generate()
        with patch('service.urlopen') as remote:
            self.assertEqual(self.call('POST', '/admin/treasury/transfer', self.signed_transfer(other)),
                             (403, {'error': 'treasury_authority_required'}))
            remote.assert_not_called()
        self.assertIsNone(self.pending())
    def test_transfer_signed_by_treasury_key_is_accepted(self):
        self.root.desired_running = True  # simulate active mode with a mocked gateway
        self.consensus = {'state': 'agreed', 'common_height': 3}
        tx = self.signed_transfer(self.treasury); txid = self.gw.transaction_id(tx)
        seen = []
        def gateway(req, timeout=0):
            seen.append(json.loads(req.data)); return FakeResponse(202, {'id': txid, 'status': 'queued_locally_not_finalized'})
        with patch('service.urlopen', side_effect=gateway), patch('service.read_all', return_value=[None]*4):
            self.assertEqual(self.call('POST', '/admin/treasury/transfer', tx), (200, {'status': 'queued_not_finalized', 'id': txid}))
            self.assertEqual(seen, [tx])  # exactly the treasury-signed bytes are forwarded
            self.assertIsNotNone(self.pending())
            # Retry re-delivers only the stored treasury-signed transaction.
            self.assertEqual(self.call('POST', '/admin/treasury/retry', {}), (200, {'status': 'queued_not_finalized', 'id': txid}))
        # A treasury transfer still needs the admin request signature.
        self.assertEqual(self.call('POST', '/admin/treasury/transfer', tx, key=self.treasury)[0], 401)
    def test_treasury_proof(self):
        self.assertEqual(self.call('POST', '/admin/treasury/authority', self.proof(self.treasury)),
                         (200, {'status': 'treasury_verified', 'address': self.treasury_address}))
        self.assertEqual(self.call('POST', '/admin/treasury/authority', self.proof(self.admin)),
                         (403, {'error': 'treasury_authority_required'}))
        self.assertEqual(self.call('POST', '/admin/treasury/authority', self.proof(Ed25519PrivateKey.generate()))[0], 403)
        p = self.proof(self.treasury)
        self.assertEqual(self.call('POST', '/admin/treasury/authority', p)[0], 200)
        self.assertEqual(self.call('POST', '/admin/treasury/authority', p), (409, {'error': 'replayed_request'}))
        self.assertEqual(self.call('POST', '/admin/treasury/authority', self.proof(self.treasury, stamp=int(time.time())-120)),
                         (422, {'error': 'treasury_proof_expired'}))
        self.assertEqual(self.call('POST', '/admin/treasury/authority', self.proof(self.treasury, server_id='0'*32))[0], 422)
        self.assertEqual(self.call('POST', '/admin/treasury/authority', self.proof(self.treasury, admin_key='0'*64))[0], 422)

    def test_proof_message_vector_shared_with_app(self):
        import hashlib
        m = treasury_proof_message('a'*32, 'spider-devnet-1', 'b'*64, 'spider1mqq4e5hn7se0r9n357er25k59y8s3ct758jvln', 'c'*64, 1800000000, 'd'*32)
        self.assertEqual(hashlib.sha256(m).hexdigest(), '1674d0f7437a3c7e66b1f59bcb2110133826ae49e9150f27238c4411c766976c')

    # --- Owner rule: no implicit start --------------------------------------
    def test_monitor_never_starts_or_restarts_outside_run_mode(self):
        with patch.object(self.root, 'spawn') as spawn:
            self.root.monitor_once(); spawn.assert_not_called()

def free_port():
    s = socket.socket(); s.bind(('127.0.0.1', 0)); port = s.getsockname()[1]; s.close(); return port

@unittest.skipUnless(HELPER.is_file(), 'spider-root-validate not built')
class BootTests(unittest.TestCase):
    def test_service_boot_without_autostart_spawns_nothing(self):
        with tempfile.TemporaryDirectory() as temp:
            base = Path(temp); engine = fake_engine(base); home = base/'data'
            initialize(home, public(Ed25519PrivateKey.generate()))
            # Disabled marker like production; must not be treated as run mode.
            (home/'autostart.disabled-by-test').write_text('1')
            port = free_port()
            proc = subprocess.Popen([sys.executable, str(ROOT/'Node/service.py'), '--home', str(home), '--engine', str(engine), '--port', str(port)],
                                    stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
            try:
                for _ in range(50):
                    try:
                        with urlopen(f'http://127.0.0.1:{port}/health', timeout=1) as r: health = json.load(r); break
                    except OSError: time.sleep(0.1)
                else: self.fail('service did not start')
                self.assertEqual(health['server_id'], json.loads((home/'owner.json').read_text())['server_id'])
                children = subprocess.run(['pgrep', '-P', str(proc.pid)], capture_output=True, text=True).stdout.split()
                self.assertEqual(children, [])
                self.assertFalse((home/'autostart').exists())
            finally:
                proc.send_signal(signal.SIGTERM); proc.wait(timeout=10); proc.stderr.close()

if __name__ == '__main__': unittest.main()
