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
        """Run the real gateway entrypoint and stop-file protocol in-process.

        The subprocess ordering/exit contract is tested with real children by
        the other lifecycle tests. HTTP over TCP is tested in Engine/gateway.
        This test must not depend on spawning a second Python interpreter or
        on a runner's loopback routing/firewall to prove durable shutdown.
        """
        import http.client, socket, sqlite3, threading
        self.create()
        gw = self.gateway
        db = self.root.home / 'gateway-test.sqlite3'
        vector = json.loads((self.root.engine / 'test-vectors' / 'transfer-v1.json').read_text())
        body = json.dumps({key: vector[key] for key in ('payload', 'public_key', 'signature')}).encode()
        txid = gw.transaction_id(json.loads(body))
        q = gw.DurableQueue(str(db))
        try:
            self.assertTrue(q.record(txid, body))
        finally:
            q.conn.close()

        ready = threading.Event()
        errors = []
        servers = []
        original_server = gw.Server

        class TestServer(original_server):
            def __init__(self, addr, state):
                # The kernel reserves an unused port atomically. The lifecycle
                # assertion does not rely on connecting to that port.
                super().__init__((addr[0], 0), state)
                servers.append(self)

            def handle_request(self):
                # main() has created the DB, bound the server and started the
                # replay worker before entering this real request loop.
                ready.set()
                return super().handle_request()

        def run_gateway():
            try:
                gw.main()
            except BaseException as exc:
                errors.append(exc)
                ready.set()

        args = [str(self.root.gateway_script), '--listen-port', '29080',
                '--read-port', '28982', '--submit-port', '28981',
                '--token-file', str(self.root.network / 'gateway.token'),
                '--db', str(db)]
        # The only mocked I/O is the unavailable validator upstream. Never send
        # the fixture to an unrelated local service, even if the test is slow.
        # A loopback server must not consult the system DNS resolver at bind.
        with patch('socket.getfqdn', side_effect=AssertionError('unexpected reverse DNS')), \
             patch.object(gw, 'Server', TestServer), \
             patch.object(gw.State, 'upstream', side_effect=OSError('test upstream unavailable')), \
             patch.object(sys, 'argv', args), \
             patch.dict(os.environ, {'SPYDER_ROOT_STOP_FILE': str(self.root.gateway_stop)}):
            old_umask = os.umask(0o077)
            thread = threading.Thread(target=run_gateway, daemon=True)
            try:
                thread.start()
                self.assertTrue(ready.wait(10), 'gateway did not enter its request loop')
                self.assertFalse(errors, repr(errors))
                self.assertTrue(thread.is_alive())
                self.assertEqual(len(servers), 1)
                server = servers[0]
                self.assertGreater(server.server_port, 0)
                self.assertEqual(server.server_name, '127.0.0.1')
                self.assertTrue(server.state.queue.contains(txid))

                # Exercise the actual HTTP handler, without an external TCP
                # round-trip. socketpair is local IPC on both macOS and Linux.
                client, accepted = socket.socketpair()
                try:
                    client.settimeout(5)
                    accepted.settimeout(5)
                    server.process_request(accepted, ('127.0.0.1', 0))
                    client.sendall(b'GET /v1/status HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n')
                    response = http.client.HTTPResponse(client)
                    try:
                        response.begin()
                        self.assertEqual(response.status, 401)
                        self.assertEqual(json.loads(response.read()), {'error': 'unauthorized'})
                    finally:
                        response.close()
                finally:
                    client.close()
                    accepted.close()

                # The supervisor creates exactly the stop marker consumed by
                # gateway.main(). Other tests cover the real child poll/exit
                # ordering; this test covers the actual gateway cleanup path.
                self.root.stop()
                self.assertTrue(self.root.gateway_stop.is_file())
                thread.join(10)
                self.assertFalse(thread.is_alive(), 'gateway failed to drain and exit')
                self.assertFalse(errors, repr(errors))
                self.assertEqual(server.socket.fileno(), -1)
                self.assertTrue(server.state.stop.is_set())
                with self.assertRaises(sqlite3.ProgrammingError):
                    server.state.queue.conn.execute('SELECT 1')
            finally:
                if thread.is_alive():
                    self.root.set_marker(self.root.gateway_stop, True)
                    thread.join(10)
                os.umask(old_umask)

        connection = sqlite3.connect(db)
        try:
            self.assertEqual(connection.execute('PRAGMA integrity_check').fetchone(), ('ok',))
            self.assertEqual(connection.execute('SELECT id,body FROM signed_pending').fetchall(), [(txid, body)])
        finally:
            connection.close()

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
