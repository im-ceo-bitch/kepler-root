import unittest

from test_authority import public
from recovery_proof import verify
from service import device_proof_message
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey


class RecoveryProofTests(unittest.TestCase):
    def test_signature_is_bound_to_the_local_challenge_and_expiry(self):
        signer = Ed25519PrivateKey.generate()
        key = public(signer)
        challenge = dict(challenge='01'*32, issued=1000, server_id='02'*16, public_key=key)
        nonce = '03'*16
        proof = dict(public_key=key, timestamp=1010, nonce=nonce,
                     signature=signer.sign(device_proof_message(challenge['server_id'], challenge['challenge'], key, 1010, nonce)).hex())
        self.assertEqual(verify(challenge, proof, 1020), key)
        for context, response, now in (
            (dict(challenge, server_id='04'*16), proof, 1020),
            (dict(challenge, challenge='05'*32), proof, 1020),
            (challenge, dict(proof, public_key='06'*32), 1020),
            (challenge, dict(proof, nonce='07'*16), 1020),
            (challenge, proof, 1311),
            (dict(challenge, issued=1011), proof, 1020),
            (challenge, dict(proof, timestamp=True), 1020),
        ):
            with self.subTest(context=context, response=response, now=now):
                with self.assertRaises(ValueError):
                    verify(context, response, now)
