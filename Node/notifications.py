"""Private Devnet notifications. Never participates in consensus or signs transfers."""
from __future__ import annotations
import base64, hashlib, json, os, re, sqlite3, stat, threading, time, uuid
from pathlib import Path
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, ed25519
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
from consensus import FINALITY, CHAIN, HEX

TOKEN = re.compile(r'^(?:[0-9a-f]{2}){16,128}$')
NONCE = re.compile(r'^[0-9a-f]{32}$')
ENV = ('sandbox', 'production')
TTL = 86400
MAX_SUBSCRIPTIONS = 256
MAX_QUEUE = 8192
WALLET_PATHS = ('/v1/notifications/register', '/v1/notifications/unregister')


def wallet_message(genesis, action, address, token, environment, stamp, nonce):
    return ('SPYDER/NOTIFICATIONS/V1\n'+ '\n'.join((CHAIN, genesis, action, address, hashlib.sha256(bytes.fromhex(token)).hexdigest(), environment, str(stamp), nonce))).encode('ascii')


def validate_subscription(body, genesis, action, address_for_key, now):
    fields = {'address','public_key','signature','device_token','environment','timestamp','nonce','genesis_hash'}
    if not isinstance(body, dict) or set(body) != fields or body['genesis_hash'] != genesis:
        raise ValueError('invalid subscription')
    for k in fields - {'timestamp'}:
        if not isinstance(body[k], str): raise ValueError('invalid subscription field')
    if (not TOKEN.fullmatch(body['device_token']) or body['environment'] not in ENV
            or not NONCE.fullmatch(body['nonce']) or not HEX.fullmatch(body['public_key'])
            or not re.fullmatch(r'[0-9a-f]{128}',body['signature'])
            or type(body['timestamp']) is not int or abs(now-body['timestamp']) > 60):
        raise ValueError('invalid subscription authorization')
    pk = bytes.fromhex(body['public_key'])
    if address_for_key(pk) != body['address']: raise ValueError('address ownership mismatch')
    from cryptography.exceptions import InvalidSignature
    try:
        ed25519.Ed25519PublicKey.from_public_bytes(pk).verify(bytes.fromhex(body['signature']), wallet_message(genesis,action,body['address'],body['device_token'],body['environment'],body['timestamp'],body['nonce']))
    except InvalidSignature as exc:
        raise ValueError('invalid signature') from exc


def private_read(path, limit=16384):
    path = Path(path)
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(fd,'rb') as stream:
        info=os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_mode & 0o077 or info.st_size > limit:
            raise ValueError('unsafe APNs configuration')
        value=stream.read(limit+1)
        if len(value)>limit: raise ValueError('oversized APNs configuration')
        return value


def b64(raw): return base64.urlsafe_b64encode(raw).rstrip(b'=').decode('ascii')


class APNs:
    def __init__(self, home):
        self.config=json.loads(private_read(home/'apns.json'))
        c=self.config
        if set(c)!= {'team_id','key_id','wallet_topic','root_topic'}: raise ValueError('invalid APNs configuration')
        if not all(isinstance(c[k],str) and re.fullmatch(r'[A-Z0-9]{10}',c[k]) for k in ('team_id','key_id')): raise ValueError('invalid APNs identifiers')
        if not all(isinstance(c[k],str) and re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9.-]{1,200}',c[k]) for k in ('wallet_topic','root_topic')) or c['wallet_topic']==c['root_topic']: raise ValueError('invalid APNs topics')
        self.key=serialization.load_pem_private_key(private_read(home/'apns-key.p8'),password=None)
        if not isinstance(self.key,ec.EllipticCurvePrivateKey) or not isinstance(self.key.curve,ec.SECP256R1): raise ValueError('APNs requires P-256')
        self.jwt=None;self.issued=0;self.clients={}
    def bearer(self,now):
        if self.jwt is None or now < self.issued or now-self.issued>=2700:
            header=b64(json.dumps({'alg':'ES256','kid':self.config['key_id']},separators=(',',':')).encode())
            claims=b64(json.dumps({'iss':self.config['team_id'],'iat':now},separators=(',',':')).encode())
            message=(header+'.'+claims).encode('ascii')
            r,s=decode_dss_signature(self.key.sign(message,ec.ECDSA(hashes.SHA256())))
            self.jwt=message.decode()+'.'+b64(r.to_bytes(32,'big')+s.to_bytes(32,'big'));self.issued=now
        return self.jwt
    def send(self,job):
        import httpx
        env=job['environment']
        if env not in ENV: raise ValueError('invalid environment')
        if env not in self.clients:
            self.clients[env]=httpx.Client(http2=True,timeout=5,trust_env=False,follow_redirects=False)
        host='api.sandbox.push.apple.com' if env=='sandbox' else 'api.push.apple.com'
        result=self.clients[env].post('https://'+host+'/3/device/'+job['token'],json=json.loads(job['payload']),headers={
            'authorization':'bearer '+self.bearer(int(time.time())), 'apns-topic':self.config[job['role']+'_topic'],
            'apns-push-type':'alert','apns-priority':'10','apns-expiration':str(job['expires']),
            'apns-id':job['id']})
        if result.http_version!='HTTP/2': raise OSError('APNs HTTP/2 unavailable')
        return result.status_code
    def close(self):
        for client in self.clients.values(): client.close()


def payload(kind):
    # No addresses, transaction IDs, amounts or balances on Apple/lock screen.
    texts={
        'incoming':('SPD received','A Devnet incoming transaction is finalized.'),
        'outgoing':('SPD sent','A Devnet outgoing transaction is finalized.'),
        'self_transfer':('SPD transfer','A Devnet self-transfer is finalized.'),
        'validator_down':('Validator unavailable','Open Root to inspect network diagnostics.'),
        'network_unavailable':('Devnet not ready','Open Root to inspect network agreement.'),
        'network_recovered':('Devnet ready','Four validators report matching certified history.'),
        'treasury_finalized':('Treasury transfer finalized','Open Root to inspect the transaction.'),
        'resource_warning':('Infrastructure warning','Open Root to inspect resource usage.')}
    title,body=texts[kind]
    return json.dumps({'aps':{'alert':{'title':title,'body':body},'sound':'default'},'kind':kind,'network':'DEVNET'},separators=(',',':'))


class UnavailableNotifications:
    last_error='notification_storage_unavailable'
    def status(self):return {'configured':False,'subscriptions':None,'queued':None,'last_error':self.last_error,'accepted_this_run':0}
    def subscribe(self,*args,**kwargs):raise ValueError('notification storage unavailable')
    def observe(self,*args,**kwargs):pass
    def has_subscriptions(self):return False
    def scan(self,*args,**kwargs):pass
    def deliver(self,*args,**kwargs):pass
    def close(self):pass


class Notifications:
    def __init__(self,home):
        self.home=Path(home);self.lock=threading.RLock();self.provider=None
        path=self.home/'notifications.sqlite3'
        fd=os.open(path,os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600)
        info=os.fstat(fd);os.close(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_mode&0o077: raise ValueError('unsafe notifications database')
        self.db=sqlite3.connect(path,check_same_thread=False,timeout=3)
        self.db.row_factory=sqlite3.Row
        self.db.execute('PRAGMA journal_mode=WAL');self.db.execute('PRAGMA synchronous=FULL')
        self.db.executescript('''CREATE TABLE IF NOT EXISTS subscriptions(role TEXT,address TEXT,token TEXT,environment TEXT,genesis TEXT,start_height INTEGER, generation TEXT NOT NULL,PRIMARY KEY(role,address,token,environment));
        CREATE TABLE IF NOT EXISTS nonces(address TEXT,nonce TEXT,expires INTEGER,PRIMARY KEY(address,nonce));
        CREATE TABLE IF NOT EXISTS cursor(genesis TEXT PRIMARY KEY,height INTEGER,hash TEXT);
        CREATE TABLE IF NOT EXISTS outbox(id TEXT PRIMARY KEY,role TEXT,address TEXT,token TEXT,environment TEXT,payload TEXT,expires INTEGER,next_attempt INTEGER,attempts INTEGER DEFAULT 0,generation TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS observations(name TEXT PRIMARY KEY,value TEXT);
        ''');self.db.commit()
        self.last_error=None;self.accepted=0
    def close(self):
        if self.provider: self.provider.close()
        self.db.close()
    def configured(self): return (self.home/'apns.json').is_file() and (self.home/'apns-key.p8').is_file()
    def status(self):
        with self.lock:
            return {'configured':self.configured(),'subscriptions':self.db.execute('SELECT count(*) FROM subscriptions').fetchone()[0],
                    'queued':self.db.execute('SELECT count(*) FROM outbox').fetchone()[0], 'last_error':self.last_error,'accepted_this_run':self.accepted}
    def subscribe(self,role,address,token,env,genesis,start,action,nonce=None,anchor=None):
        if role not in ('wallet','root') or not TOKEN.fullmatch(token) or env not in ENV or action not in ('register','unregister'): raise ValueError('invalid subscription')
        now=int(time.time())
        with self.lock,self.db:
            if nonce:
                self.db.execute('DELETE FROM nonces WHERE expires<?',(now,))
                try:self.db.execute('INSERT INTO nonces VALUES(?,?,?)',(address,nonce,now+120))
                except sqlite3.IntegrityError as exc:raise ValueError('replayed subscription') from exc
            args=(role,address,token,env)
            if action=='unregister':
                self.db.execute('DELETE FROM subscriptions WHERE role=? AND address=? AND token=? AND environment=?',args)
                self.db.execute('DELETE FROM outbox WHERE role=? AND address=? AND token=? AND environment=?',args)
            else:
                if role=='wallet' and anchor is not None and not self.db.execute("SELECT 1 FROM subscriptions WHERE role='wallet' AND genesis=? LIMIT 1",(genesis,)).fetchone():
                    if type(start) is not int or start<1 or not HEX.fullmatch(anchor):raise ValueError('invalid subscription anchor')
                    self.db.execute('INSERT OR REPLACE INTO cursor VALUES(?,?,?)',(genesis,start,anchor))
                previous=self.db.execute('SELECT genesis,start_height FROM subscriptions WHERE role=? AND address=? AND token=? AND environment=?',args).fetchone()
                if previous is None and self.db.execute('SELECT count(*) FROM subscriptions').fetchone()[0]>=MAX_SUBSCRIPTIONS: raise ValueError('subscription capacity reached')
                if previous is not None and previous['genesis']==genesis: start=min(start,previous['start_height'])
                generation=uuid.uuid4().hex
                self.db.execute('INSERT OR REPLACE INTO subscriptions VALUES(?,?,?,?,?,?,?)',(*args,genesis,start,generation))
                self.db.execute('UPDATE outbox SET generation=? WHERE role=? AND address=? AND token=? AND environment=?',(generation,*args))
        return {'status': 'registered' if action=='register' else 'unregistered','delivery_configured':self.configured()}
    def has_subscriptions(self):
        with self.lock:return self.db.execute("SELECT 1 FROM subscriptions LIMIT 1").fetchone() is not None
    def has_wallets(self,genesis):
        with self.lock: return self.db.execute("SELECT 1 FROM subscriptions WHERE role='wallet' AND genesis=? LIMIT 1",(genesis,)).fetchone() is not None
    def enqueue(self,sub,event,kind,now):
        ident=str(uuid.uuid5(uuid.NAMESPACE_OID,'|'.join((event,sub['role'],sub['address'],sub['token'],sub['environment']))))
        if self.db.execute('SELECT count(*) FROM outbox').fetchone()[0]>=MAX_QUEUE: raise ValueError('notification queue full')
        self.db.execute('INSERT OR IGNORE INTO outbox(id,role,address,token,environment,payload,expires,next_attempt,generation) VALUES(?,?,?,?,?,?,?,?,?)',(ident,sub['role'],sub['address'],sub['token'],sub['environment'],payload(kind),now+TTL,now,sub['generation']))
    def observe(self,name,value,kind=None):
        # Persist transition and outbox in one transaction, avoiding alert storms.
        now=int(time.time())
        with self.lock,self.db:
            old=self.db.execute('SELECT value FROM observations WHERE name=?',(name,)).fetchone()
            if old is not None and old['value']==value:return
            if kind:
                event=uuid.uuid4().hex
                for sub in self.db.execute("SELECT * FROM subscriptions WHERE role='root'").fetchall():self.enqueue(sub,event,kind,now)
            self.db.execute('INSERT OR REPLACE INTO observations VALUES(?,?)',(name,value))
    def scan(self,manifest,health,read,verify,txid):
        """Bounded scan of matching four-node certified RPC data; no independent QC claim."""
        genesis=manifest['genesis_hash'];tip=health.get('common_height')
        if health.get('state')!='agreed' or type(tip) is not int or tip<1 or not self.has_wallets(genesis):return
        with self.lock:
            cursor=self.db.execute('SELECT height,hash FROM cursor WHERE genesis=?',(genesis,)).fetchone()
            if cursor is None:
                # First run starts at the earliest registered observation height.
                start=self.db.execute("SELECT min(start_height) FROM subscriptions WHERE role='wallet' AND genesis=?",(genesis,)).fetchone()[0]
                if start is None or not 0<start<=tip:return
                h=start;parent=None
            else:h=cursor['height']+1;parent={'height':cursor['height'],'hash':cursor['hash']}
        for height in range(h,min(tip,h+3)+1):
            blocks=read('/v1/blocks/'+str(height))
            if len(blocks)!=4:return
            try:
                values=[]
                for response in blocks:
                    if response['finality']!=FINALITY:raise ValueError('wrong finality')
                    block=response['block'];verify(block,genesis_hash=genesis,preceding=parent)
                    if block['height']!=height:raise ValueError('wrong height')
                    values.append(block)
                if any(b!=values[0] for b in values):return
                block=values[0];transfers=[(txid(t),t['payload']) for t in block['transactions']]
                if height==tip and block['hash']!=health['block_hash']:return
            except (ValueError,TypeError,KeyError,AttributeError,OverflowError):return
            with self.lock,self.db:
                now=int(time.time())
                for ident,tx in transfers:
                    if tx['asset_id']!='SPD':continue
                    subs=self.db.execute("SELECT * FROM subscriptions WHERE role='wallet' AND genesis=? AND start_height<? AND address IN (?,?)",(genesis,height,tx['sender'],tx['recipient'])).fetchall()
                    for sub in subs:
                        kind='self_transfer' if tx['sender']==tx['recipient'] else ('outgoing' if sub['address']==tx['sender'] else 'incoming')
                        self.enqueue(sub,genesis+':'+ident,kind,now)
                self.db.execute('INSERT OR REPLACE INTO cursor VALUES(?,?,?)',(genesis,height,block['hash']))
            parent={'height':height,'hash':block['hash']}
    def deliver(self,send=None,now=None):
        now=int(time.time()) if now is None else now
        with self.lock,self.db:
            self.db.execute('DELETE FROM outbox WHERE expires<=?',(now,))
            rows=self.db.execute('SELECT * FROM outbox WHERE next_attempt<=? ORDER BY next_attempt,id LIMIT 8',(now,)).fetchall()
        if not rows:return
        if send is None:
            if not self.configured():self.last_error='apns_not_configured';return
            try:
                if self.provider is None:self.provider=APNs(self.home)
                send=self.provider.send
            except Exception:self.last_error='apns_configuration_invalid';return
        for row in rows:
            with self.lock:
                if not self.db.execute('SELECT 1 FROM outbox WHERE id=?',(row['id'],)).fetchone():continue
            try:code=send(dict(row))
            except Exception:code=0
            with self.lock,self.db:
                if code==200:
                    self.accepted+=1;self.last_error=None
                    self.db.execute('DELETE FROM outbox WHERE id=?',(row['id'],))
                else:
                    # Retire an invalid subscription only if it was not refreshed
                    # after this delivery attempt began. Other errors retry until TTL.
                    self.last_error='apns_http_'+str(code) if code else 'apns_transport_error'
                    if code==410:
                        key=(row['role'],row['address'],row['token'],row['environment'],row['generation'])
                        self.db.execute('DELETE FROM subscriptions WHERE role=? AND address=? AND token=? AND environment=? AND generation=?',key)
                        self.db.execute('DELETE FROM outbox WHERE role=? AND address=? AND token=? AND environment=? AND generation=?',key)
                    else:self.db.execute('UPDATE outbox SET attempts=attempts+1,next_attempt=? WHERE id=?',(now+min(3600,30*2**min(row['attempts'],7)),row['id']))
