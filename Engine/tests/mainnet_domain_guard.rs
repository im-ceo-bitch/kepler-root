//! The legacy embedded engine must never settle M-01 or private SPD.
use spider_chain::{address, ledger::{Account, Asset, Genesis, Ledger, LedgerError}, SPD, SPD_DECIMALS};
use ed25519_dalek::SigningKey;
use std::collections::BTreeMap;

#[test]
fn legacy_root_engine_rejects_reserved_financial_domains() {
    let key = SigningKey::from_bytes(&[42;32]);
    let account = address::from_public_key(&key.verifying_key().to_bytes());
    let genesis = |chain: &str| Genesis {
        chain_id: chain.to_string(), timestamp_ms: 1_800_000_000_000,
        assets: vec![Asset { id: SPD.to_string(), decimals: SPD_DECIMALS, initial_supply: 100 }],
        accounts: BTreeMap::from([(account.clone(), Account { nonce: 0, balances: BTreeMap::from([(SPD.to_string(),100)]) })]),
    };
    assert!(Ledger::from_genesis(genesis("spider-devnet-1")).is_ok());
    for chain in ["spider-mainnet-v1-example", "spider-mainnet-v2-example", "spider-private-spd-v1-example"] {
        assert!(matches!(Ledger::from_genesis(genesis(chain)), Err(LedgerError::BadGenesis)));
    }
}
