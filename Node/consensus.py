"""Read-only four-node evidence checks for Root's fixed local devnet.
No claim of independent operators or independent cryptographic QC verification.
"""
import concurrent.futures, http.client, json, re, time
from dataclasses import dataclass

PORTS = (28982, 28984, 28986, 28988)
CHAIN = 'spider-devnet-1'
FINALITY = 'verified_bft_evidence_research'
HEX = re.compile(r'^[0-9a-f]{64}$')
# Operator readiness policy only; never changes BFT quorum or finality.
MAX_READY_HEIGHT_SKEW = 2


@dataclass(frozen=True)
class RpcResult:
    data: dict | None
    error: str | None
    elapsed_ms: int
    http_status: int | None = None


def read_node_detailed(port, path):
    if port not in PORTS or not path.startswith('/v1/'):
        raise ValueError('unsupported local RPC')
    started = time.monotonic()
    c = http.client.HTTPConnection('127.0.0.1', port, timeout=1.5)
    status = None
    def result(data=None, error=None):
        return RpcResult(data, error, round((time.monotonic()-started)*1000), status)
    try:
        c.request('GET', path, headers={'Connection': 'close'})
        r = c.getresponse(); status = r.status
        if status != 200:
            return result(error='http_error')
        raw = r.read(1024*1024+1)
        if len(raw) > 1024*1024:
            return result(error='response_too_large')
        data = json.loads(raw)
        return result(data=data) if isinstance(data, dict) else result(error='invalid_json_shape')
    except ConnectionRefusedError:
        return result(error='connection_refused')
    except TimeoutError:
        return result(error='timeout')
    except ValueError:
        return result(error='invalid_json')
    except (OSError, http.client.HTTPException):
        return result(error='transport_error')
    finally:
        c.close()


def read_node(port, path):
    return read_node_detailed(port, path).data


def read_all(path):
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        return list(pool.map(lambda port: read_node(port, path), PORTS))


def read_all_detailed(path):
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        return list(pool.map(lambda port: read_node_detailed(port, path), PORTS))


def unpack_rpc(value, node, phase):
    if isinstance(value, RpcResult):
        node[phase] = {'error':value.error,'elapsed_ms':value.elapsed_ms,'http_status':value.http_status}
        return value.data
    return value


def height(value):
    return type(value) is int and 0 <= value < 2**64


def snapshot(manifest, read, verify_block):
    result = {'state':'unconfigured', 'common_height':None, 'block_hash':None,
              'nodes':[{'id':i,'height':None,'state':'unavailable'} for i in range(4)]}
    if not manifest:
        return result
    result['state'] = 'unavailable'
    statuses = read('/v1/status')
    if len(statuses) != 4:
        return result
    statuses = [unpack_rpc(value, node, 'status_rpc') for node,value in zip(result['nodes'],statuses)]
    for node, status in zip(result['nodes'], statuses):
        if not isinstance(status, dict):
            continue
        if (status.get('chain_id'), status.get('genesis_hash'), status.get('finality'), status.get('real_spd')) != (CHAIN, manifest['genesis_hash'], FINALITY, False) or status.get('real_spd') is not False:
            node['state'] = 'mismatch'; continue
        if not height(status.get('height')):
            node['state'] = 'mismatch'; continue
        node.update(height=status['height'], state='responding')
    if any(n['state']=='mismatch' for n in result['nodes']):
        result['state']='mismatch'; return result
    if any(n['state']!='responding' for n in result['nodes']):
        return result
    common = min(s['height'] for s in statuses)
    result['common_height'] = common
    if common == 0:
        result['state']='waiting'; return result
    blocks = read(f'/v1/blocks/{common}')
    if len(blocks)!=4:
        return result
    blocks = [unpack_rpc(value, node, 'block_rpc') for node,value in zip(result['nodes'],blocks)]
    if any(not isinstance(b,dict) for b in blocks):
        return result
    fingerprints = set()
    try:
        for response,status in zip(blocks,statuses):
            if response['finality'] != FINALITY: raise ValueError('wrong finality')
            block = response['block']
            if not height(block['height']) or block['height'] != common: raise ValueError('wrong height')
            verify_block(block, genesis_hash=manifest['genesis_hash'])
            if status['height']==common and (status['latest_hash'],status['state_root']) != (block['hash'],block['state_root']):
                raise ValueError('tip mismatch')
            fingerprints.add((block['hash'],block['state_root']))
    except (ValueError, TypeError, KeyError, OverflowError, AttributeError):
        result['state']='mismatch'; return result
    if len(fingerprints)!=1:
        result['state']='mismatch'; return result
    skew = max(s['height'] for s in statuses) - common
    result.update(state='catching_up' if skew > MAX_READY_HEIGHT_SKEW else 'agreed',
                  block_hash=next(iter(fingerprints))[0], height_skew=skew)
    return result


def receipt_state(item, health, read, txid, verify_block, genesis_hash):
    """Return finalized/expired only on matching evidence from all four nodes."""
    if health.get('state')!='agreed': return None
    common=health['common_height']
    proofs=read('/v1/transactions/'+item['id']+'/status')
    if len(proofs)!=4 or any(not isinstance(p,dict) or p.get('id')!=item['id'] or p.get('chain_id')!=CHAIN for p in proofs): return None
    if all(p.get('finalized') is True for p in proofs):
        try:
            matches={(p['height'],p['block_hash']) for p in proofs}
            if len(matches)!=1: return None
            h,block_hash=next(iter(matches))
            if not height(h) or not 0<h<=common or not HEX.fullmatch(block_hash): return None
            if not all(txid(p['transaction'])==item['id'] for p in proofs): return None
            # Check the actual block at the receipt height, not just receipt flags.
            blocks=read(f'/v1/blocks/{h}')
            if len(blocks)!=4: return None
            for response in blocks:
                if response['finality']!=FINALITY: return None
                b=response['block']
                verify_block(b, genesis_hash=genesis_hash)
                if b['height']!=h or b['hash']!=block_hash or item['id'] not in [txid(t) for t in b['transactions']]: return None
            return 'finalized'
        except (ValueError,TypeError,KeyError,AttributeError,OverflowError): return None
    if common>item['expiry_height'] and all(p.get('finalized') is False for p in proofs):
        accounts=read('/v1/accounts/'+item['sender'])
        if len(accounts)==4 and all(isinstance(a,dict) and a.get('chain_id')==CHAIN and a.get('address')==item['sender'] and a.get('finality')==FINALITY and height(a.get('height')) and a['height']>=common and a.get('nonce')==item['nonce'] for a in accounts):
            return 'expired'
    return None
