# Spyder Notification Service v1 — Wallet integration contract

**Status:** private Devnet candidate. No client repository changes, no APNs provisioning or entitlement changes, no live delivery verified. Existing chain/transfer contract is unchanged. Notifications are best-effort hints, not balance or finality proof. Read the authoritative signed/certified RPC after opening the app.

## Wallet API (existing HTTPS Wallet gateway)
- POST `/v1/notifications/register`
- POST `/v1/notifications/unregister`
- `Authorization: Bearer <existing Wallet gateway token>` and `Content-Type: application/json` (same transport as transactions).
- Strict body: `address`, `public_key` (lowercase Ed25519 public key hex 64 chars), `signature` (128 hex), `device_token` (APNs token bytes lower-case hex), `environment` (`sandbox` or `production`, from signed entitlement, not chain), `timestamp` (Unix seconds as integer, ±60 seconds), `nonce` (32 lowercase hex, new cryptographically random value per attempt), `genesis_hash` (existing network fingerprint).
- Sign with **existing wallet Ed25519 signing key** on device only; neither seed nor private key crosses API. This domain-separated proof does not authorize spending. Address must derive from the public key using the existing Bech32m scheme.

UTF-8/ASCII preimage with LF separators, no trailing newline, no NUL:
```
SPYDER/NOTIFICATIONS/V1
spider-devnet-1
<genesis_hash>
<register or unregister>
<address>
<lowercase SHA256 hex of decoded device token bytes>
<sandbox or production>
<decimal timestamp>
<nonce>
```
`signature` is Ed25519 over exactly these bytes (not over the JSON). Registration requires current four-node agreement; subscriptions only cover blocks after the common height observed during registration. Re-register on APNs token rotation and unregister old token before removing local key if possible. A retry uses a new nonce/signature. `200 {"status":"registered","delivery_configured":false}` means accepted locally, NOT APNs delivery or valid credential. `401` bearer, `400` invalid/replayed subscription, `503` temporarily unavailable or no agreement. Unregister does not require quorum. Subscribe per address/device/environment. Device association is private service metadata (address ↔ device token), not a decentralized or anonymous protocol. Only subscribe with explicit user consent; use HTTPS.

## Payload
`{"aps":{"alert":{"title":"SPD received","body":"A Devnet incoming transaction is finalized."},"sound":"default"},"kind":"incoming","network":"DEVNET"}`. Kinds: incoming, outgoing, self_transfer. No transaction IDs, addresses, balances or amounts in payload by design. On tap refresh Wallet history and balance, verify network and finalized receipt, never credit from push. In-app pending/failed submissions use actual RPC result, not a server-generated success. No push for provisional 202 or unconfirmed transactions. Future non-SPD assets need an explicit extension.

## Root admin API
`GET /admin/notifications`, `POST /admin/notifications/register`, `/admin/notifications/unregister`; owner-signed Root V1 requests (existing X-Root-* headers), body for POST exactly `{"device_token":"<hex>","environment":"sandbox"}`. Admin kinds: validator_down, network_unavailable, network_recovered, treasury_finalized, resource_warning. Root UI shows actual server status and observed process resources. Root remote-notification client and entitlement provisioning are not part of this server candidate; register via signed client after enabling capabilities. No public push-admin endpoint.

## APNs server activation (local Mac only)
- Apple Developer account: APNs provider key, Team ID, Key ID, exact Wallet and Root bundle IDs, appropriate entitlements and provisioning. Do not put key in GitHub, chat or ZIP. TestFlight generally uses production APNs, even when chain is Devnet; check signed entitlement.
- In existing `~/Library/Application Support/SpyderRoot/data`, place `apns-key.p8` (actual Apple P-256 private key) and `apns.json`, both mode 0600, directory 0700. JSON shape (placeholders, replace with actual values): `{"team_id":"TEAMIDHERE","key_id":"KEYID_HERE","wallet_topic":"com.example.wallet","root_topic":"com.example.root"}`. Key ID and Team ID are ten uppercase letters/digits. Use separate Apple-approved topics for apps. Restart Node Service after credential changes to discard cached provider and JWT. Do not add private files to the source archive.
- Uses APNs HTTPS HTTP/2, ES256 token (cached for 45 minutes), separate fixed Apple sandbox/production endpoints; standard TLS verification, no proxy env or redirects. Delivery status is APNs acceptance, not evidence of device display. Retry with bounded backoff and 24-hour TTL; 410 retires the affected generation of the subscription; accepted events aren't intentionally repeated. Crash after APNs accepts but before DB commit may duplicate: client must handle duplicates. No guarantee of immediate delivery or delivery while Mac is asleep/offline. APNs may also coalesce/reorder notifications. Device token and public address are stored in private local SQLite; no seed/private wallet key. Do not export DB.
- `notifications.sqlite3` isolated from blockchain and treasury databases. Outbox and indexing cursor are atomic; 256 subscriptions, 8192 pending notifications. Old undelivered notifications expire; Wallet history is authoritative. Scanner currently processes up to 4 matching blocks per 15-second monitoring cycle (plus RPC time), so sustained high block rate may lag; no real-time SLA. Four-RPC verification checks certified data and signed transfer hashes but isn't an independent QC verifier. Single-host research scope only.
- Official API: https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns ; https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns .
