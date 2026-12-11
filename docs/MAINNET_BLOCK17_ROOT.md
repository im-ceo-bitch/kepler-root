# Block 17 — Root verified account review

Status: **offline signed candidate integration; production remains blocked**.
Root is still a Devnet controller. Existing operator/financial authority,
network start/stop, Wallet Gateway, key custody and ledger data are unchanged.
No activation endpoint is added. No seed, private key or signing material is
required by this review. A valid snapshot does not authorize any transfer.

## Native verifier

Use the separately built, reviewed Blockchain `spider-issuance-check` executable
from Block 17; obtain its SHA-256 independently of the supplied history.
Run the Blockchain installer, full native checks and the separate Block 15 TLS
acceptance first. The new signed-funded command verifies the upstream candidate
and its possession proofs, then `SecuredReplay::new_signed_funding`, the full
bounded secured history and exact external checkpoint. It returns a distinct
status `OFFLINE_SIGNED_FUNDED_REHEARSAL_ONLY`. No fallback to legacy is allowed.
The legacy command remains available explicitly for old rehearsal history.

A signed funding JSON must contain exactly:
- `policy`: DraftPolicy (`minimum_bond`, `unbond_blocks`, `slash_bps`,
  `treasury_threshold`, `treasury_signers`).
- `community_unlock_atomic`, `bond_per_validator_atomic`: unsigned integers.
- `terms`: TimedTerms (`unbond_ms`, `evidence_ms`, `treasury_recovery_ms`,
  `liquidity_key` as 32 unsigned bytes).
- `approvals`: array of `{signer, signature}` with all required independent
  approvals over the exact `preview_signed_funding` signing bytes in Block 16.

No default parameters or example production keys are supplied. Generate the
signed bundle and trusted checkpoint independently with the Block 16 APIs in
an offline ceremony. The existing CLI does not generate those signatures or
operate a validator. `history` is an array of the matching `SecuredEvidence`
records (up to 1024 records and 2 MiB); the checkpoint must have the exact
chain ID, genesis hash, height, tip and state root for that signed domain.

## Publish a review locally (no server-side execution)

On the Mac controlling Root, after updating its local service, use the private
Root data directory (`~/Library/Application Support/SpyderRoot/data`).
The following command is a template; all environment variables refer to
independently verified public files or pins, not generated sample values.

```bash
python3 Node/mainnet_account_review.py \
  --home "$HOME/Library/Application Support/SpyderRoot/data" \
  --mode signed-funded \
  --verifier "$VERIFIER" --verifier-sha256 "$VERIFIER_SHA" \
  --candidate "$CANDIDATE" --candidate-sha256 "$CANDIDATE_SHA" \
  --proofs "$PROOFS" --proofs-sha256 "$PROOFS_SHA" \
  --policy "$SIGNED_FUNDING" --policy-sha256 "$FUNDING_SHA" \
  --history "$HISTORY" --history-sha256 "$HISTORY_SHA" \
  --checkpoint "$CHECKPOINT" --checkpoint-sha256 "$CHECKPOINT_SHA" \
  --address "$PUBLIC_ADDRESS" --trusted-max-ms "$TRUSTED_MAX_MS"
```

The publisher verifies every hash, copies the exact checked bytes into a
private temporary directory, invokes the trusted binary without a shell,
checks result scope, address, pin, amounts and flags, then atomically publishes
`mainnet-account-review.json` (0600). The executable is trusted local code,
not sandboxed; the local OS user remains trusted. Never pin an executable
provided by an untrusted history supplier. The report is not a portable signed
attestation; do not import it from untrusted parties. Remove the file locally
to withdraw the display. A failed verification does not overwrite the previous
successful snapshot. UI displays the publication time and explicitly labels it
an offline historical snapshot. Root status polling does not run a subprocess.

Root → Сеть → M-01 · Офлайн-проверка счёта displays the snapshot only if the
controller's blocked Mainnet contract is valid. Exact decimal formatting uses
UInt64, not floating point. The result never populates transfer forms or the
Devnet treasury account. Older clients ignore the additional status field.

## Engine source parity

```bash
python3 ci/compare_mainnet_engine.py /path/to/reviewed/blockchain > parity.json
```

The comparator checks the existing Root Engine pin and reports differences,
new upstream sources and Root-only files. It does not replace any source or
change hashes. The reviewed upstream source must be the actual CI-formatted
revision, not merely an unformatted patch. Preserve Root-specific validator,
controller safety and local lifecycle fixes. The separate native verifier
must not be built from the outdated embedded Engine.

## Acceptance limits

Native Rust CLI and Xcode builds require CI; Python tests exercise the
publisher using a fixture executable, not the native consensus. Autonomous
V3 consensus, production membership and transport, live wallet API and live
Mainnet process management are not implemented by this bridge. No issuance
or live transfer is enabled. Root-specific source changes are cumulative with
Blocks 11–14 and the prior installed Root foundation. Blockchain update is
cumulative with the uninstalled Block 16 archive (Blocks 15–16).
