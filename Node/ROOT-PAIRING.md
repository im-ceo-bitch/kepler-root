# Root device pairing (v1)

The primary owner creates a three-minute invitation through a signed owner-only
request. A new invitation invalidates the previous one. The QR contains only
an invitation, expiry and pinned server ID; it does not select the client's URL.
The client uses its configured HTTPS origin (or the existing permitted macOS
loopback origin), checks the server ID, and signs the claim using its local
Root identity. Claiming reserves that invitation to one public key but does
not authorize it. The same signed preimage used by the Root API binds the claim
to the method, route, server ID and invitation body.

The owner compares the visual fingerprint on both displays, then authorizes
with fresh OS user presence. The approval explicitly signs the device key and
invitation. Enrollment, consumption, and audit are one SQLite transaction.
The joining client checks an authenticated status response and the pinned
Devnet before it marks the connection authorized. Root pairing neither writes
the treasury credential nor uses the treasury key. As with legacy enrollment,
the primary owner cannot be replaced or revoked through this flow.

On iPhone and iPad the app supports camera scanning where VisionKit is
available; image import is also available. On macOS the client currently
imports a QR image without changing the app's sandbox entitlements. Avoid
retaining screenshots of the invite. Invites are short-lived but an observer
could claim an invite before the intended device; only approve when the
fingerprints match, and discard the invite if they do not.

## Acceptance before deployment

- In an isolated server, verify expiry, invitation rotation, cross-server
  rejection, duplicate claim, claim before approval, exact-key approval,
  consumption, subsequent revocation, and protection of treasury/owner keys.
- On physical Apple devices, verify camera permission, image import, system
  authentication cancellation, mismatch, expiry, and access after approval.
- Do not use pairing to change `owner.json`. Restore the original owner only
  after separate proof of possession and controlled cutover. Preserve existing
  audit/revocation/nonce records and never start the network as a side effect.
