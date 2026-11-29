#!/usr/bin/env python3
"""Offline private backup, never restores signer state and never exports keys."""
import argparse, fcntl, hashlib, os, shutil, socket, stat, time, uuid
from pathlib import Path

PORTS=(27000,27001,27002,27003,28981,28982,28983,28984,28985,28986,28987,28988,29080,29100)


def inventory(root):
    result={}
    for p in sorted(root.rglob('*')):
        mode=p.lstat().st_mode
        if p.is_symlink() or not (stat.S_ISREG(mode) or stat.S_ISDIR(mode)):raise ValueError('unsafe backup input')
        if stat.S_ISREG(mode):
            with p.open('rb') as f:result[p.relative_to(root).as_posix()]=hashlib.file_digest(f,'sha256').hexdigest()
    return result


def assert_ports_free():
    for port in PORTS:
        with socket.socket() as sock:
            sock.settimeout(.3)
            if sock.connect_ex(('127.0.0.1',port))==0:raise RuntimeError('Devnet still running; refusing offline backup')


def backup(home, target):
    home=Path(home);target=Path(target)
    if home.is_symlink() or target.is_symlink():raise ValueError('unsafe directory')
    if not home.is_dir() or home.stat().st_mode&0o077:raise ValueError('data directory must be private')
    if target.resolve().is_relative_to(home.resolve()):raise ValueError('backup must be outside data directory')
    target.mkdir(mode=0o700,parents=True,exist_ok=True)
    if target.stat().st_mode&0o077:raise ValueError('backup directory must be private')
    fd=os.open(home/'service.lock',os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600)
    with os.fdopen(fd,'rb') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        assert_ports_free()
        name='devnet-'+time.strftime('%Y%m%d-%H%M%S')+'-'+uuid.uuid4().hex[:8]
        stage=target/('.'+name+'.partial');final=target/name
        before=inventory(home)
        try:
            shutil.copytree(home,stage,symlinks=True)
            if inventory(stage)!=before or inventory(home)!=before:raise ValueError('backup mismatch or data changed during backup')
            assert_ports_free();os.rename(stage,final)
        except BaseException:
            if stage.exists():shutil.rmtree(stage)
            raise
        return final


if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--home',required=True,type=Path);p.add_argument('--target',required=True,type=Path);a=p.parse_args()
    print('Verified private offline backup:',backup(a.home,a.target))
    print('Contains private keys. Never upload or restore old signing state automatically.')
