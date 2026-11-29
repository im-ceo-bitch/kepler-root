"""Real loopback allocation tests and fail-closed result oracle regression."""
import socket
import sys
from pathlib import Path
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import loopback_test_ports as ports


class PortTests(unittest.TestCase):
    def setUp(self):
        self.used = patch.object(ports, '_used', set())
        self.used.start()
        self.addCleanup(self.used.stop)

    def test_rapid_unique_groups_rebind_all_four(self):
        seen = set()
        for _ in range(64):
            base = ports.allocate_group()
            self.assertNotIn(base, seen)
            self.assertTrue(18000 <= base <= 24996)
            seen.add(base)
            with socket.socket() as a, socket.socket() as b, socket.socket() as c, socket.socket() as d:
                for offset, sock in enumerate((a, b, c, d)):
                    sock.bind(('127.0.0.1', base + offset))
                    sock.listen(1)

    def test_occupied_neighbor_rejected_and_partial_bind_released(self):
        first, second = ports.allocate_group(), ports.allocate_group()
        ports._used.clear()
        with socket.socket() as occupied:
            occupied.bind(('127.0.0.1', first + 2))
            occupied.listen(1)
            with patch.object(ports, 'GROUPS', (first, second)), patch.object(ports.random.SystemRandom, 'shuffle'):
                self.assertEqual(ports.allocate_group(), second)
                with self.assertRaisesRegex(RuntimeError, 'no unused group'):
                    ports.allocate_group()
                with socket.socket() as released:
                    released.bind(('127.0.0.1', first))

    def test_no_port_zero_and_all_scenarios_share_allocator(self):
        for name in ('four_validator_release_gate', 'phase2_multiheight_process_test', 'phase2_native_process_test'):
            mod = __import__(name)
            self.assertIs(mod.allocate_group, ports.allocate_group)

    def test_no_quorum_oracle_rejects_crash_bind_error_or_commit(self):
        out = 'SPIDER_BFT_PHASE2_RESEARCH validator=0 on localhost only'
        err = 'no signed Phase-2 precommit quorum before research deadline: validator=0, height=0'
        ports.require_no_quorum_exit(0, 1, out, err)
        for rc, stdout, stderr in ((1, '', 'Address already in use'), (-9, out, err),
                                    (0, out, err), (1, out, 'Broken pipe'),
                                    (1, out + 'CERTIFIED_LEDGER_COMMIT', err),
                                    (1, out, err.replace('validator=0', 'validator=1'))):
            with self.subTest(rc=rc, stderr=stderr):
                with self.assertRaises(AssertionError):
                    ports.require_no_quorum_exit(0, rc, stdout, stderr)


if __name__ == '__main__':
    unittest.main()
