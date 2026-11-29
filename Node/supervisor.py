"""Read-only process sampling and narrowly classified restart decisions."""
from __future__ import annotations
import math, re, subprocess
from pathlib import Path

TRANSIENT = re.compile(rb'^Error: "(?:Broken pipe \(os error 32\)|Connection reset by peer \(os error (?:54|104)\))"\s*$')


def last_network_exit(path, offset, exit_code):
    """Only classify an exact new terminal error, never an earlier log entry."""
    if exit_code != 1:return False
    try:
        with Path(path).open('rb') as log:
            log.seek(0,2);size=log.tell()
            if size<=offset:return False
            log.seek(max(offset,size-4096));lines=log.read(4096).splitlines()
        return bool(lines and TRANSIENT.fullmatch(lines[-1]))
    except OSError:return False


def sample_processes(processes):
    """Return observed process metrics; no guessed zeroes for missing processes."""
    ids={p.pid:name for name,p in processes.items() if p.poll() is None}
    if not ids:return []
    try:
        result=subprocess.run(['ps','-o','pid=,pcpu=,rss=','-p',','.join(str(n) for n in ids)],capture_output=True,text=True,timeout=3,check=False)
        rows=[]
        for line in result.stdout.splitlines():
            try:
                pid,cpu,rss=line.split();pid=int(pid);cpu=float(cpu);rss=int(rss)
                if pid in ids and math.isfinite(cpu) and cpu>=0 and rss>=0:rows.append({'name':ids[pid],'pid':pid,'cpu_pct':cpu,'rss_bytes':rss*1024})
            except ValueError:continue
        return rows
    except (OSError,subprocess.TimeoutExpired):return []
