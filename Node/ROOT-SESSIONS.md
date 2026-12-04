# Root sessions — protocol and rollout

A device is an authorized Root public key. A session is a revocable login
instance of that key, not a new device grant. Two installations using the same
key remain indistinguishable at the device-authorization layer; they can open
separate sessions, but per-device revocation requires independent keys.

## Request authentication and lifecycle

- Open a session with a signed POST under an already authorized device key.
  The server allocates a cryptographically random ID. Subsequent requests
  include that ID in the signature preimage (a new domain/version), alongside
  the existing server ID, method, path, nonce, timestamp and body digest.
  The ID is not a bearer credential. Never accept it in URLs or logs.
- A session must belong to the signing key and be neither ended nor expired.
  Every request still checks device authorization and applies the existing
  Root/Treasury permission split. Retain nonce replay protection. Check the
  session under the same authorization lock as dispatch so requests queued
  after revocation cannot slip through using a cached authorization decision.
- Bound session lifetime and session count per identity; sweep old ended and
  expired rows. Compute presence from recent authenticated activity, not from
  device registration or a client assertion. Keep last contact separate from
  last meaningful action (heartbeat/polling must not replace the latter).
- A device may inspect and end its own sessions. Only the owner can inspect
  and end others' sessions. Ending a session does not revoke its device grant
  or erase audit history. Revoking a device terminates all its sessions in the
  same transaction; the primary owner can end a login but cannot lose its grant.
- Store a bounded user-facing device label and a typed platform hint. These
  are self-reported, not attestation. Identify the current session by the
  signed request, not by platform, name, IP address or a client-provided flag.

## Compatibility and release gate

- Model compatibility and enforcement explicitly. Legacy key-only clients
  may be supported during the rollout but their requests are not revocable
  sessions. Do not represent legacy traffic as an active managed session.
- Once session enforcement is enabled, deny key-only admin operations except
  opening a session and narrowly defined bootstrap endpoints. Do not fall back
  to key-only on a session denied/expired/ended response. A new session after
  logout or remote termination requires a new local system unlock.
- Ship client and server together; test both transitional and enforced modes
  on isolated data. Test expiration, explicit logout, remote termination,
  replay, cross-key/session and cross-server rejection, concurrent revocation,
  owner protection, rollback affordances and unchanged Treasury permissions.

The service advertises managed sessions in /health. A server without that field is
legacy; the UI shows no managed sessions rather than inferring presence. The
local require-root-sessions marker selects enforcement at server start; deploy
with it absent until Apple clients are verified. Never use it to initialise
or start the network. Before replacing server code, preserve the live auth
DB in place and take a consistent snapshot; never roll that DB back to revert code.
