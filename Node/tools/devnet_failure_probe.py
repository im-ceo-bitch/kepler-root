#!/usr/bin/env python3
"""Read-only Mac diagnostic. Emits fixed labels, not raw logs/configs/keys."""
import json, os, re, stat, subprocess, time
from pathlib import Path

HOME = Path.home() / 'Library/Application Support/SpyderRoot' / 'data'
RULES = (
    ('signer_or_journal_owner_locked', r'already locked|already in use|would block|another process|owner lock|lock held|exclusive lock'),
    ('port_in_use', r'address already in use|os error 48|os error 98'),
    ('disk_full', r'no space left on device|disk full|os error 28'),
    ('permission_denied', r'permission denied|operation not permitted|os error 13'),
    ('missing_reactor_state', r'missing reactor state with existing votes'),
    ('reactor_identity_or_height_mismatch', r'reactor state identity/height mismatch'),
    ('wrong_genesis_or_set', r'journal belongs to different genesis|validator set and genesis mismatch'),
    ('journal_gap_or_damage', r'gap in certified block heights|unexpected or damaged journal entry|missing manifest from nonempty journal|corrupt|invalid reactor state file'),
    ('durability_barrier_failed', r'certified journal may have changed|restart required|durability|fsync'),
    ('capacity_or_size_limit', r'oversized|too large|capacity exceeded|state size limit'),
    ('rust_panic', r'panicked at|stack overflow|fatal runtime error'),
    ('safety_lock_rejection', r'safety lock|conflicting lock|nonmonotonic|cannot sign|equivocation'),
    ('missing_file', r'no such file or directory|os error 2\b'),
)

def classify(line):
    return [name for name, pattern in RULES if re.search(pattern,line,re.I)]

def log_summary(path):
    try:
        fd=os.open(path,os.O_RDONLY|os.O_NONBLOCK|getattr(os,'O_NOFOLLOW',0))
        with os.fdopen(fd,'rb') as f:
            st=os.fstat(f.fileno())
            if not stat.S_ISREG(st.st_mode): return {'state':'unsafe_file_type'}
            start=max(0,st.st_size-256*1024);f.seek(start)
            lines=f.read(256*1024).decode('utf-8','replace').splitlines()
        last_start=max((i for i,line in enumerate(lines) if 'VALIDATOR startup:' in line),default=-1)
        recent=lines[last_start:] if last_start>=0 else lines
        events=[]
        for line in recent:
            # Raw line is never emitted, even for an unknown Rust error.
            if re.search(r'(^Error:|panicked at|fatal runtime error|stack overflow)',line,re.I):
                events.append(classify(line) or ['unclassified_terminal_error'])
        return {'state':'read','bytes':st.st_size,'age_seconds':max(0,int(time.time()-st.st_mtime)),
                'startup_marker_in_tail':last_start>=0,'listening_marker_after_start':any('VALIDATOR listening on ' in line for line in recent),
                'terminal_error_classes':events[-10:]}
    except FileNotFoundError: return {'state':'absent'}
    except OSError: return {'state':'unreadable'}

def process_map(home):
    try:
        out=subprocess.run(['ps','-axo','pid=,ppid=,command='],capture_output=True,text=True,timeout=5,check=True).stdout
        rows={str(i):[] for i in range(4)}
        for line in out.splitlines():
            cols=line.strip().split(None,2)
            if len(cols)!=3 or '/spider-validator ' not in cols[2]:continue
            for i in range(4):
                if cols[2].endswith(str(home/'network'/f'validator-{i}.json')):
                    rows[str(i)].append({'pid':int(cols[0]),'ppid':int(cols[1])})
        return rows
    except (OSError,ValueError,subprocess.SubprocessError):return None

def report(home):
    fs=os.statvfs(home) if home.is_dir() else None
    return {'schema':1,'mode':'read_only_no_raw_logs_no_keys','autostart_marker':(home/'auto-start-enabled').is_file(),
            'legacy_start_evidence':(home/'autostart').is_file(),
            'free_disk_bytes':fs.f_bavail*fs.f_frsize if fs else None,'validator_processes_by_id':process_map(home),
            'validators':[{'id':i,'ledger_present':(home/'network'/f'ledger-{i}').is_dir(),
              'current_log':log_summary(home/'logs'/f'validator-{i}.log'),
              'previous_log':log_summary(home/'logs'/f'validator-{i}.previous.log')} for i in range(4)]}

if __name__=='__main__':print(json.dumps(report(HOME),indent=2))
