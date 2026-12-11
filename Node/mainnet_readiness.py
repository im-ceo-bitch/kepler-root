"""Release capability, not a live chain health check or an activation switch."""


def readiness():
    return {
        'schema': 1,
        'status': 'blocked',
        'monetary_policy': 'M-01',
        'controller_network': 'DEVNET',
        'live_issuance_authorized': False,
        'blockers': [
            'consensus_monetary_integration',
            'validator_rewards_execution',
            'security_policy_and_consensus_integration',
            'mainnet_wallet_and_runtime',
            'native_multinode_release_verification',
            'independent_security_review',
        ],
    }
