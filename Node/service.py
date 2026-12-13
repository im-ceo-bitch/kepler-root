#!/usr/bin/env python3
"""Spyder Root v1: owner-signed administration of a private four-validator devnet.
Bind to loopback; publish ONLY through a named HTTPS Cloudflare Tunnel.
The owner public key is provisioned locally. No seed/private wallet keys accepted.
"""
from __future__ import annotations
import argparse, hashlib, hmac, json, os, re, secrets, shutil, signal, sqlite3, stat, subprocess, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.request import Request, urlopen
from consensus import snapshot, read_all, read_all_detailed, receipt_state, CHAIN, FINALITY, height
from notifications import Notifications, UnavailableNotifications, WALLET_PATHS, validate_subscription, TOKEN, ENV
from supervisor import last_network_exit, sample_processes
from messenger_mac import MessengerMac, ControlError
from mainnet_readiness import readiness as mainnet_readiness
from mainnet_account_review import load_review
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey
from cryptography.hazmat.primitives import serialization

MAX_BODY=65536
HEX64=re.compile(r'^[0-9a-f]{64}$')
ADDRESS=re.compile(r'^spider1[023456789acdefghjklmnpqrstuvwxyz]{38}$')

def encoded(value): return json.dumps(value,separators=(',',':'),ensure_ascii=False).encode()
def private_write(path, value):
    path=Path(path); tmp=path.with_name(path.name+'.tmp-'+secrets.token_hex(4))
    fd=os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
    with os.fdopen(fd,'wb') as f:
        f.write(value);f.flush();os.fsync(f.fileno())
    os.replace(tmp,path)

def preimage(server_id, stamp, nonce, method, path, body, session=None):
    prefix = 'SPYDER/ROOT/REQUEST/V1\n'+server_id if session is None else 'SPYDER/ROOT/REQUEST/V2\n'+server_id+'\n'+session
    return (prefix+'\n'+stamp+'\n'+nonce+'\n'+method+'\n'+path+'\n'+hashlib.sha256(body).hexdigest()).encode()

# Two independent authorities (Variant C):
# * Root Authority: the primary owner key in owner.json and owner-enrolled device keys.
#   Every /admin request must be signed by an active key; owner-only routes stay restricted.
# * Treasury Authority: the Ed25519 key whose Spider address equals
#   manifest.treasury. It is never stored on the server. Every movement of funds
#   carries its own transaction signature verified here against manifest.treasury
#   (and again by the gateway and the chain). The admin key alone cannot move funds.
ADMIN_ROUTES=frozenset({
    ('GET','/admin/status'),('GET','/admin/audit'),('GET','/admin/notifications'),
    ('GET','/admin/messenger/status'),('GET','/admin/messenger/config'),('POST','/admin/messenger/action'),
    ('POST','/admin/sessions/open'),('GET','/admin/sessions'),('POST','/admin/sessions/end'),
    ('GET','/admin/treasury'),('GET','/admin/authority'),          # read-only views
    ('POST','/admin/network/create'),('POST','/admin/network/start'),
    ('POST','/admin/network/stop'),('POST','/admin/network/restart'),
    ('POST','/admin/wallet-access'),('POST','/admin/network/autostart'),
    ('POST','/admin/pair/create'),('POST','/admin/pair/status'),('POST','/admin/pair/approve'),
    ('GET','/admin/devices'),('POST','/admin/devices/enroll'),('POST','/admin/devices/revoke'),
    ('POST','/admin/notifications/register'),('POST','/admin/notifications/unregister'),
})
TREASURY_ROUTES=frozenset({
    ('POST','/admin/treasury/transfer'),   # body = transfer signed by the treasury key
    ('POST','/admin/treasury/retry'),      # re-delivers ONLY an already treasury-signed transfer (re-verified)
    ('POST','/admin/treasury/authority'),  # proof of treasury key possession (no state change)
})
EXPLORER_PATH=re.compile(r'/admin/explorer/(blocks/(latest|[1-9][0-9]{0,19})|transactions/[0-9a-f]{64}|accounts/spider1[023456789acdefghjklmnpqrstuvwxyz]{38}(/history/(latest|[1-9][0-9]{0,19}))?)\Z')
AUDIT_PAGE=re.compile(r'/admin/audit/before/([1-9][0-9]{0,18})\Z')
def route_authority(method,path):
    if (method,path) in TREASURY_ROUTES:return 'treasury'
    if (method,path) in ADMIN_ROUTES:return 'admin'
    if method=='GET' and EXPLORER_PATH.fullmatch(path):return 'admin'
    if method=='GET' and AUDIT_PAGE.fullmatch(path) and int(path.rsplit('/',1)[1])<2**63:return 'admin'
    return None

SESSION_OPEN='/admin/sessions/open'
SESSION_LIST='/admin/sessions'
SESSION_END='/admin/sessions/end'
SESSION_ROUTES=frozenset({SESSION_OPEN,SESSION_LIST,SESSION_END})
SESSION_TTL=12*3600
SESSION_MAX=12
SESSION_ACTIVE=90
MESSENGER_ROUTES=frozenset({'/admin/messenger/status','/admin/messenger/config','/admin/messenger/action'})
SESSION_QUIET=frozenset({SESSION_OPEN,SESSION_LIST,SESSION_END,'/admin/pair/status','/admin/messenger/status','/admin/messenger/config'})
PAIR_CLAIM='/pair/claim'
PAIR_OWNER=frozenset({'/admin/pair/create','/admin/pair/status','/admin/pair/approve'})
OWNER_ONLY=PAIR_OWNER | frozenset({'/admin/devices','/admin/devices/enroll','/admin/devices/revoke','/admin/network/create','/admin/wallet-access',
                      '/admin/notifications/register','/admin/notifications/unregister','/admin/network/autostart'})

def device_proof_message(server_id,owner,key,stamp,nonce):
    return ('SPYDER/ROOT/DEVICE-ENROLL/V1\n'+server_id+'\n'+owner+'\n'+key+'\n'+str(stamp)+'\n'+nonce).encode()

def treasury_proof_message(server_id, chain_id, genesis_hash, treasury, admin_key, stamp, nonce):
    return ('SPYDER/ROOT/TREASURY-AUTHORITY/V1\n'+server_id+'\n'+chain_id+'\n'+genesis_hash+'\n'+treasury+'\n'+admin_key+'\n'+str(stamp)+'\n'+nonce).encode()

class Rejected(Exception):
    def __init__(self,code,status=400):self.code,self.status=code,status

class RootService:
    def __init__(self,home,engine):
        self.home=Path(home).resolve();self.engine=Path(engine).resolve()
        self.config=json.loads((self.home/'owner.json').read_text())
        self.owner=self.config['public_key'];self.server_id=self.config['server_id']
        self.network=self.home/'network';self.lock=threading.RLock();self.processes={};self.handles={}
        self.messenger=MessengerMac(self.home)
        self.db=sqlite3.connect(self.home/'admin.sqlite3',check_same_thread=False)
        self.db.execute('CREATE TABLE IF NOT EXISTS nonces (nonce TEXT PRIMARY KEY, expires INTEGER NOT NULL)')
        self.db.execute('CREATE TABLE IF NOT EXISTS audit (id INTEGER PRIMARY KEY, at INTEGER, action TEXT, result TEXT)')
        self.db.execute('CREATE TABLE IF NOT EXISTS root_devices (public_key TEXT PRIMARY KEY, enrolled INTEGER NOT NULL)')
        self.sessions_required=(self.home/'require-root-sessions').is_file()
        self.db.execute('CREATE TABLE IF NOT EXISTS root_sessions (id TEXT PRIMARY KEY, owner_key TEXT NOT NULL, label TEXT NOT NULL, platform TEXT NOT NULL, created INTEGER NOT NULL, expires INTEGER NOT NULL, seen INTEGER NOT NULL, ended INTEGER, last_action TEXT, last_action_at INTEGER)')
        self.db.execute('CREATE INDEX IF NOT EXISTS root_session_owner ON root_sessions(owner_key, expires)')
        self.db.execute('DELETE FROM root_sessions WHERE ended IS NOT NULL OR expires <= ?',(int(time.time()),))
        self.db.execute('CREATE TABLE IF NOT EXISTS root_pairing (singleton INTEGER PRIMARY KEY CHECK(singleton=1), invitation TEXT NOT NULL, expires INTEGER NOT NULL, public_key TEXT)')
        self.db.execute('CREATE TABLE IF NOT EXISTS pending (singleton INTEGER PRIMARY KEY CHECK(singleton=1), payload TEXT NOT NULL)')
        self.db.commit()
        try:self.notifications = Notifications(self.home)
        except (OSError,ValueError,sqlite3.Error):self.notifications=UnavailableNotifications()
        self.resources=[];self.resource_samples=0;self.log_offsets={};self.restart_attempts={};self.restart_after={}
        self.monitor_stop = threading.Event()
        self.desired_running=False
        self.stopping=False
        self.restart_pending=False
        self.lifecycle_error=None
        self.stop_started=None
        self.service_lock_fd=None
        self.auto_marker=self.home/'auto-start-enabled'
        self.gateway_stop=self.home/'stop-gateway'
        self.validator_stop=self.home/'stop-validators'
        self.stop_live_names=set()
        self.gateway_script=self.engine/'gateway/spider_wallet_gateway.py';self._gateway_module=None
        # Same read-only block verification as the Blockchain acceptance tool.
        sys.path.insert(0,str(self.engine/'testnet'))
        from local_testnet import verify_block, transaction_id, canonical_genesis
        self.verify_block=verify_block; self.transaction_id=transaction_id; self.canonical_genesis=canonical_genesis
    def authorize(self,headers,method,path,body):
        key=headers.get('X-Root-Key','');stamp=headers.get('X-Root-Time','');nonce=headers.get('X-Root-Nonce','')
        signature=headers.get('X-Root-Signature',''); session=headers.get('X-Root-Session')
        if session is not None and (not HEX64.fullmatch(session) or path in {PAIR_CLAIM,SESSION_OPEN}):raise Rejected('invalid_session',401)
        if hasattr(headers,"get_all") and any(len(headers.get_all(h, []))>1 for h in ("X-Root-Key","X-Root-Time","X-Root-Nonce","X-Root-Signature","X-Root-Session")):raise Rejected("ambiguous_authorization",401)
        if not HEX64.fullmatch(key) or not re.fullmatch(r'[0-9]{10,12}',stamp) or not re.fullmatch(r'[0-9a-f]{32}',nonce):raise Rejected('unauthorized',401)
        now=int(time.time())
        if abs(now-int(stamp))>60 or not re.fullmatch(r'[0-9a-f]{128}',signature):raise Rejected('expired_or_invalid_signature',401)
        try: Ed25519PublicKey.from_public_bytes(bytes.fromhex(key)).verify(bytes.fromhex(signature),preimage(self.server_id,stamp,nonce,method,path,body,session))
        except Exception: raise Rejected('invalid_signature',401)
        # Claim is signed by an as-yet unenrolled key, with no access to admin routes.
        # The invitation and claim row enforce single use without allocating nonce rows.
        if method=='POST' and path==PAIR_CLAIM:return key
        with self.lock:
            if key!=self.owner:
                if self.db.execute('SELECT 1 FROM root_devices WHERE public_key=?',(key,)).fetchone() is None:
                    raise Rejected('unauthorized',401)
                if path in OWNER_ONLY:raise Rejected('owner_required',403)
            if session is not None:
                if not self.db.execute('SELECT 1 FROM root_sessions WHERE id=? AND owner_key=? AND ended IS NULL AND expires>?',(session,key,now)).fetchone():
                    raise Rejected('session_ended_or_expired',401)
            elif path!=SESSION_OPEN and (self.sessions_required or path in SESSION_ROUTES or path in MESSENGER_ROUTES):
                raise Rejected('session_required',401)
            self.db.execute('DELETE FROM nonces WHERE expires < ?',(now,))
            try:self.db.execute('INSERT INTO nonces VALUES (?,?)',(nonce,now+120));self.db.commit()
            except sqlite3.IntegrityError:
                self.db.rollback();raise Rejected('replayed_request',409)
        return key
    def session_command(self,path,b,actor,session):
        now=int(time.time())
        if path==SESSION_OPEN:
            label,platform=b.get('label'),b.get('platform')
            if (set(b)!={'label','platform'} or not isinstance(label,str) or len(label)>48 or
                    label!=label.strip() or not label or not all(c.isprintable() for c in label) or
                    platform not in ('iphone','ipad','mac','other')):
                raise Rejected('invalid_session_metadata',422)
            with self.db:
                self.db.execute('DELETE FROM root_sessions WHERE ended IS NOT NULL OR expires <= ?',(now,))
                if self.db.execute('SELECT count(*) FROM root_sessions WHERE owner_key=?',(actor,)).fetchone()[0]>=SESSION_MAX:
                    raise Rejected('session_limit_reached',409)
                sid=secrets.token_hex(32); expires=now+SESSION_TTL
                self.db.execute('INSERT INTO root_sessions VALUES (?,?,?,?,?,?,?,NULL,NULL,NULL)',(sid,actor,label,platform,now,expires,now))
                self.db.execute('INSERT INTO audit(at,action,result) VALUES(?,?,?)',(now,SESSION_OPEN,'ok'))
            return dict(session_id=sid,expires=expires)
        if path==SESSION_LIST:
            if b:raise Rejected('invalid_session_request',422)
            rows=self.db.execute("""SELECT s.id,s.owner_key,s.label,s.platform,s.created,s.expires,s.seen,s.last_action,s.last_action_at,d.enrolled
                FROM root_sessions s LEFT JOIN root_devices d ON d.public_key=s.owner_key
                WHERE s.ended IS NULL AND s.expires>? AND (s.owner_key=? OR d.public_key IS NOT NULL)
                    AND (?=? OR s.owner_key=?) ORDER BY s.seen DESC,s.created DESC LIMIT 250""",(now,self.owner,actor,self.owner,actor)).fetchall()
            return {'sessions':[dict(id=i,label=label,platform=platform,created=created,expires=expires,
                last_seen=seen,last_action=action,last_action_at=action_at,enrolled=enrolled,
                current=i==session,active=i==session or seen>=now-SESSION_ACTIVE,role='owner' if key==self.owner else 'administrator')
                for i,key,label,platform,created,expires,seen,action,action_at,enrolled in rows]}
        target=b.get('session_id')
        if set(b)!={'session_id'} or not isinstance(target,str) or not HEX64.fullmatch(target):raise Rejected('invalid_session_request',422)
        with self.db:
            if not self.db.execute('UPDATE root_sessions SET ended=? WHERE id=? AND ended IS NULL AND expires>? AND (?=? OR owner_key=?)',
                (now,target,now,actor,self.owner,actor)).rowcount:raise Rejected('session_unavailable',404)
            self.db.execute('INSERT INTO audit(at,action,result) VALUES(?,?,?)',(now,SESSION_END,'ok'))
        return {'status':'session_ended'}
    def record_session(self,session,method,path):
        if session is None:return
        now=int(time.time())
        with self.db:
            if method=='POST' and path not in SESSION_QUIET:
                self.db.execute('UPDATE root_sessions SET seen=?,last_action=?,last_action_at=? WHERE id=? AND ended IS NULL',(now,path,now,session))
            else:self.db.execute('UPDATE root_sessions SET seen=? WHERE id=? AND ended IS NULL AND seen<?',(now,session,now))

    def pairing(self,path,b,actor):
        now=int(time.time())
        if path!=PAIR_CLAIM and actor!=self.owner:raise Rejected('owner_required',403)
        if path=='/admin/pair/create':
            if b:raise Rejected('invalid_pairing_request',422)
            ticket=secrets.token_hex(32); expires=now+180
            with self.db:self.db.execute('INSERT OR REPLACE INTO root_pairing VALUES (1,?,?,NULL)',(ticket,expires))
            return dict(invitation=ticket,expires=expires,server_id=self.server_id)
        fields={'invitation','public_key'} if path=='/admin/pair/approve' else {'invitation'}
        ticket=b.get('invitation')
        if set(b)!=fields or not isinstance(ticket,str) or not HEX64.fullmatch(ticket):
            raise Rejected('invalid_pairing_request',422)
        row=self.db.execute('SELECT invitation,expires,public_key FROM root_pairing WHERE singleton=1').fetchone()
        if not row or row[1]<=now or not hmac.compare_digest(row[0],ticket):raise Rejected('pairing_unavailable',404)
        if path=='/admin/pair/status':return dict(expires=row[1],public_key=row[2])
        if path==PAIR_CLAIM:
            key=actor
            if row[2] is not None:raise Rejected('pairing_already_claimed',409)
        else:
            key=b['public_key']
            if key!=row[2]:raise Rejected('pairing_claim_changed',409)
        if not isinstance(key,str) or not HEX64.fullmatch(key):raise Rejected('invalid_device_key',422)
        if key==self.owner:raise Rejected('primary_owner_protected',409)
        manifest=self.manifest()
        if not manifest:raise Rejected('create_network_first',409)
        if self.treasury_address_of(key)==manifest['treasury']:raise Rejected('treasury_key_cannot_administer',422)
        if self.db.execute('SELECT 1 FROM root_devices WHERE public_key=?',(key,)).fetchone():
            raise Rejected('device_already_registered',409)
        with self.db:
            if path==PAIR_CLAIM:
                self.db.execute('UPDATE root_pairing SET public_key=? WHERE singleton=1',(key,))
                return {'status':'awaiting_approval'}
            self.db.execute('INSERT INTO root_devices VALUES (?,?)',(key,now))
            self.db.execute('DELETE FROM root_pairing WHERE singleton=1')
            self.db.execute('INSERT INTO audit(at,action,result) VALUES(?,?,?)',(now,path,key))
        return {'status':'device_enrolled'}

    def device_command(self,path,b):
        if path=='/admin/devices':
            rows=self.db.execute('SELECT public_key,enrolled FROM root_devices ORDER BY public_key').fetchall()
            return {'owner':self.owner,'devices':[dict(public_key=k,enrolled=t) for k,t in rows]}
        key=b.get('public_key')
        if not isinstance(key,str) or not HEX64.fullmatch(key):raise Rejected('invalid_device_key',422)
        if key==self.owner:raise Rejected('primary_owner_protected',409)
        now=int(time.time())
        if path=='/admin/devices/revoke':
            if set(b)!={'public_key'}:raise Rejected('invalid_device_request',422)
            with self.db:
                if not self.db.execute('DELETE FROM root_devices WHERE public_key=?',(key,)).rowcount:
                    raise Rejected('device_not_registered',404)
                self.db.execute('UPDATE root_sessions SET ended=? WHERE owner_key=? AND ended IS NULL',(now,key))
                self.db.execute('INSERT INTO audit(at,action,result) VALUES(?,?,?)',(now,path,key))
            return {'status':'device_revoked'}
        if set(b)!={'public_key','timestamp','nonce','signature'}:raise Rejected('invalid_device_request',422)
        stamp,nonce,sig=b['timestamp'],b['nonce'],b['signature']
        if type(stamp) is not int or abs(now-stamp)>300 or not isinstance(nonce,str) or not re.fullmatch(r'[0-9a-f]{32}',nonce) or not isinstance(sig,str) or not re.fullmatch(r'[0-9a-f]{128}',sig):
            raise Rejected('invalid_device_proof',422)
        manifest=self.manifest()
        if not manifest:raise Rejected('create_network_first',409)
        if self.treasury_address_of(key)==manifest['treasury']:raise Rejected('treasury_key_cannot_administer',422)
        try:Ed25519PublicKey.from_public_bytes(bytes.fromhex(key)).verify(bytes.fromhex(sig),device_proof_message(self.server_id,self.owner,key,stamp,nonce))
        except Exception:raise Rejected('invalid_device_proof',422)
        try:
            with self.db:
                self.db.execute('DELETE FROM nonces WHERE expires < ?',(now,))
                self.db.execute('INSERT INTO nonces VALUES (?,?)',('device-enroll:'+nonce,stamp+300))
                self.db.execute('INSERT INTO root_devices VALUES (?,?)',(key,now))
                self.db.execute('INSERT INTO audit(at,action,result) VALUES(?,?,?)',(now,path,key))
        except sqlite3.IntegrityError:raise Rejected('device_already_registered_or_proof_used',409)
        return {'status':'device_enrolled'}
    def log(self,action,result):
        self.db.execute('INSERT INTO audit(at,action,result) VALUES(?,?,?)',(int(time.time()),action,result));self.db.commit()
    def manifest(self):
        path=self.network/'manifest.json'
        return json.loads(path.read_text()) if path.exists() else None
    def rpc(self,path):
        # Fixed loopback upstream and fixed ports; never accept an arbitrary upstream URL.
        if not re.fullmatch(r'/v1/(status|accounts/spider1[023456789acdefghjklmnpqrstuvwxyz]{38}(/transactions)?|transactions/[0-9a-f]{64}/status)',path):raise Rejected('invalid_rpc_path')
        try:
            token=(self.network/'gateway.token').read_text().strip()
            req=Request('http://127.0.0.1:29080'+path,headers={'Authorization':'Bearer '+token})
            with urlopen(req,timeout=3) as res:
                raw=res.read(1024*1024+1)
                if len(raw)>1024*1024:raise ValueError()
                return json.loads(raw)
        except Exception:return None
    def consensus(self):
        return snapshot(self.manifest(),read_all_detailed,self.verify_block)
    def explorer(self,path):
        # Restore the pre-existing client read-only contract. No submission, key
        # access or network switching; require consensus and compare all four RPCs.
        if not EXPLORER_PATH.fullmatch(path):raise Rejected('invalid_explorer_path')
        if not self.desired_running or self.stopping:raise Rejected('network_not_running',503)
        m=self.manifest();c=self.consensus();checkpoint=c.get('common_height')
        if not m or c.get('state')!='agreed' or not height(checkpoint) or checkpoint==0:raise Rejected('consensus_not_agreed',503)
        g=m['genesis_hash'];result={'chain_id':CHAIN,'genesis_hash':g,'finality':FINALITY,'checkpoint':checkpoint}
        def identical(uri):
            rows=read_all(uri)
            if len(rows)!=4 or any(not isinstance(r,dict) for r in rows) or any(json.dumps(r,sort_keys=True)!=json.dumps(rows[0],sort_keys=True) for r in rows[1:]):raise Rejected('explorer_rpc_mismatch',502)
            return rows[0]
        def cursor(raw):
            value=checkpoint if raw=='latest' else int(raw)
            if not 0<value<=checkpoint:raise Rejected('height_outside_checkpoint',409)
            return value
        def block_at(h):
            response=identical('/v1/blocks/'+str(h));b=response['block']
            if response.get('finality')!=FINALITY or b['height']!=h:raise ValueError('wrong block')
            self.verify_block(b,genesis_hash=g)
            if h==checkpoint and b['hash']!=c.get('block_hash'):raise ValueError('wrong checkpoint hash')
            txs=[{'id':self.transaction_id(t),'payload':t['payload']} for t in b['transactions']]
            if len(set(t['id'] for t in txs))!=len(txs):raise ValueError('duplicate transaction')
            return {**b,'transactions':txs}
        parts=path.split('/')[3:]
        try:
            if parts[0]=='blocks':result['block']=block_at(cursor(parts[1]))
            elif parts[0]=='transactions':
                tid=parts[1];receipt=identical('/v1/transactions/'+tid+'/status')
                if receipt.get('chain_id')!=CHAIN or receipt.get('id')!=tid:raise ValueError('wrong receipt')
                if receipt.get('finalized') is False:result['not_found']=True
                elif receipt.get('finalized') is True:
                    b=block_at(cursor(str(receipt['height'])))
                    if b['hash']!=receipt['block_hash'] or self.transaction_id(receipt['transaction'])!=tid or tid not in [t['id'] for t in b['transactions']]:raise ValueError('invalid receipt')
                    result['block']=b
                else:raise ValueError('invalid receipt status')
            elif len(parts)==2:
                a=identical('/v1/accounts/'+parts[1])
                if a.get('chain_id')!=CHAIN or a.get('address')!=parts[1] or a.get('finality')!=FINALITY or a.get('height')!=checkpoint or not height(a.get('nonce')) or not isinstance(a.get('balances'),dict) or not all(isinstance(k,str) and height(v) for k,v in a['balances'].items()):raise ValueError('wrong account')
                result['account']=a
            else:
                before=cursor(parts[3]);history=identical('/v1/accounts/'+parts[1]+'/transactions/'+str(before))
                if history.get('chain_id')!=CHAIN or history.get('account')!=parts[1] or history.get('finality')!=FINALITY or not height(history.get('tip_height')) or history['tip_height']<checkpoint or history.get('next_before_height')!=(before-20 if before>20 else None):raise ValueError('wrong history')
                entries=history['transactions']
                if not isinstance(entries,list) or len(entries)>20*128:raise ValueError('unbounded history')
                ids=set()
                for e in entries:
                    tx=e['transaction'];payload=tx['payload'];tid=e['id'];h=e['height']
                    if e.get('status')!='included_in_verified_devnet_block' or not height(h) or not max(1,before-19)<=h<=before or not HEX64.fullmatch(e['block_hash']) or tid in ids or self.transaction_id(tx)!=tid or payload['chain_id']!=CHAIN or parts[1] not in (payload['sender'],payload['recipient']):raise ValueError('invalid history entry')
                    ids.add(tid)
                result['history']=history
            return result
        except (ValueError,TypeError,KeyError,AttributeError,IndexError,OverflowError):raise Rejected('invalid_explorer_evidence',502)
    def status(self):
        self.advance_stop()
        manifest=self.manifest();chain=self.rpc('/v1/status') if manifest and self.desired_running and not self.stopping else None
        if chain and (chain.get('genesis_hash')!=manifest['genesis_hash'] or chain.get('chain_id')!='spider-devnet-1'):
            raise Rejected('gateway_network_mismatch',502)
        consensus=self.consensus() if self.desired_running and not self.stopping else snapshot(manifest,lambda _: [None]*4,self.verify_block)
        pending=self.pending_state(chain,consensus)
        live=[self.process_status(i) for i in range(4)]
        count=sum(v['running'] for v in live)
        gateway=self.is_running('gateway')
        if self.stopping: lifecycle='stopping'
        elif not self.desired_running: lifecycle='offline' if not count and not gateway else 'degraded'
        elif count==4 and gateway: lifecycle='ready' if consensus['state']=='agreed' and chain is not None else 'recovering'
        else: lifecycle='degraded'
        active_pids={p.pid for p in self.processes.values() if p.poll() is None}
        resources=[r for r in self.resources if r['pid'] in active_pids]
        return {'consensus':consensus,'pending':pending,'server_id':self.server_id,'configured':bool(manifest),'manifest':manifest,'chain':chain,
                'validators':live,
                'mainnet_readiness':mainnet_readiness(),
                'mainnet_account_review':load_review(self.home),
                'gateway_running':gateway,'desired_running':self.desired_running,
                'lifecycle_version':1,'lifecycle':lifecycle,'auto_start':self.auto_marker.is_file(),
                'restart_pending':self.restart_pending,'lifecycle_error':self.lifecycle_error,
                'stop_seconds':int(time.monotonic()-self.stop_started) if self.stop_started is not None else None,
                'free_bytes':shutil.disk_usage(self.home).free,'notifications':self.notifications.status(),'resources':resources}
    def pending_state(self,chain=None,consensus=None):
        row=self.db.execute('SELECT payload FROM pending WHERE singleton=1').fetchone()
        if not row:return None
        item=json.loads(row[0])
        manifest=self.manifest()
        result=receipt_state(item,consensus if consensus is not None else self.consensus(),read_all,self.transaction_id,self.verify_block,manifest['genesis_hash']) if manifest else None
        if result:
            # Atomic retirement and audit: a crash cannot lose the receipt record.
            with self.db:
                self.db.execute('DELETE FROM pending WHERE singleton=1')
                self.db.execute('INSERT INTO audit(at,action,result) VALUES(?,?,?)',(int(time.time()),'treasury/'+item['id'],result))
            if result=='finalized':
                try:self.notifications.observe('treasury/'+item['id'],'finalized','treasury_finalized')
                except (ValueError,sqlite3.Error):pass  # Notification failure cannot alter finality.
            return None
        return {k:v for k,v in item.items() if k!='signed'}
    def gateway_module(self):
        if self._gateway_module is None:
            import importlib.util
            spec=importlib.util.spec_from_file_location('spider_wallet_gateway',self.gateway_script)
            module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
            self._gateway_module=module
        return self._gateway_module
    def treasury_address_of(self,public_key):
        if not isinstance(public_key,str) or not HEX64.fullmatch(public_key):raise Rejected('invalid_treasury_signature',422)
        try:return self.gateway_module().pubkey_address(bytes.fromhex(public_key))
        except ValueError:raise Rejected('invalid_treasury_signature',422)
    def treasury_transaction(self,b,m):
        """Treasury Authority gate: a valid signature by the manifest.treasury key, else reject."""
        if not isinstance(b,dict):raise Rejected('invalid_treasury_signature',422)
        if self.treasury_address_of(b.get('public_key'))!=m['treasury']:raise Rejected('treasury_authority_required',403)
        module=self.gateway_module()
        try:
            # Verifies canonical encoding, Ed25519 signature and sender == address(public_key).
            txid=module.transaction_id(b)
            if b['payload']['sender']!=m['treasury'] or b['payload']['asset_id']!='SPD' or b['payload']['chain_id']!=m['chain_id']:raise ValueError()
        except Exception:raise Rejected('invalid_treasury_signature',422)
        return txid
    def treasury_authority(self,b,actor=None):
        """Stateless proof that the caller currently holds the treasury key. Grants nothing by itself."""
        m=self.manifest()
        if not m:raise Rejected('create_network_first',409)
        if set(b)!={'public_key','signature','timestamp','nonce'} or type(b['timestamp']) is not int or not isinstance(b['nonce'],str) or not re.fullmatch(r'[0-9a-f]{32}',b['nonce']) or not isinstance(b['signature'],str) or not re.fullmatch(r'[0-9a-f]{128}',b['signature']):
            raise Rejected('invalid_treasury_proof',422)
        if self.treasury_address_of(b['public_key'])!=m['treasury']:raise Rejected('treasury_authority_required',403)
        now=int(time.time())
        if abs(now-b['timestamp'])>60:raise Rejected('treasury_proof_expired',422)
        message=treasury_proof_message(self.server_id,m['chain_id'],m['genesis_hash'],m['treasury'],actor or self.owner,b['timestamp'],b['nonce'])
        try:Ed25519PublicKey.from_public_bytes(bytes.fromhex(b['public_key'])).verify(bytes.fromhex(b['signature']),message)
        except Exception:raise Rejected('invalid_treasury_signature',422)
        self.db.execute('DELETE FROM nonces WHERE expires < ?',(now,))
        try:self.db.execute('INSERT INTO nonces VALUES (?,?)',('treasury-proof:'+b['nonce'],now+120));self.db.commit()
        except sqlite3.IntegrityError:
            self.db.rollback();raise Rejected('replayed_request',409)
        return {'status':'treasury_verified','address':m['treasury']}
    def authority(self,actor=None):
        m=self.manifest()
        return {'admin':{'public_key':actor or self.owner,'verified':True},
                'treasury':{'address':m['treasury'] if m else None,'key_on_server':False,'proof':'SPYDER/ROOT/TREASURY-AUTHORITY/V1'},
                'routes':{'admin':sorted(p for _,p in ADMIN_ROUTES),'treasury':sorted(p for _,p in TREASURY_ROUTES)}}
    def transfer(self,b):
        m=self.manifest()
        if not m:raise Rejected('create_network_first',409)
        txid=self.treasury_transaction(b,m)
        if not self.desired_running or self.stopping:raise Rejected('network_not_running',503)
        health=self.consensus()
        if health['state']!='agreed':raise Rejected('four_validator_agreement_required',503)
        current=self.pending_state(consensus=health)
        if current and current['id']!=txid:raise Rejected('pending_transfer_exists',409)
        if not current:
            item={'id':txid,'sender':b['payload']['sender'],'nonce':b['payload']['nonce'],
                  'expiry_height':b['payload']['expiry_height'],'signed':b}
            self.db.execute('INSERT INTO pending VALUES(1,?)',(encoded(item).decode(),));self.db.commit()
        token=(self.network/'gateway.token').read_text().strip()
        req=Request('http://127.0.0.1:29080/v1/transactions',data=encoded(b),headers={'Authorization':'Bearer '+token,'Content-Type':'application/json'},method='POST')
        try:
            with urlopen(req,timeout=8) as response:
                result=json.loads(response.read(MAX_BODY))
                if response.status!=202 or result.get('id')!=txid or result.get('status')!='queued_locally_not_finalized':raise ValueError()
        except Exception:raise Rejected('transfer_saved_check_pending_status',503)
        return {'status':'queued_not_finalized','id':txid}
    def is_running(self,name):
        p=self.processes.get(name);return p is not None and p.poll() is None
    def process_status(self,i):
        p=self.processes.get('validator-'+str(i))
        code=p.poll() if p is not None else None
        return {'id':i,'running':p is not None and code is None,
                'exit_code':code,'pid':p.pid if p is not None and code is None else None}
    def configure(self,b):
        # Never replace or overlay an existing manifest/genesis (including a dangling symlink).
        if self.network.exists() or self.network.is_symlink():raise Rejected('network_already_exists',409)
        if set(b)!= {'treasury','supply_spd'} or not ADDRESS.fullmatch(str(b['treasury'])):raise Rejected('invalid_treasury')
        amount=str(b['supply_spd'])
        if not re.fullmatch(r'[1-9][0-9]{0,9}',amount) or int(amount)>9_999_999_999:raise Rejected('supply_must_be_positive_integer_up_to_9999999999')
        units=int(amount)*1_000_000_000
        genesis={'chain_id':'spider-devnet-1','timestamp_ms':int(time.time()*1000),
          'assets':[{'id':'SPD','decimals':9,'initial_supply':units}],
          'accounts':{b['treasury']:{'nonce':0,'balances':{'SPD':units}}}}
        keys=[Ed25519PrivateKey.generate() for _ in range(4)]
        pubs=[k.public_key().public_bytes(serialization.Encoding.Raw,serialization.PublicFormat.Raw).hex() for k in keys]
        helper=self.engine/'target/release/spider-root-validate'
        if not helper.is_file():raise Rejected('install_node_runtime_first',503)
        try:
            result=subprocess.run([str(helper)],input=encoded({'genesis':genesis,'members':[{'public_key':p,'power':1} for p in pubs]}),capture_output=True,timeout=10,check=True)
            validated=json.loads(result.stdout)
            if not HEX64.fullmatch(validated['genesis_hash']):raise ValueError()
        except Exception:raise Rejected('genesis_rejected_by_chain',422)
        staging=self.home/('network-staging-'+secrets.token_hex(8));staging.mkdir(mode=0o700)
        try:
            for i,k in enumerate(keys):
                seed=k.private_bytes(serialization.Encoding.Raw,serialization.PrivateFormat.Raw,serialization.NoEncryption()).hex()
                cfg={'genesis':genesis,'validators':validated['validators'],'key_hex':seed,
                     'directory':str(self.network/('ledger-'+str(i))), 'listen':'127.0.0.1:'+str(27000+i),
                     'peers':['127.0.0.1:'+str(27000+j) for j in range(4) if j!=i],
                     'target_height':2,'timeout_ms':4000,'duration_ms':300000,'wallet_devnet_live':True,
                     'tx_listen':'127.0.0.1:'+str(28981+i*2),'wallet_listen':'127.0.0.1:'+str(28982+i*2)}
                private_write(staging/('validator-'+str(i)+'.json'),encoded(cfg))
            private_write(staging/'gateway.token',secrets.token_hex(32).encode())
            manifest={'chain_id':'spider-devnet-1','genesis_hash':validated['genesis_hash'],'treasury':b['treasury'],
                      'supply_spd':amount,'created_at':int(time.time()),'validator_keys':pubs,'network':'DEVNET'}
            private_write(staging/'manifest.json',encoded(manifest))
            os.rename(staging,self.network)
        except Exception:
            shutil.rmtree(staging,ignore_errors=True);raise
        return {'status':'created','manifest':manifest}
    def spawn(self,name,args):
        if self.is_running(name):return
        if name in self.handles:self.handles.pop(name).close()
        logs=self.home/'logs';logs.mkdir(mode=0o700,exist_ok=True)
        log=logs/(name+'.log')
        if log.exists() and log.stat().st_size>10*1024*1024:os.replace(log,logs/(name+'.previous.log'))
        handle=log.open('ab');os.chmod(log,0o600)
        self.log_offsets[name]=log.stat().st_size
        try:
            env=dict(os.environ)
            env['SPYDER_ROOT_STOP_FILE']=str(self.gateway_stop if name=='gateway' else self.validator_stop)
            # Inherit the per-home lock. If the supervisor dies before its children,
            # a new supervisor and offline backup cannot race the old signers.
            fds=() if self.service_lock_fd is None else (self.service_lock_fd,)
            process=subprocess.Popen(args,stdout=handle,stderr=handle,stdin=subprocess.DEVNULL,start_new_session=False,env=env,pass_fds=fds)
        except OSError:
            handle.close()
            self.log('process/'+name,'spawn_failed')
            raise Rejected('process_spawn_failed',503)
        self.processes[name]=process
        self.handles[name]=handle
    def validate_network(self):
        """Fail closed before starting any signer with modified identity or genesis."""
        m=self.manifest()
        if not m:raise Rejected('create_network_first',409)
        def load(name, as_json=True):
            p=self.network/name;mode=p.lstat().st_mode
            if not stat.S_ISREG(mode) or mode&0o077 or p.stat().st_size>1024*1024:raise ValueError('unsafe local file')
            return json.loads(p.read_text()) if as_json else p.read_text().strip()
        try:
            if self.network.is_symlink() or self.network.stat().st_mode&0o077:raise ValueError()
            m=load('manifest.json');keys=m['validator_keys']
            if m['chain_id']!='spider-devnet-1' or m['network']!='DEVNET' or len(keys)!=4 or len(set(keys))!=4:raise ValueError()
            if not HEX64.fullmatch(load('gateway.token',False)):raise ValueError()
            expected_members=sorted(({'public_key':key,'power':1} for key in keys),key=lambda x:x['public_key'])
            for i in range(4):
                c=load(f'validator-{i}.json');g=c['genesis'];v=c['validators']
                pub=Ed25519PrivateKey.from_private_bytes(bytes.fromhex(c['key_hex'])).public_key().public_bytes(serialization.Encoding.Raw,serialization.PublicFormat.Raw).hex()
                if pub!=keys[i] or self.canonical_genesis(g)!=m['genesis_hash'] or g['chain_id']!=m['chain_id']:raise ValueError()
                if g['accounts']!={m['treasury']:{'nonce':0,'balances':{'SPD':int(m['supply_spd'])*10**9}}}:raise ValueError()
                if v['chain_id']!=m['chain_id'] or v['genesis_hash']!=m['genesis_hash'] or sorted(v['members'],key=lambda x:x['public_key'])!=expected_members:raise ValueError()
                directory=self.network/f'ledger-{i}'
                if directory.is_symlink() or c['directory']!=str(directory) or c['listen']!=f'127.0.0.1:{27000+i}' or c['peers']!=[f'127.0.0.1:{27000+j}' for j in range(4) if j!=i] or c['tx_listen']!=f'127.0.0.1:{28981+i*2}' or c['wallet_listen']!=f'127.0.0.1:{28982+i*2}' or c['wallet_devnet_live'] is not True:raise ValueError()
        except (OSError,ValueError,TypeError,KeyError,OverflowError,AttributeError):raise Rejected('local_network_integrity_check_failed',409)
        # Existing validator identities must never silently start with a
        # newly created signing directory after a partial loss of local state.
        # A new network may start only when all four stores are absent and
        # there is no evidence that it has ever been started.
        marker=self.network/'started-genesis'
        ledgers=[self.network/f'ledger-{i}' for i in range(4)]
        try:
            marker_exists=marker.exists() or marker.is_symlink()
            if marker_exists and load('started-genesis',False)!=m['genesis_hash']:
                raise ValueError('network start marker mismatch')
            if marker_exists or (self.home/'autostart').exists() or any(p.exists() or p.is_symlink() for p in ledgers):
                for directory in ledgers:
                    for relative in ('','certified','signer','signer/votes','signer/locks'):
                        path=directory/relative
                        if not stat.S_ISDIR(path.lstat().st_mode):raise ValueError('missing/unsafe ledger directory')
                    for relative in ('certified/manifest.json','signer/identity.json','reactor.json'):
                        path=directory/relative
                        if not stat.S_ISREG(path.lstat().st_mode) or path.stat().st_size==0:
                            raise ValueError('missing/unsafe persisted validator state')
        except (OSError,ValueError):raise Rejected('persisted_validator_state_missing_or_unsafe',409)
        return m
    def set_marker(self,path,enabled):
        if enabled:private_write(path,b'1')
        else:path.unlink(missing_ok=True)
        fd=os.open(self.home,os.O_RDONLY)
        try:os.fsync(fd)
        finally:os.close(fd)
    def set_autostart(self,enabled):
        if type(enabled) is not bool:raise Rejected('invalid_autostart')
        if self.stopping:raise Rejected('network_stopping',409)
        if enabled and not self.manifest():raise Rejected('create_network_first',409)
        self.set_marker(self.auto_marker,enabled)
        return {'status':'autostart_enabled' if enabled else 'autostart_disabled'}
    def start(self):
        if self.stopping:raise Rejected('network_stopping',409)
        manifest=self.validate_network()
        validator=self.engine/'target/release/spider-validator'
        if not validator.is_file():raise Rejected('install_node_runtime_first',503)
        if not any(self.is_running(n) for n in self.processes):
            self.set_marker(self.gateway_stop,False)
            self.set_marker(self.validator_stop,False)
        elif self.gateway_stop.exists() or self.validator_stop.exists():
            raise Rejected('network_stopping',409)
        marker=self.network/'started-genesis'
        if not marker.exists():
            # Persist initialization intent before launching a signer.
            try:
                private_write(marker,manifest['genesis_hash'].encode())
                fd=os.open(self.network,os.O_RDONLY)
                try:os.fsync(fd)
                finally:os.close(fd)
            except OSError:raise Rejected('network_start_marker_not_durable',503)
        self.desired_running=True
        self.lifecycle_error=None
        try:
            for i in range(4):
                name='validator-'+str(i)
                if not self.is_running(name):
                    self.restart_attempts.pop(name,None);self.restart_after.pop(name,None)
                    self.spawn(name,[str(validator),str(self.network/(name+'.json'))])
            self.spawn('gateway',[sys.executable,str(self.gateway_script),'--token-file',str(self.network/'gateway.token'),'--db',str(self.network/'pending.sqlite3')])
            self.set_marker(self.home/'autostart',True) # legacy recovery evidence; not the new auto-start preference
        except (Rejected,OSError):
            self.stop();self.lifecycle_error='process_spawn_failed';raise
        return {'status':'starting'}
    def stop(self,preserve_desired=False,restart=False):
        # Deliberate STOP persists across logins, including after an earlier
        # auto-start opt-in. Restart preserves that preference.
        self.desired_running=False
        self.restart_pending=restart
        if not preserve_desired and not restart:
            self.set_marker(self.auto_marker,False)
            # Keep the legacy start marker as historical recovery evidence.
        self.set_marker(self.gateway_stop,True)
        if not self.stopping:
            self.stop_started=time.monotonic()
            self.stop_live_names={n for n in self.processes if self.is_running(n)}
            self.lifecycle_error=None
        self.stopping=True
        self.advance_stop()
        return {'status':'restarting' if restart else 'stopping' if self.stopping else 'stopped'}
    def advance_stop(self):
        # Never kill a signer to meet a UI timeout. First drain the gateway,
        # then request each Rust loop to exit between reactor operations.
        if not self.stopping:return
        if self.is_running('gateway'):return
        if not self.validator_stop.is_file():self.set_marker(self.validator_stop,True)
        if any(self.is_running(n) for n in self.processes):return
        unclean=False
        for name,p in self.processes.items():
            code=p.poll()
            if code not in (0,None):
                self.log('process/'+name,'exit_'+str(code))
                if name in self.stop_live_names:unclean=True
        for h in self.handles.values():h.close()
        self.processes.clear();self.handles.clear();self.resources=[]
        self.stopping=False;self.stop_started=None
        restart=self.restart_pending;self.restart_pending=False
        if unclean:
            self.lifecycle_error='unclean_exit_check_journals'
            self.log('network/stop',self.lifecycle_error)
            return
        if restart:
            try:self.start()
            except (Rejected,OSError) as exc:
                self.lifecycle_error=getattr(exc,'code','process_spawn_failed')
                self.log('network/restart',self.lifecycle_error)
        else:self.log('network/stop','processes_exited')
    def close(self):
        # No forced kill on ordinary Root shutdown. OS shutdown/launchd may
        # still impose its own external deadline; journal recovery remains vital.
        if self.processes or self.stopping:
            self.stop(preserve_desired=True)
            while self.stopping:
                time.sleep(.2);self.advance_stop()
    def wallet_notifications(self,headers,path,body):
        if path not in WALLET_PATHS:raise Rejected('not_found',404)
        m=self.manifest()
        if not m:raise Rejected('create_network_first',409)
        token=(self.network/'gateway.token').read_text().strip()
        if not hmac.compare_digest(headers.get('Authorization',''),'Bearer '+token):raise Rejected('unauthorized',401)
        b=json.loads(body);action=path.rsplit('/',1)[1]
        from local_testnet import pubkey_address
        validate_subscription(b,m['genesis_hash'],action,pubkey_address,int(time.time()))
        h=0;anchor=None
        if action=='register':
            if not self.desired_running or self.stopping:raise Rejected('network_not_running',503)
            health=self.consensus()
            if health['state']!='agreed':raise Rejected('four_validator_agreement_required',503)
            h=health['common_height'];anchor=health['block_hash']
        return self.notifications.subscribe('wallet',b['address'],b['device_token'],b['environment'],m['genesis_hash'],h,action,b['nonce'],anchor)
    def observe(self,*args):
        try:self.notifications.observe(*args)
        except (ValueError,sqlite3.Error):self.notifications.last_error="notification_event_storage_failed"
    def monitor_once(self):
        # Do not keep the administration lock across APNs network calls.
        with self.lock:
            self.advance_stop();desired=self.desired_running and not self.stopping;m=self.manifest()
            self.resources=sample_processes(self.processes)
            if desired and m:
                high=any(r['name'].startswith('validator-') and r['cpu_pct']>=85 for r in self.resources) or sum(r['rss_bytes'] for r in self.resources)>1536*1024**2
                self.resource_samples=self.resource_samples+1 if high else 0
                if self.resource_samples>=3:self.observe('resources','high','resource_warning')
                elif not high and self.resources:self.observe('resources','normal')
                for i in range(4):
                    name='validator-'+str(i);running=self.is_running(name)
                    self.observe(name,'online' if running else 'offline',None if running else 'validator_down')
                    proc=self.processes.get(name)
                    # Retry only the two observed connection errors, and only
                    # a bounded number of times per explicit start. Unknown
                    # exits require operator inspection; signer journals are untouched.
                    if proc is not None and not running and self.restart_attempts.get(name,0)<3 and time.monotonic()>=self.restart_after.get(name,0) and last_network_exit(self.home/'logs'/(name+'.log'),self.log_offsets.get(name,0),proc.poll()):
                        attempts=self.restart_attempts.get(name,0)+1
                        self.restart_attempts[name]=attempts;self.restart_after[name]=time.monotonic()+60*attempts
                        try:
                            self.validate_network()
                            self.spawn(name,[str(self.engine/'target/release/spider-validator'),str(self.network/(name+'.json'))])
                            self.log('supervisor/'+name,'transient_restart')
                        except (Rejected,OSError):self.log('supervisor/'+name,'restart_refused')
                # Gateway has no signing keys. Recover only a tracked exited child;
                # validators fail closed pending operator review of their journals.
                if 'gateway' in self.processes and not self.is_running('gateway'):
                    now=time.monotonic()
                    if now>=getattr(self,'next_gateway_retry',0):
                        self.next_gateway_retry=now+60
                        self.validate_network()
                        self.spawn('gateway',[sys.executable,str(self.gateway_script),'--token-file',str(self.network/'gateway.token'),'--db',str(self.network/'pending.sqlite3')])
                if shutil.disk_usage(self.home).free<2*1024**3:
                    self.observe('disk','low','resource_warning')
                else:self.observe('disk','ok')
            need_health=self.notifications.has_subscriptions() or self.db.execute("SELECT 1 FROM pending LIMIT 1").fetchone() is not None
        if desired and m and need_health:
            health=self.consensus()
            with self.lock:
                # Do not index or publish a recovery observed during an explicit stop.
                if self.desired_running and not self.stopping:
                    state=health['state']
                    self.observe('consensus',state,'network_recovered' if state=='agreed' else 'network_unavailable')
                    self.pending_state(consensus=health)
            if self.desired_running and not self.stopping:
                self.notifications.scan(m,health,read_all,self.verify_block,self.transaction_id)
    def deliver_notifications(self):
        while not self.monitor_stop.wait(5):
            try:self.notifications.deliver()
            except Exception:self.notifications.last_error='delivery_cycle_failed'
    def monitor(self):
        last_sample=0.0
        while not self.monitor_stop.wait(1):
            try:
                with self.lock:self.advance_stop()
                if time.monotonic()-last_sample>=15:
                    last_sample=time.monotonic();self.monitor_once()
            except Exception:
                # Never restart a signer or stop the HTTP service because monitoring failed.
                self.notifications.last_error='monitor_cycle_failed'

    def handle(self,method,path,body,actor=None,session=None):
        with self.lock:
            if self.monitor_stop.is_set():raise Rejected('service_shutting_down',503)
            claim=method=='POST' and path==PAIR_CLAIM
            if not claim and route_authority(method,path) is None:raise Rejected('not_found',404)
            if (claim or path in PAIR_OWNER) and len(body)>512:raise Rejected('body_too_large',413)
            b=json.loads(body or b'{}')
            if not isinstance(b,dict):raise Rejected('invalid_json')
            if path in SESSION_ROUTES:return self.session_command(path,b,actor,session)
            if claim or path in PAIR_OWNER:return self.pairing(path,b,actor)
            if path in MESSENGER_ROUTES:
                # Signed managed-session authentication is required even on legacy Root installs.
                if actor is None or session is None or not self.db.execute('SELECT 1 FROM root_sessions WHERE id=? AND owner_key=? AND ended IS NULL AND expires>?',(session,actor,int(time.time()))).fetchone():raise Rejected('session_required',401)
                try:
                    if method=='GET':
                        if b:raise Rejected('invalid_messenger_payload')
                        if path=='/admin/messenger/config':return {'json':self.messenger.export()}
                        result=self.messenger.status()
                        rows=self.db.execute("SELECT id,at,action,result FROM audit WHERE action LIKE '/admin/messenger/action/%' ORDER BY id DESC LIMIT 30").fetchall()
                        result['events']=[dict(zip(['id','at','action','result'],r)) for r in rows]
                        return result
                    if set(b)!={'service','action'} or not isinstance(b['service'],str) or not isinstance(b['action'],str):raise Rejected('invalid_messenger_payload')
                    from messenger_mac import JOBS
                    if b['service'] not in JOBS or b['action'] not in ('start','stop','restart'):raise Rejected('invalid_messenger_action')
                    audit_path=path+'/'+b['service']+'/'+b['action']
                    try:result=self.messenger.action(b['service'],b['action'])
                    except ControlError as exc:
                        self.log(audit_path,exc.code);raise
                    self.log(audit_path,result['status']);return result
                except ControlError as exc:raise Rejected(exc.code,409)
            if method=='GET' and EXPLORER_PATH.fullmatch(path):return self.explorer(path)
            if method=='GET' and path=='/admin/status':return self.status()
            if path in ('/admin/devices','/admin/devices/enroll','/admin/devices/revoke'):
                if actor!=self.owner:raise Rejected('owner_required',403)
                return self.device_command(path,b)
            if method=='GET' and path=='/admin/authority':return self.authority(actor)
            if method=='GET' and path=='/admin/notifications':return self.notifications.status()
            if method=='POST' and path in ('/admin/notifications/register','/admin/notifications/unregister'):
                if set(b)!= {'device_token','environment'} or not isinstance(b['device_token'],str) or not TOKEN.fullmatch(b['device_token']) or b['environment'] not in ENV:raise Rejected('invalid_subscription')
                return self.notifications.subscribe('root',actor or self.owner,b['device_token'],b['environment'],'',0,path.rsplit('/',1)[1])
            if method=='GET' and (path=='/admin/audit' or AUDIT_PAGE.fullmatch(path)):
                if path=='/admin/audit':rows=self.db.execute('SELECT id,at,action,result FROM audit ORDER BY id DESC LIMIT 101').fetchall()
                else:rows=self.db.execute('SELECT id,at,action,result FROM audit WHERE id<? ORDER BY id DESC LIMIT 101',(int(path.rsplit('/',1)[1]),)).fetchall()
                return {'entries':[dict(zip(['id','at','action','result'],r)) for r in rows[:100]],'next_before_id':rows[99][0] if len(rows)>100 else None}
            if method=='GET' and path=='/admin/treasury':
                m=self.manifest()
                if not m:raise Rejected('create_network_first',409)
                if not self.desired_running or self.stopping:return {'account':None,'history':None}
                account=self.rpc('/v1/accounts/'+m['treasury']);history=self.rpc('/v1/accounts/'+m['treasury']+'/transactions')
                return {'account':account,'history':history}
            if method=='POST' and path=='/admin/treasury/retry':
                if not self.desired_running or self.stopping:raise Rejected('network_not_running',503)
                if self.pending_state() is None:raise Rejected('no_pending_transfer',409)
                row=self.db.execute('SELECT payload FROM pending WHERE singleton=1').fetchone()
                result=self.transfer(json.loads(row[0])['signed'])
            elif method=='POST' and path=='/admin/treasury/transfer': result=self.transfer(b)
            elif method=='POST' and path=='/admin/treasury/authority': result=self.treasury_authority(b,actor)
            elif method=='POST' and path=='/admin/network/create': result=self.configure(b)
            elif method=='POST' and path=='/admin/network/start': result=self.start()
            elif method=='POST' and path=='/admin/network/stop': result=self.stop()
            elif method=='POST' and path=='/admin/network/autostart':
                if set(b)!={'enabled'}:raise Rejected('invalid_autostart')
                result=self.set_autostart(b['enabled'])
            elif method=='POST' and path=='/admin/network/restart':
                # Do not stop a live network when its replacement cannot pass preflight.
                self.validate_network()
                if not (self.engine/'target/release/spider-validator').is_file():raise Rejected('install_node_runtime_first',503)
                if self.stopping:raise Rejected('network_stopping',409)
                result=self.stop(restart=True)
            elif method=='POST' and path=='/admin/wallet-access':
                if not self.manifest():raise Rejected('create_network_first',409)
                result={'token':(self.network/'gateway.token').read_text().strip(),'genesis_hash':self.manifest()['genesis_hash']}
            else:raise Rejected('not_found',404)
            self.log(path,'ok');return result

class Handler(BaseHTTPRequestHandler):
    server_version='SpyderRoot/1'
    def log_message(self,*args):pass  # no tokens, signatures, IPs or payloads in access logs
    def do_GET(self):self.dispatch()
    def do_POST(self):self.dispatch()
    def dispatch(self):
        self.connection.settimeout(10)
        try:
            if self.headers.get('Transfer-Encoding') or len(self.headers.get_all('Content-Length',[]))>1:raise Rejected('unsupported_transfer_encoding')
            length=int(self.headers.get('Content-Length','0'))
            if not 0<=length<=MAX_BODY:raise Rejected('body_too_large',413)
            body=self.rfile.read(length)
            if len(body)!=length:raise Rejected('incomplete_body')
            if self.command=='GET' and self.path=='/health':
                data={'service':'spyder-root','version':1,'server_id':self.server.root.server_id,'sessions':'required' if self.server.root.sessions_required else 'supported'}
            elif self.command=='POST' and self.path in WALLET_PATHS:
                if len(self.headers.get_all('Authorization',[]))!=1:raise Rejected('unauthorized',401)
                with self.server.root.lock:data=self.server.root.wallet_notifications(self.headers,self.path,body)
            else:
                # Serialize the authorization decision with execution and revocation.
                with self.server.root.lock:
                    actor=self.server.root.authorize(self.headers,self.command,self.path,body)
                    session=self.headers.get('X-Root-Session')
                    data=self.server.root.handle(self.command,self.path,body,actor=actor,session=session)
                    # Presence bookkeeping cannot turn a successful operation into a false failure.
                    try:self.server.root.record_session(session,self.command,self.path)
                    except sqlite3.Error:pass
            self.reply(200,data)
        except Rejected as e:self.reply(e.status,{'error':e.code})
        except (ValueError,TypeError,KeyError):self.reply(400,{'error':'invalid_request'})
        except Exception:self.reply(500,{'error':'internal_error'})
    def reply(self,status,data):
        raw=encoded(data);self.send_response(status);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(raw)));self.send_header('Cache-Control','no-store');self.send_header('Connection','close');self.end_headers();self.wfile.write(raw)

class Server(ThreadingHTTPServer):
    daemon_threads=True
    def __init__(self,*args,**kwargs):super().__init__(*args,**kwargs);self.slots=threading.BoundedSemaphore(16)
    def process_request(self,request,address):
        if not self.slots.acquire(False):request.close();return
        try:super().process_request(request,address)
        except Exception:self.slots.release();raise
    def process_request_thread(self,*args):
        try:super().process_request_thread(*args)
        finally:self.slots.release()

def initialize(home,key):
    if not HEX64.fullmatch(key):raise SystemExit('Owner public key must be 64 lowercase hex characters')
    Ed25519PublicKey.from_public_bytes(bytes.fromhex(key))
    home=Path(home);home.mkdir(mode=0o700,parents=True,exist_ok=True);os.chmod(home,0o700)
    path=home/'owner.json'
    if path.exists():
        if json.loads(path.read_text())['public_key']!=key:raise SystemExit('Different owner already installed; refusing replacement')
        return
    private_write(path,encoded({'public_key':key,'server_id':secrets.token_hex(16)}))

def main():
    p=argparse.ArgumentParser();p.add_argument('--home',required=True);p.add_argument('--engine',required=True);p.add_argument('--owner-public-key');p.add_argument('--init-only',action='store_true')
    # Loopback only. Default 29100 is the production port; others are for isolated tests.
    p.add_argument('--port',type=int,default=29100);a=p.parse_args()
    if not 1024<=a.port<=65535:raise SystemExit('invalid --port')
    if a.owner_public_key:initialize(a.home,a.owner_public_key)
    if a.init_only:return
    # A per-home process lock prevents two services from sharing validator journals.
    import fcntl
    fd=os.open(Path(a.home)/'service.lock',os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600)
    lockfile=os.fdopen(fd,'a');fcntl.flock(lockfile,fcntl.LOCK_EX|fcntl.LOCK_NB)
    root=RootService(a.home,a.engine)
    root.service_lock_fd=lockfile.fileno()
    shutdown_requested=threading.Event()
    def quit_service(*_):shutdown_requested.set()
    signal.signal(signal.SIGTERM,quit_service)
    server=Server(('127.0.0.1',a.port),Handler);server.root=root
    server.timeout=.5
    # Legacy autostart was written on every Start. Require an explicit opt-in
    # to launch validators at login after this update.
    if root.auto_marker.is_file():
        try:root.start()
        except (Rejected,OSError) as exc:
            root.lifecycle_error=getattr(exc,'code','autostart_failed')
            root.log('network/autostart',root.lifecycle_error)
    worker=threading.Thread(target=root.monitor,daemon=True);worker.start()
    delivery=threading.Thread(target=root.deliver_notifications,daemon=True);delivery.start()
    try:
        while not shutdown_requested.is_set():server.handle_request()
    except KeyboardInterrupt:pass
    finally:
        root.monitor_stop.set();server.server_close();worker.join(timeout=3);delivery.join(timeout=3)
        with root.lock:root.close()
        if not worker.is_alive() and not delivery.is_alive():root.notifications.close();root.db.close()
if __name__=='__main__':main()
