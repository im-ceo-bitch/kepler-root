"""Lifecycle tests using isolated child processes; no production ledger or ports."""
import json, os, subprocess, sys, time, unittest
from pathlib import Path
from unittest.mock import patch
import test_service
from service import Rejected


class LifecycleTests(unittest.TestCase):
    setUp=test_service.ServiceTests.setUp
    tearDown=test_service.ServiceTests.tearDown
    create=test_service.ServiceTests.create

    def child(self, name):
        code = "import os,time,pathlib; p=pathlib.Path(os.environ['SPYDER_ROOT_STOP_FILE']);\nwhile not p.exists(): time.sleep(.02)\ntime.sleep(.12)"
        self.root.spawn(name,[sys.executable,'-c',code])
        return self.root.processes[name]

    def finish(self, timeout=5):
        deadline=time.monotonic()+timeout
        while self.root.stopping and time.monotonic()<deadline:
            self.root.advance_stop();time.sleep(.03)
        self.assertFalse(self.root.stopping)

    def test_default_offline_and_explicit_autostart_opt_in(self):
        self.create()
        (self.root.home/'autostart').write_text('1')
        self.assertFalse(self.root.status()['auto_start'])
        self.assertFalse(self.root.status()['desired_running'])
        self.assertEqual(self.root.handle('POST','/admin/network/autostart',b'{"enabled":true}')['status'],'autostart_enabled')
        self.assertTrue(self.root.status()['auto_start'])
        with self.assertRaises(Rejected):self.root.handle('POST','/admin/network/autostart',b'{"enabled":"false"}')
        self.root.stop()
        self.assertFalse(self.root.status()['auto_start'])
        self.assertTrue((self.root.home/'autostart').is_file())

    def test_orderly_stop_drains_gateway_before_validators_and_preserves_data(self):
        self.create();self.root.set_autostart(True);self.root.desired_running=True
        # Sentinel stands in for an existing signed journal; stop must not modify it.
        ledger=self.root.network/'sentinel';ledger.write_bytes(b'persisted ledger')
        g=self.child('gateway');v=[self.child(f'validator-{i}') for i in range(4)]
        result=self.root.stop()
        self.assertEqual(result['status'],'stopping')
        self.assertTrue(self.root.gateway_stop.exists())
        self.assertFalse(self.root.validator_stop.exists())
        self.assertFalse(self.root.desired_running)
        with self.assertRaises(Rejected):self.root.start()
        with self.assertRaises(Rejected):self.root.set_autostart(True)
        self.finish()
        self.assertEqual([p.returncode for p in [g,*v]],[0]*5)
        self.assertEqual(ledger.read_bytes(),b'persisted ledger')
        self.assertEqual(self.root.status()['lifecycle'],'offline')
        self.assertFalse(self.root.status()['auto_start'])
        self.assertEqual(self.root.status()['resources'],[])

    def test_restart_only_after_all_children_exit(self):
        self.create();self.root.set_autostart(True);self.root.desired_running=True
        g=self.child('gateway');v=self.child('validator-0')
        with patch.object(self.root,'start',return_value={'status':'starting'}) as start:
            self.assertEqual(self.root.stop(restart=True)['status'],'restarting')
            start.assert_not_called()
            self.finish();start.assert_called_once()
        self.assertEqual([g.returncode,v.returncode],[0,0])
        self.assertTrue(self.root.auto_marker.exists())

    def test_offline_pending_is_not_retired_or_replayed(self):
        self.create()
        item={'id':'a'*64,'sender':'test','nonce':1,'expiry_height':2,'signed':{'test':True}}
        self.root.db.execute('INSERT INTO pending VALUES(1,?)',(json.dumps(item),));self.root.db.commit()
        with patch.object(self.root,'rpc') as rpc,patch.object(self.root,'consensus') as consensus:
            status=self.root.status();rpc.assert_not_called();consensus.assert_not_called()
            self.assertEqual(status['pending']['id'],item['id'])
            self.assertNotIn('signed',status['pending'])
            with self.assertRaises(Rejected):self.root.handle('POST','/admin/treasury/retry',b'{}')
        self.assertIsNotNone(self.root.db.execute('SELECT payload FROM pending').fetchone())

    def test_unexpected_exit_during_stop_refuses_automatic_restart(self):
        self.create();self.root.desired_running=True
        self.root.spawn('validator-0',[sys.executable,'-c','import time;time.sleep(.3);raise SystemExit(7)'])
        with patch.object(self.root,'start') as start:
            self.root.stop(restart=True);self.finish();start.assert_not_called()
        self.assertEqual(self.root.lifecycle_error,'unclean_exit_check_journals')

    def test_real_gateway_exits_and_keeps_durable_queue(self):
        import http.client, socket, sqlite3
        self.create()
        # Bind all three ports together to avoid accidentally choosing duplicates.
        sockets=[socket.socket() for _ in range(3)]
        try:
            for sock in sockets:sock.bind(('127.0.0.1',0))
            listen,read,submit=[sock.getsockname()[1] for sock in sockets]
        finally:
            for sock in sockets:sock.close()
        db=self.root.home/'gateway-test.sqlite3'
        q=self.gateway.DurableQueue(str(db));q.record('a'*64,b'{}');q.conn.close()
        token_file=self.root.network/'gateway.token'
        self.root.spawn('gateway',[sys.executable,str(self.root.gateway_script),'--listen-port',str(listen),
            '--read-port',str(read),'--submit-port',str(submit),'--token-file',str(token_file),'--db',str(db)])
        child = self.root.processes['gateway']
        deadline = time.monotonic() + 30
        last_error = 'gateway has not answered yet'
        log_path = self.root.home / 'logs' / 'gateway.log'

        def diagnostic():
            # Test-only log, no production keys or state. Limit output size.
            with log_path.open('rb') as log:
                log.seek(max(0, log_path.stat().st_size - 4096))
                tail = log.read().decode('utf-8', errors='replace')
            return f'exit={child.poll()}, port={listen}, last={last_error}, log={tail}'

        # http.client connects directly to loopback; urllib can consult macOS
        # system proxy settings. Do not depend on runner proxy configuration.
        # A live child alone is not readiness: require an actual HTTP 401.
        while time.monotonic() < deadline:
            if child.poll() is not None:
                self.fail('Gateway exited before readiness: ' + diagnostic())
            conn = http.client.HTTPConnection('127.0.0.1', listen, timeout=1.0)
            try:
                conn.request('GET', '/v1/status', headers={'Connection': 'close'})
                with conn.getresponse() as response:
                    status = response.status
                    payload = response.read(4096)
            except (OSError, http.client.HTTPException) as exc:
                last_error = repr(exc)
                time.sleep(.1)
                continue
            finally:
                conn.close()
            self.assertEqual(status, 401, diagnostic())
            self.assertEqual(json.loads(payload), {'error': 'unauthorized'})
            self.assertIsNone(child.poll(), diagnostic())
            break
        else:
            self.fail('Gateway readiness timed out: ' + diagnostic())
        self.root.stop()
        self.finish(timeout=20)
        self.assertEqual(child.returncode, 0, diagnostic())
        connection=sqlite3.connect(db)
        try:self.assertEqual(connection.execute('SELECT id,body FROM signed_pending').fetchall(),[('a'*64,b'{}')])
        finally:connection.close()

    def test_child_inherits_service_lease(self):
        import fcntl
        path=self.root.home/'service.lock'
        with path.open('a') as lock:
            fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
            self.root.service_lock_fd=lock.fileno()
            child=self.child('validator-0')
        with path.open('a') as other:
            with self.assertRaises(BlockingIOError):fcntl.flock(other,fcntl.LOCK_EX|fcntl.LOCK_NB)
            self.root.stop();self.finish()
            self.assertEqual(child.returncode,0)
            fcntl.flock(other,fcntl.LOCK_EX|fcntl.LOCK_NB)
        self.root.service_lock_fd=None

if __name__=='__main__':unittest.main()
