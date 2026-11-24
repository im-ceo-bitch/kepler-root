#!/usr/bin/env python3
"""Spyder Root v1: owner-signed administration of a private four-validator devnet.
Bind to loopback; publish ONLY through a named HTTPS Cloudflare Tunnel.
The owner public key is provisioned locally. No seed/private wallet keys accepted.
"""
from __future__ import annotations
import argparse, hashlib, json, os, re, secrets, shutil, signal, sqlite3, stat, subprocess, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.request import Request, urlopen
from consensus import snapshot, read_all, receipt_state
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

def preimage(server_id, stamp, nonce, method, path, body):
    return ('SPYDER/ROOT/REQUEST/V1\n'+server_id+'\n'+stamp+'\n'+nonce+'\n'+method+'\n'+path+'\n'+hashlib.sha256(body).hexdigest()).encode()

class Rejected(Exception):
    def __init__(self,code,status=400):self.code,self.status=code,status

class RootService:
    def __init__(self,home,engine):
        self.home=Path(home).resolve();self.engine=Path(engine).resolve()
        self.config=json.loads((self.home/'owner.json').read_text())
        self.owner=self.config['public_key'];self.server_id=self.config['server_id']
        self.network=self.home/'network';self.lock=threading.RLock();self.processes={};self.handles={}
        self.db=sqlite3.connect(self.home/'admin.sqlite3',check_same_thread=False)
        self.db.execute('CREATE TABLE IF NOT EXISTS nonces (nonce TEXT PRIMARY KEY, expires INTEGER NOT NULL)')
        self.db.execute('CREATE TABLE IF NOT EXISTS audit (id INTEGER PRIMARY KEY, at INTEGER, action TEXT, result TEXT)')
        self.db.execute('CREATE TABLE IF NOT EXISTS pending (singleton INTEGER PRIMARY KEY CHECK(singleton=1), payload TEXT NOT NULL)')
        self.db.commit()
        self.gateway_script=self.engine/'gateway/spider_wallet_gateway.py'
        # Same read-only block verification as the Blockchain acceptance tool.
        sys.path.insert(0,str(self.engine/'testnet'))
        from local_testnet import verify_block, transaction_id, canonical_genesis
        self.verify_block=verify_block; self.transaction_id=transaction_id; self.canonical_genesis=canonical_genesis
    def authorize(self,headers,method,path,body):
        key=headers.get('X-Root-Key','');stamp=headers.get('X-Root-Time','');nonce=headers.get('X-Root-Nonce','')
        signature=headers.get('X-Root-Signature','')
        if key!=self.owner or not re.fullmatch(r'[0-9]{10,12}',stamp) or not re.fullmatch(r'[0-9a-f]{32}',nonce):raise Rejected('unauthorized',401)
        now=int(time.time())
        if abs(now-int(stamp))>60 or not re.fullmatch(r'[0-9a-f]{128}',signature):raise Rejected('expired_or_invalid_signature',401)
        try: Ed25519PublicKey.from_public_bytes(bytes.fromhex(key)).verify(bytes.fromhex(signature),preimage(self.server_id,stamp,nonce,method,path,body))
        except Exception: raise Rejected('invalid_signature',401)
        with self.lock:
            self.db.execute('DELETE FROM nonces WHERE expires < ?',(now,))
            try:self.db.execute('INSERT INTO nonces VALUES (?,?)',(nonce,now+120));self.db.commit()
            except sqlite3.IntegrityError:
                self.db.rollback();raise Rejected('replayed_request',409)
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
        return snapshot(self.manifest(),read_all,self.verify_block)
    def status(self):
        manifest=self.manifest();chain=self.rpc('/v1/status') if manifest else None
        if chain and (chain.get('genesis_hash')!=manifest['genesis_hash'] or chain.get('chain_id')!='spider-devnet-1'):
            raise Rejected('gateway_network_mismatch',502)
        consensus=self.consensus()
        pending=self.pending_state(chain,consensus)
        return {'consensus':consensus,'pending':pending,'server_id':self.server_id,'configured':bool(manifest),'manifest':manifest,'chain':chain,
                'validators':[{'id':i,'running':self.is_running('validator-'+str(i))} for i in range(4)],
                'gateway_running':self.is_running('gateway'),'desired_running':(self.home/'autostart').exists(),
                'free_bytes':shutil.disk_usage(self.home).free}
    def pending_state(self,chain=None,consensus=None):
        row=self.db.execute('SELECT payload FROM pending WHERE singleton=1').fetchone()
        if not row:return None
        item=json.loads(row[0])
        manifest=self.manifest()
        result=receipt_state(item,consensus if consensus is not None else self.consensus(),read_all,self.transaction_id,self.verify_block,manifest['genesis_hash']) if manifest else None
        if result:
            self.db.execute('DELETE FROM pending WHERE singleton=1');self.db.commit()
            self.log('treasury/'+item['id'],result)
            return None
        return {k:v for k,v in item.items() if k!='signed'}
    def transfer(self,b):
        m=self.manifest()
        if not m:raise Rejected('create_network_first',409)
        import importlib.util
        spec=importlib.util.spec_from_file_location('spider_wallet_gateway',self.gateway_script)
        module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
        try:
            txid=module.transaction_id(b)
            if b['payload']['sender']!=m['treasury'] or b['payload']['asset_id']!='SPD' or b['payload']['chain_id']!=m['chain_id']:raise ValueError()
        except Exception:raise Rejected('invalid_treasury_signature',422)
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
    def configure(self,b):
        if self.network.exists():raise Rejected('network_already_exists',409)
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
        self.processes[name]=subprocess.Popen(args,stdout=handle,stderr=handle,stdin=subprocess.DEVNULL,start_new_session=False)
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
        return m
    def start(self):
        self.validate_network()
        validator=self.engine/'target/release/spider-validator'
        if not validator.is_file():raise Rejected('install_node_runtime_first',503)
        for i in range(4):self.spawn('validator-'+str(i),[str(validator),str(self.network/('validator-'+str(i)+'.json'))])
        self.spawn('gateway',[sys.executable,str(self.gateway_script),'--token-file',str(self.network/'gateway.token'),'--db',str(self.network/'pending.sqlite3')])
        private_write(self.home/'autostart',b'1')
        return {'status':'starting'}
    def stop(self):
        (self.home/'autostart').unlink(missing_ok=True)
        for p in self.processes.values():
            if p.poll() is None:p.terminate()
        deadline=time.monotonic()+6
        for p in self.processes.values():
            try:p.wait(timeout=max(0,deadline-time.monotonic()))
            except subprocess.TimeoutExpired:p.kill()
        for p in self.processes.values():p.wait()
        for h in self.handles.values():h.close()
        self.processes.clear();self.handles.clear()
        return {'status':'stopped'}
    def close(self):
        # Preserve explicit operator intent across a launchd restart.
        resume=(self.home/'autostart').exists();self.stop()
        if resume:private_write(self.home/'autostart',b'1')
    def handle(self,method,path,body):
        with self.lock:
            b=json.loads(body or b'{}')
            if not isinstance(b,dict):raise Rejected('invalid_json')
            if method=='GET' and path=='/admin/status':return self.status()
            if method=='GET' and path=='/admin/audit':
                rows=self.db.execute('SELECT id,at,action,result FROM audit ORDER BY id DESC LIMIT 100').fetchall()
                return {'entries':[dict(zip(['id','at','action','result'],r)) for r in rows]}
            if method=='GET' and path=='/admin/treasury':
                m=self.manifest()
                if not m:raise Rejected('create_network_first',409)
                account=self.rpc('/v1/accounts/'+m['treasury']);history=self.rpc('/v1/accounts/'+m['treasury']+'/transactions')
                return {'account':account,'history':history}
            if method=='POST' and path=='/admin/treasury/retry':
                if self.pending_state() is None:raise Rejected('no_pending_transfer',409)
                row=self.db.execute('SELECT payload FROM pending WHERE singleton=1').fetchone()
                result=self.transfer(json.loads(row[0])['signed'])
            elif method=='POST' and path=='/admin/treasury/transfer': result=self.transfer(b)
            elif method=='POST' and path=='/admin/network/create': result=self.configure(b)
            elif method=='POST' and path=='/admin/network/start': result=self.start()
            elif method=='POST' and path=='/admin/network/stop': result=self.stop()
            elif method=='POST' and path=='/admin/network/restart':
                if not self.manifest():raise Rejected('create_network_first',409)
                self.stop();result=self.start()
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
                data={'service':'spyder-root','version':1,'server_id':self.server.root.server_id}
            else:
                self.server.root.authorize(self.headers,self.command,self.path,body)
                data=self.server.root.handle(self.command,self.path,body)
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
    p=argparse.ArgumentParser();p.add_argument('--home',required=True);p.add_argument('--engine',required=True);p.add_argument('--owner-public-key');p.add_argument('--init-only',action='store_true');a=p.parse_args()
    if a.owner_public_key:initialize(a.home,a.owner_public_key)
    if a.init_only:return
    root=RootService(a.home,a.engine)
    # A per-home process lock prevents two services from sharing validator journals.
    import fcntl
    lockfile=open(Path(a.home)/'service.lock','a');fcntl.flock(lockfile,fcntl.LOCK_EX|fcntl.LOCK_NB)
    if (root.home/'autostart').exists():
        try:root.start()
        except Rejected as exc:root.log('network/autostart',exc.code)
    server=Server(('127.0.0.1',29100),Handler);server.root=root
    def quit_service(*_):raise KeyboardInterrupt()
    signal.signal(signal.SIGTERM,quit_service)
    try:server.serve_forever(poll_interval=0.5)
    except KeyboardInterrupt:pass
    finally:server.server_close();root.close()
if __name__=='__main__':main()
