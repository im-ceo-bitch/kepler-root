"""Release capability, not a live chain health check or an activation switch."""


def readiness():
    return {
        'schema': 1,
        'status': 'blocked',
        'monetary_policy': 'M-01',
        'controller_network': 'DEVNET',
        'live_issuance_authorized': False,
        'wallet': {
            'status': 'blocked', 'chain_id': None,
            'live_balance_available': False, 'transfer_enabled': False,
        },
        'economy': {
            'asset': 'SPD', 'decimals': 9,
            'max_supply_atomic': '9999999999000000000',
            'planned_genesis_atomic': '7499999999250000000',
            'planned_reward_reserve_atomic': '2499999999750000000',
            'live_issued_atomic': None,
        },
        'blockers': [
            'consensus_monetary_integration',
            'validator_rewards_execution',
            'security_policy_and_consensus_integration',
            'mainnet_wallet_and_runtime',
            'native_multinode_release_verification',
            'independent_security_review',
            'cross_round_lock_transfer_and_pacemaker',
            'authenticated_multihost_mainnet_runtime',
            'production_security_and_liquidity_policy',
            'root_engine_sync_and_live_wallet',
            'permanent_genesis_custody_and_approval',
        ],
    }
