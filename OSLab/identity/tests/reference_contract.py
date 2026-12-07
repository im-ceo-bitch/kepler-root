"""Independent test-only Wallet/Identity Protocol preimage reference (not Rust execution)."""
import hashlib, struct, unittest
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.exceptions import InvalidSignature
PHRASE=' '.join(['abandon']*23+['art'])
def derive(domain):return Ed25519PrivateKey.from_private_bytes(HKDF(algorithm=hashes.SHA256(),length=32,salt=b'com.spyder.wallet.root.v1',info=domain).derive(PHRASE.encode()))
def pub(k):return k.public_key().public_bytes(serialization.Encoding.Raw,serialization.PublicFormat.Raw)
def field(b):return struct.pack('>I',len(b))+b
def n(v):return struct.pack('>Q',v)
class ReferenceContract(unittest.TestCase):
 def test_wallet_identity(self):
  self.assertEqual(pub(derive(b'identity-signing.v1')).hex(),'36a9900ad2acddb5903c2974e3656f042cc524e85b7830e4d8fb006ec19303e1')
 def test_nonfinancial_pairing(self):
  r=derive(b'identity-signing.v1'); c=Ed25519PrivateKey.from_private_bytes(bytes([2])*32); d=Ed25519PrivateKey.from_private_bytes(bytes([3])*32)
  m=b'SPIDER/IDENTITY/OP/V1\0'+b'\x01'+field(b'spider-identity-devnet-1')+bytes.fromhex('ab'*32)+pub(r)+n(1)+n(2)+n(130)+pub(c)+b'\x02'+pub(d)+b'\x01'
  proof=b'SPIDER/IDENTITY/KEY-PROOF/V1\0'+field(m); sig=d.sign(proof);d.public_key().verify(sig,proof);c.public_key().verify(c.sign(m),m)
  with self.assertRaises(InvalidSignature):d.public_key().verify(sig,proof[:-1]+b'\x02')
  self.assertNotEqual(hashlib.sha256(proof).digest(),hashlib.sha256(m).digest())
if __name__=='__main__':unittest.main(verbosity=2)
