# Block 14 — release readiness

The Root controller is still Devnet-only. The existing `mainnet_readiness`
contract retains schema 1 and its blocked status. The list now explicitly names
cross-round consensus, authenticated multi-host runtime, production liquidity
and security policy, Engine/Wallet synchronization, and permanent genesis custody
as blockers. Old clients may display the unknown-blocker fallback. New clients
show Russian labels. This is not a Mainnet controller or activation route.

Run the Blockchain `testnet/release_acceptance.py --root PATH --native` on a
trusted isolated workstation to compare actual source, M-01 policy bytes and
Engine snapshot, and execute the diagnostic suites. Preserve Root-specific
native modules; do not overwrite Engine with an unformatted candidate. After
Blockchain CI verifies and formats the source, separately review the Engine
sync against that exact commit, build and test iOS and macOS, and perform the
independent production acceptance gates. Do not import a rehearsal key or use
Devnet controls for permanent SPD. No keys or permanent genesis are created here.
