import sys, unittest, hashlib, json
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from consensus import snapshot, receipt_state, FINALITY, CHAIN, RpcResult, read_node_detailed

G='a'*64
H='b'*64
S='c'*64
TX='d'*64
M={'genesis_hash':G}

def status(h=2, genesis=G):
    return {'height':h,'chain_id':CHAIN,'genesis_hash':genesis,'finality':FINALITY,'real_spd':False,'latest_hash':H,'state_root':S}

def block(h=2, fingerprint=H):
    return {'finality':FINALITY,'block':{'height':h,'hash':fingerprint,'state_root':S,'transactions':[{'id':TX}]}}

def receipt(h=2, fingerprint=H):
    return {'id':TX,'chain_id':CHAIN,'finalized':True,'height':h,'block_hash':fingerprint,'transaction':{'id':TX}}

class ConsensusTests(unittest.TestCase):
    def health(self, statuses, blocks):
        return snapshot(M,lambda path: statuses if path=='/v1/status' else blocks,lambda *a,**k:None)
    def test_four_matching_nodes_at_common_height(self):
        result=self.health([status(3),status(),status(),status(4)],[block()]*4)
        self.assertEqual((result['state'],result['common_height'],result['block_hash']),('agreed',2,H))
    def test_large_height_skew_blocks_treasury_despite_common_prefix(self):
        result=self.health([status(10414),status(2),status(10414),status(10413)],[block()]*4)
        self.assertEqual(result['state'],'catching_up')
        self.assertEqual(result['common_height'],2)
        self.assertEqual(result['height_skew'],10412)
        self.assertEqual(result['block_hash'],H)
    def test_missing_node_does_not_confirm(self):
        self.assertEqual(self.health([status()]*3+[None],[block()]*4)['state'],'unavailable')
    def test_detailed_rpc_failure_preserves_fail_closed(self):
        fail=RpcResult(None,'connection_refused',7)
        result=self.health([fail,fail,RpcResult(status(),None,620,200),RpcResult(status(),None,1200,200)],[])
        self.assertEqual(result['state'],'unavailable')
        self.assertEqual(result['nodes'][0]['status_rpc']['error'],'connection_refused')
        self.assertEqual(result['nodes'][3]['status_rpc']['elapsed_ms'],1200)
    def test_detailed_block_error_does_not_confirm(self):
        result=self.health([status()]*4,[RpcResult(block(),None,10,200)]*3+[RpcResult(None,'timeout',1500)])
        self.assertEqual(result['state'],'unavailable')
        self.assertEqual(result['nodes'][3]['block_rpc']['error'],'timeout')
    def test_rpc_refused_is_distinguished(self):
        with patch('consensus.http.client.HTTPConnection') as conn:
            conn.return_value.request.side_effect=ConnectionRefusedError()
            result=read_node_detailed(28982,'/v1/status')
            self.assertEqual(result.error,'connection_refused')
            self.assertIsNone(result.data)
            conn.return_value.close.assert_called_once()
    def test_wrong_genesis_blocks_agreement(self):
        self.assertEqual(self.health([status()]*3+[status(genesis='e'*64)],[block()]*4)['state'],'mismatch')
    def test_diverging_block_blocks_agreement(self):
        self.assertEqual(self.health([status(3)]*4,[block(3)]*3+[block(3,'e'*64)])['state'],'mismatch')
    def test_invalid_block_commitment_blocks_agreement(self):
        def invalid(*a,**k):raise ValueError('invalid hash')
        self.assertEqual(snapshot(M,lambda p:[status()]*4 if p.endswith('status') else [block()]*4,invalid)['state'],'mismatch')
    def test_genesis_only_not_agreed(self):
        self.assertEqual(self.health([status(0)]*4,[])['state'],'waiting')
    def test_receipt_requires_all_four_matching_and_block_inclusion(self):
        item={'id':TX,'sender':'address','nonce':0,'expiry_height':10};health={'state':'agreed','common_height':2}
        def check(proofs,blocks):
            return receipt_state(item,health,lambda p:proofs if p.endswith('/status') else blocks,lambda t:t['id'],lambda *a,**k:None,G)
        self.assertEqual(check([receipt()]*4,[block()]*4),'finalized')
        self.assertIsNone(check([receipt()]*3+[None],[block()]*4))
        self.assertIsNone(check([receipt()]*3+[receipt(fingerprint='e'*64)],[block()]*4))
        wrong=block();wrong['block']['transactions']=[]
        self.assertIsNone(check([receipt()]*4,[block()]*3+[wrong]))
    def test_expiry_requires_four_nonces_and_heights(self):
        item={'id':TX,'sender':'address','nonce':0,'expiry_height':10};health={'state':'agreed','common_height':11}
        proof={'id':TX,'chain_id':CHAIN,'finalized':False}
        account={'chain_id':CHAIN,'address':'address','finality':FINALITY,'height':11,'nonce':0}
        def check(accounts):return receipt_state(item,health,lambda p:[proof]*4 if p.endswith('/status') else accounts,lambda t:t['id'],lambda *a,**k:None,G)
        self.assertEqual(check([account]*4),'expired')
        self.assertIsNone(check([account]*3+[dict(account,nonce=1)]))
        self.assertIsNone(check([account]*3+[None]))

if __name__=='__main__':unittest.main()
