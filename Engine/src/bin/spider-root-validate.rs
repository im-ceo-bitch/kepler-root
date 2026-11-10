//! Validate Root's proposed genesis with the actual ledger implementation.
use serde::Deserialize;
use spider_chain::{
    consensus::{Validator, ValidatorSet},
    ledger::{Genesis, Ledger},
};
use std::io::{self, Read};

#[derive(Deserialize)]
struct Input {
    genesis: Genesis,
    members: Vec<Validator>,
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut text = String::new();
    io::stdin().take(1_000_000).read_to_string(&mut text)?;
    let input: Input = serde_json::from_str(&text)?;
    let ledger = Ledger::from_genesis(input.genesis)?;
    let set = ValidatorSet::new(ledger.chain_id, ledger.genesis_hash.clone(), input.members)?;
    println!(
        "{}",
        serde_json::json!({"genesis_hash": ledger.genesis_hash, "validators": set})
    );
    Ok(())
}
