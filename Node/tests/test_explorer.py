import sys, unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'Node'))
from service import RootService, Rejected, route_authority, encoded
from consensus import CHAIN, FINALITY

class ExplorerTests(unittest.TestCase):
    def setUp(self):
        self.root=SimpleNamespace(manifest=lambda:{'genesis_hash':'a'*64},desired_running=True,stopping=False,
             consensus=lambda:{'state':'agreed','common_height':25,'block_hash':'b'*64}, verify_block=lambda *a,**k:None,
             transaction_id=lambda t:t['id'])
        self.address='spider1'+'q'*38
        self.block={'height':25,'hash':'b'*64,'prev_hash':'c'*64,'state_root':'d'*64,'transactions_root':'e'*64,'timestamp_ms':1234,'transactions':[]}
    def call(self,suffix):return RootService.explorer(self.root,'/admin/explorer/'+suffix)
    def test_routes_read_only_and_bounded(self):
        for path in ['blocks/latest','blocks/25','transactions/'+'a'*64,'accounts/'+self.address,'accounts/'+self.address+'/history/25']:
            self.assertEqual(route_authority('GET','/admin/explorer/'+path),'admin')
            self.assertIsNone(route_authority('POST','/admin/explorer/'+path))
        for path in ['blocks/0','blocks/1?x=2','blocks/../status','accounts/'+self.address+'/history/0','blocks/'+'1'*21]:
            self.assertIsNone(route_authority('GET','/admin/explorer/'+path))
        self.assertEqual(route_authority('GET','/admin/audit/before/100'),'admin')
        self.assertIsNone(route_authority('POST','/admin/audit/before/100'))
    def test_latest_and_mismatch(self):
        rows=[{'block':dict(self.block),'finality':FINALITY} for _ in range(4)]
        with patch('service.read_all',return_value=rows):
            self.assertEqual(self.call('blocks/latest')['block']['height'],25)
            with self.assertRaises(Rejected): self.call('blocks/26')
            rows[3]['block']['hash']='f'*64
            with self.assertRaises(Rejected): self.call('blocks/latest')
    def test_refuses_offline_or_unagreed(self):
        self.root.desired_running=False
        with self.assertRaises(Rejected): self.call('blocks/latest')
        self.root.desired_running=True;self.root.consensus=lambda:{'state':'mismatch','common_height':25}
        with self.assertRaises(Rejected): self.call('blocks/latest')
    def test_account_requires_same_checkpoint(self):
        a={'address':self.address,'chain_id':CHAIN,'finality':FINALITY,'height':25,'nonce':0,'balances':{}}
        rows=[dict(a) for _ in range(4)]
        with patch('service.read_all',return_value=rows):
            self.assertEqual(self.call('accounts/'+self.address)['account']['height'],25)
            rows[2]['height']=26
            with self.assertRaises(Rejected):self.call('accounts/'+self.address)
    def test_history_pagination_and_mismatch(self):
        p={'chain_id':CHAIN,'account':self.address,'finality':FINALITY,'tip_height':25,'transactions':[],'next_before_height':5}
        rows=[dict(p) for _ in range(4)]
        with patch('service.read_all',return_value=rows) as read:
            self.assertEqual(self.call('accounts/'+self.address+'/history/latest')['history']['next_before_height'],5)
            read.assert_called_once_with('/v1/accounts/'+self.address+'/transactions/25')
            rows[1]['next_before_height']=6
            with self.assertRaises(Rejected):self.call('accounts/'+self.address+'/history/25')
    def test_missing_tx_is_not_pending(self):
        tid='a'*64; rows=[{'id':tid,'chain_id':CHAIN,'finalized':False} for _ in range(4)]
        with patch('service.read_all',return_value=rows):
            self.assertTrue(self.call('transactions/'+tid)['not_found'])
            rows[1]['finalized']=True
            with self.assertRaises(Rejected):self.call('transactions/'+tid)
