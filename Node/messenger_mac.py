"""Local-only launchd provisioning + fixed-route control of the separate Messenger pilot.
Never accepts a shell command, path, PID or launchd label over the Root API.
Only explicit local operator provisioning can create a managed agent.
"""
from __future__ import annotations
import argparse, concurrent.futures, hashlib, http.client, json, math, os, plistlib, re, stat, struct, subprocess, sys, time
from pathlib import Path
from urllib.parse import urlsplit

CHAIN = 'spider-names-devnet-1'
JOBS = ('names', 'ingress', 'relay', 'mailbox', 'push')
PREFIX = 'com.spyder.root.messenger.'
HEX = re.compile(r'[0-9a-f]{64}\Z')
BASE = 29400

class ControlError(Exception):
    def __init__(self, code): self.code = code; super().__init__(code)


def private_file(path, limit=1024*1024):
    # Reject final symlinks, other owners and group/other access. No network path input.
    fd = os.open(path, os.O_RDONLY | getattr(os, 'O_NOFOLLOW', 0) | os.O_NONBLOCK)
    with os.fdopen(fd, 'rb') as f:
        st = os.fstat(f.fileno())
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o077 or st.st_size > limit:
            raise ValueError('unsafe local file')
        data = f.read(limit+1)
        if len(data) > limit: raise ValueError('file too large')
        return data


def private_dir(path):
    st = path.lstat()
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o077:
        raise ValueError('unsafe local directory')


def public_manifest(path):
    data = json.loads(private_file(path))
    v = data['validators']; g = data['genesis_hash']; h = data['validator_set_hash']
    if data['chain_id'] != CHAIN or v['chain_id'] != CHAIN or v['genesis_hash'] != g or data['base_port'] != BASE or not HEX.fullmatch(g) or not HEX.fullmatch(h):
        raise ValueError('wrong names network')
    members = v['members']
    if not isinstance(members, list) or len(members) != 4: raise ValueError('wrong pilot validator count')
    if any(set(m) != {'public_key','power'} or not HEX.fullmatch(m['public_key']) or type(m['power']) is not int or m['power'] != 1 for m in members):
        raise ValueError('wrong pilot membership')
    members = sorted(members,key=lambda m:m['public_key'])
    if len({m['public_key'] for m in members}) != 4: raise ValueError('duplicate validator')
    def text(s):
        b=s.encode(); return struct.pack('>I',len(b))+b
    payload=b'SPIDER/BFT/VALIDATORS/V1\0'+text(CHAIN)+text(g)+struct.pack('>Q',4)
    for m in members: payload += text(m['public_key'])+struct.pack('>Q',m['power'])
    if hashlib.sha256(payload).hexdigest()!=h: raise ValueError('wrong commitment')
    return {'chain_id':CHAIN,'genesis_hash':g,'validator_set_hash':h,'members':members}


def public_config(raw, manifest):
    """Export only explicitly approved public schema; compare exact local names pins.
    Not a substitute for the Messenger Swift preflight or live network validation.
    """
    c=json.loads(raw)
    keys={'version','anchor','validators','proof_origins','directory_origins','identity_submit_origin','relay_addresses','listen_addresses','max_age_ms','max_future_ms','minimum_height'}
    if not isinstance(c,dict) or set(c)!=keys or type(c['version']) is not int or c['version']!=1: raise ValueError('invalid config schema')
    a={k:manifest[k] for k in ('chain_id','genesis_hash','validator_set_hash')}
    if c['anchor']!=a or c['validators']!={'chain_id':CHAIN,'genesis_hash':a['genesis_hash'],'members':manifest['members']} or any(type(m['power']) is not int for m in c['validators']['members']): raise ValueError('config pins mismatch')
    def origin(x):
        if not isinstance(x,str) or not 1<=len(x)<=253 or any(ch.isspace() for ch in x):return False
        p=urlsplit(x)
        return p.scheme=='https' and p.hostname is not None and p.username is None and p.password is None and not p.path and not p.query and not p.fragment and (p.port is None or 1<=p.port<=65535) and bool(re.fullmatch(r'[A-Za-z0-9.-]+',p.hostname))
    for k in ('proof_origins','directory_origins'):
        v=c[k]
        if not isinstance(v,list) or not 1<=len(v)<=8 or not all(origin(x) for x in v) or len(set(v))!=len(v):raise ValueError('invalid origins')
    if not origin(c['identity_submit_origin']):raise ValueError('invalid submit origin')
    for k in ('relay_addresses','listen_addresses'):
        v=c[k]
        if not isinstance(v,list) or not 1<=len(v)<=16 or not all(isinstance(x,str) and 1<=len(x)<=512 and re.fullmatch(r'/[A-Za-z0-9./:_-]+',x) for x in v) or len(set(v))!=len(v):raise ValueError('invalid multiaddresses')
    for k in ('max_age_ms','max_future_ms','minimum_height'):
        if type(c[k]) is not int or not 0<=c[k]<2**64:raise ValueError('invalid time or height')
    # Reconstruct a public object, never return the original file bytes.
    return json.dumps(c,indent=2,sort_keys=True)+'\n'


def rpc_node(index, manifest):
    result={'id':index,'state':'unavailable','height':None}
    conn=http.client.HTTPConnection('127.0.0.1',BASE+20+index,timeout=1.25)
    try:
        conn.request('GET','/v1/status',headers={'Connection':'close'})
        response=conn.getresponse()
        if response.status!=200:return result
        raw=response.read(65537)
        if len(raw)>65536:return result
        v=json.loads(raw)
        if not isinstance(v,dict) or v.get('chain_id')!=CHAIN or v.get('genesis_hash')!=manifest['genesis_hash'] or v.get('real_spd') is not False or type(v.get('height')) is not int or not 0<=v['height']<2**64:
            result['state']='mismatch';return result
        result.update(state='responding',height=v['height']);return result
    except (OSError,ValueError,TypeError,http.client.HTTPException):return result
    finally:conn.close()


class MessengerMac:
    def __init__(self, home, *, agents=None, run=None, platform=None):
        self.home=Path(home)/'messenger-control'
        self.agents=Path(agents) if agents is not None else Path.home()/'Library/LaunchAgents'
        self.run=run or subprocess.run
        self.platform=platform or sys.platform
        self.domain=f'gui/{os.getuid()}'

    def label(self, job):
        if job not in JOBS:raise ControlError('unknown_messenger_service')
        return PREFIX+job

    def path(self,job):return self.agents/(self.label(job)+'.plist')

    def configured(self, job):
        path=self.path(job)
        try:
            p=plistlib.loads(private_file(path,65536))
            # Explicit dedicated label; no shell invocation or arbitrary action from phone.
            if not isinstance(p,dict):raise ValueError('invalid job')
            args=p.get('ProgramArguments')
            if p.get('Label')!=self.label(job) or p.get('KeepAlive') is not True or p.get('RunAtLoad') is not True or p.get('AbandonProcessGroup') is not False or not isinstance(args,list) or not args or not all(isinstance(x,str) and '\x00' not in x for x in args) or not Path(args[0]).is_absolute() or 'Program' in p or 'MachServices' in p or 'Sockets' in p:
                raise ValueError('invalid job')
            return True
        except FileNotFoundError:return False
        except (OSError,ValueError,TypeError,plistlib.InvalidFileException):raise ControlError('invalid_local_agent')

    def launch(self,*args,timeout=2.0):
        try:return self.run(['/bin/launchctl',*args],capture_output=True,text=True,timeout=timeout,check=False,env={**os.environ,'LC_ALL':'C','LANG':'C'})
        except (OSError,subprocess.TimeoutExpired):raise ControlError('launchctl_unavailable_or_timed_out')

    def observed(self,job):
        target=f'{self.domain}/{self.label(job)}'
        result={'id':job,'state':'unknown','pid':None,'exit_code':None,'runs':None,'cpu_pct':None,'rss_bytes':None}
        if self.platform!='darwin':result['state']='unsupported';return result
        try:
            if not self.configured(job):result['state']='unconfigured';return result
            r=self.launch('print',target)
            if r.returncode!=0:
                # Do not confuse permission errors/timeouts with a stopped job.
                if 'Could not find service' in r.stderr or 'Could not find specified service' in r.stderr:result['state']='stopped'
                return result
            def number(key):
                match=re.search(r'^\s*'+re.escape(key)+r' = (-?\d+)\s*$',r.stdout,re.M)
                return int(match.group(1)) if match else None
            pid=number('pid');state=re.search(r'^\s*state = ([^\r\n]+)',r.stdout,re.M)
            result.update(state='running' if state and state.group(1).strip()=='running' and pid and pid>0 else 'loaded',pid=pid if pid and pid>0 else None,exit_code=number('last exit code'),runs=number('runs'))
        except ControlError:pass
        return result

    def action(self,job,action):
        self.label(job)
        if self.platform!='darwin':raise ControlError('macos_required')
        if action not in ('start','stop','restart'):raise ControlError('invalid_messenger_action')
        if not self.configured(job):raise ControlError('install_messenger_agent_first')
        if job=='names' and action in ('start','restart') and not self.manifest():raise ControlError('names_manifest_not_verified')
        state=self.observed(job)['state']
        if state not in ('running','loaded','stopped'):raise ControlError('unknown_agent_state')
        target=f'{self.domain}/{self.label(job)}'
        def checked(*args):
            if self.launch(*args,timeout=3).returncode!=0:raise ControlError('launchctl_rejected')
        if action in ('stop','restart'):
            checked('disable',target)
            if state!='stopped':checked('bootout',target)
            if action=='stop':return {'status':'stop_requested'}
            # Never start a second supervisor if removal cannot be observed.
            if self.observed(job)['state']!='stopped':raise ControlError('agent_stop_not_confirmed')
        if action=='start' and state in ('running','loaded'):
            checked('enable',target);return {'status':'already_loaded'}
        checked('enable',target)
        try:checked('bootstrap',self.domain,str(self.path(job)))
        except ControlError:
            # Failed bootstrap can have taken effect; do not attempt kill/rollback blindly.
            raise ControlError('agent_start_not_confirmed')
        return {'status':'start_requested' if action=='start' else 'restart_requested'}

    def manifest(self):
        try:
            private_dir(self.home);private_dir(self.home/'names')
            return public_manifest(self.home/'names/network.json')
        except (OSError,ValueError,KeyError,TypeError,AttributeError):return None

    def export(self):
        m=self.manifest()
        if not m:raise ControlError('names_manifest_not_verified')
        try:return public_config(private_file(self.home/'network-config.json',65536),m)
        except (OSError,ValueError,KeyError,TypeError,AttributeError):raise ControlError('reviewed_network_config_unavailable')

    def status(self):
        with concurrent.futures.ThreadPoolExecutor(max_workers=5) as pool:
            jobs=list(pool.map(self.observed,JOBS))
        ids={row['pid']:row for row in jobs if row['state']=='running' and row['pid']}
        if ids:
            try:
                r=self.run(['/bin/ps','-o','pid=,pcpu=,rss=','-p',','.join(map(str,ids))],capture_output=True,text=True,timeout=1.5,check=False)
                if r.returncode==0:
                    for line in r.stdout.splitlines():
                        try:
                            pid,cpu,rss=line.split();pid=int(pid);cpu=float(cpu);rss=int(rss)
                            if pid in ids and math.isfinite(cpu) and cpu>=0 and rss>=0:ids[pid].update(cpu_pct=cpu,rss_bytes=rss*1024)
                        except ValueError:continue
            except (OSError,subprocess.TimeoutExpired):pass
        manifest=self.manifest();nodes=[]
        if manifest:
            with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:nodes=list(pool.map(lambda i:rpc_node(i,manifest),range(4)))
        try:self.export();export_available=True
        except ControlError:export_available=False
        try:load=[round(x,2) for x in os.getloadavg()]
        except OSError:load=None
        return {'version':1,'observed_at':int(time.time()),'jobs':jobs,'validators':nodes,'manifest':manifest,'export_available':export_available,'load_average':load}


def write_new(path,data):
    fd=os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL|getattr(os,'O_NOFOLLOW',0),0o600)
    with os.fdopen(fd,'wb') as f:f.write(data)


def install_agent(manager,job,argv):
    """Local operator only. Never called by the HTTP service."""
    if manager.platform!='darwin':raise SystemExit('Run provisioning on macOS only')
    label=manager.label(job)
    if not argv or not Path(argv[0]).is_absolute() or not os.access(argv[0],os.X_OK):raise SystemExit('Absolute executable path required')
    manager.home.mkdir(mode=0o700,exist_ok=True);private_dir(manager.home)
    logs=manager.home/'logs';logs.mkdir(mode=0o700,exist_ok=True);private_dir(logs)
    manager.agents.mkdir(parents=True,exist_ok=True)
    # Disable before creating the agent so installation does not start a process on login.
    if manager.path(job).exists() or manager.path(job).is_symlink():raise SystemExit('Existing agent: no overwrite')
    target=f'{manager.domain}/{label}'
    prior=manager.launch('print',target)
    if prior.returncode==0 or not any(x in prior.stderr for x in ('Could not find service','Could not find specified service')):raise SystemExit('Existing or unknown launchd label: refusing to install')
    if manager.launch('disable',target).returncode!=0:raise SystemExit('Unable to disable agent before install')
    spec={'Label':label,'ProgramArguments':argv,'RunAtLoad':True,'KeepAlive':True,'ThrottleInterval':30,'ExitTimeOut':60,'AbandonProcessGroup':False,'Umask':63,'StandardOutPath':str(logs/(job+'.log')),'StandardErrorPath':str(logs/(job+'-error.log'))}
    write_new(manager.path(job),plistlib.dumps(spec))


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--home',type=Path,default=Path.home()/'Library/Application Support/SpyderRoot/data')
    sub=p.add_subparsers(dest='command',required=True)
    names=sub.add_parser('names');names.add_argument('--blockchain',type=Path,required=True);names.add_argument('--python',type=Path,required=True);names.add_argument('--initialize',action='store_true')
    agent=sub.add_parser('agent');agent.add_argument('job',choices=JOBS[1:]);agent.add_argument('argv',nargs=argparse.REMAINDER)
    export=sub.add_parser('approve-config');export.add_argument('config',type=Path);export.add_argument('--messenger',type=Path,required=True)
    args=p.parse_args();m=MessengerMac(args.home.resolve())
    if m.platform!='darwin':raise SystemExit('Run only on your Mac')
    if not (Path(args.home)/'owner.json').is_file():raise SystemExit('Install existing Root Node first')
    m.home.mkdir(mode=0o700,exist_ok=True);private_dir(m.home)
    if args.command=='names':
        repo=args.blockchain.resolve();python=args.python.absolute();lab=repo/'testnet/messenger_names_lab.py';binary=repo/'target/release/spider-validator';gateway=repo/'target/release/spider-identity-gateway'
        if not lab.is_file() or not all(os.access(f,os.X_OK) for f in (python,binary,gateway)):raise SystemExit('Apply blockchain integration and build both Rust binaries first')
        if m.path('names').exists() or m.path('names').is_symlink():raise SystemExit('Existing names agent: no overwrite')
        directory=m.home/'names'
        if args.initialize:
            if directory.exists() or directory.is_symlink():raise SystemExit('Names directory exists: refusing new genesis')
            subprocess.run([str(python),str(lab),'init',str(directory),'--base-port',str(BASE)],check=True)
        private_dir(directory)
        subprocess.run([str(python),str(lab),'check',str(directory)],check=True)
        public_manifest(directory/'network.json')
        install_agent(m,'names',[str(python),str(lab),'run',str(directory),'--binary',str(binary),'--gateway-binary',str(gateway)])
    elif args.command=='agent':
        argv=args.argv[1:] if args.argv and args.argv[0]=='--' else args.argv
        install_agent(m,args.job,argv)
    else:
        manifest=m.manifest()
        if not manifest:raise SystemExit('Names manifest not verified')
        data=public_config(private_file(args.config.resolve(),65536),manifest)
        tool=args.messenger.resolve()/'modules/spyder-communication/tools/build_apple_candidate.py'
        if not tool.is_file():raise SystemExit('Messenger preflight not found')
        # Use a temporary private file; publish only after actual client preflight.
        import tempfile
        with tempfile.TemporaryDirectory(dir=m.home) as tmp:
            candidate=Path(tmp)/'network.json';write_new(candidate,data.encode())
            subprocess.run([sys.executable,str(tool),'--network-preflight','--network-config',str(candidate)],check=True)
        write_new(m.home/'network-config.json',data.encode())
    print('Local provisioning complete. No public deployment or finality verified.')

if __name__=='__main__':main()
