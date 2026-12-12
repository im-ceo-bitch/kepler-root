# Spider Pay · Native Experience 1.0

Pay is a separate platform shell embedded in Wallet for now. The host contract is `SpyderPayRootView(model:onMenu:)`; `WalletRootView` owns mode selection, lifecycle lock, and external Wallet deep links. Pay's UI, model, OAuth, card reader, QR scanner, and design tokens are in this folder. SDK lives in `Packages/SpyderPayKit`, synchronized from kepler-pay 0.29.0. There is no financial backend in this directory.

## Extraction contract
Move this directory, SDK, app-specific Info.plist OAuth/HTTPS configuration, Pay logo assets, and the relevant tests into a new iOS target. Replace remaining shared host dependencies (`WalletTheme`, `SpyderFinancialAspect`, `spyderControlGlass`, hex helpers, and native presentation helpers if used) with a standalone Pay design/support package. Do not copy Wallet seed/key/session stores. Preserve the Keychain operation-recovery service intentionally or design a safe migration when changing bundle ID. A separate OAuth redirect registration is required if the scheme changes. This is a migration boundary, not yet a standalone build.

## Current block UI01 (foundation + mode integration)
- Wallet has four tabs and right-hand spider menu; Pay uses its own five tabs and floating material blur (no refraction).
- SF system type, 10 locally persisted Pay-only accent colors; red default; error semantics unchanged.
- Actual SDK bank card directory, horizontally aligned cards, no simulated balances. Existing NFC card registration remains separate.
- Old `Console/Features/Fiat` removed by `.console-delete`; no duplicate Swift types.
- All authenticated network activity still uses existing signed-build configuration and SDK. No server URL or tokens added. Switching back clears Pay session; durable unresolved operation records remain in Keychain. App launch defaults to Wallet.
- UI02 and UI03–06 remain open: separate test-user switch, full bank card linking / OTP / balances / funding, complete service catalog, autopay, full history, and merchant checkout. UI01 full component catalog and visual acceptance are not complete.

## Validation
Swift SDK 19/19 tests (Linux Swift 6.2.1), Swift parser on changed app sources and test, palette white-text contrast >= 4.5:1. Xcode/iOS type checking, simulator/device, TestFlight, and live Sandbox not available in this environment. New XCTest navigation/accent tests are included but not executed here.

## UI02 — application architecture / Sandbox connection

- Public liveness probe uses existing `GET /health/live` in `spyderpay_core/postgres/api_v3.py` (kepler-pay 0.29.0). Requires `alive=true`, `real_money=false`, `api_version=3`. HTTPS-only, no redirects, no access token, no cookies. This is liveness, not readiness; protected `/health/ready` is not used. Login and authenticated jobs preflight liveness. On failure balances are marked stale and new operations blocked; no automatic monetary retry. `/v3/accounts` still validates customer role, sandbox and UZS independently. A signed trusted origin is required; liveness alone is not an attestation of a malicious server.
- Sandbox Center in Profile exposes origin hostname, actual check result/time, A/B selection, login/logout, pending-operation warning. Slots are labels, not accounts provisioned by the app. Bindings are SHA-256 fingerprints of issuer+subject in process memory after the server accepts the authenticated account directory. The same identity cannot bind both slots, nor can a bound slot accept a different identity during the model lifetime. Switching clears the current token, account/card/activity/receipt/preview data and pending UI, not the Keychain recovery record. A new OIDC login (`prompt=login`, `max_age=0`) is required; the staging identity provider must actually support switching users. Only one active session, no silent cached token for another user. Bindings reset on process termination. No fake users, OTP or balances.
- Access token remains in memory only and is rejected locally after expiration. Existing server authorization and MFA remain mandatory. Selecting a different account or session invalidates previous UI drafts. Existing pending references are not cleared by switching profile/platform. Scope of recovery remains the original account + origin; do not change origin spelling or trailing slash while an unresolved payment exists.
- RU/UZ Latin/EN settings persisted independently of Wallet. Tab titles, Sandbox Center, language and accent controls translated; legacy banking screen strings and detailed model notices remain RU (translation is not complete). No demo mode added.
- Public build-time settings declared in `project.yml`, read via existing `Config/Console-Info.plist`. Fill actual public values in the Console target settings or pass them as xcodebuild settings. No banking secrets, OIDC client secret, operator OTP, or private keys in the app. Current Auto Unpack does not allow modification of `.github/workflows`; no change to CI workflow. Since no verified staging origin/OIDC values were supplied, defaults intentionally blank and Pay remains disconnected. Use XcodeGen with existing project workflow. OAuth redirect registration `com.spyder.wallet.pay://oauth/callback` remains required. The trusted operator must provision two separate customer OIDC identities, memberships, account fixtures, and provide OTP through approved server procedures. The app cannot mint or create them. Do not use real bank data. Rebuild for a new trusted origin or compatible Rust implementation; no runtime arbitrary URL field.
- UI03 still required for virtual bank card OTP, actual card balances, P2P and funding; UI04–06 for services, recurring, full history, business. UI01's full component library and device visual acceptance also still open. Existing account transfers/invoice payments/NFC/recovery were retained, not reimplemented. This block cannot certify live financial flows.
- Validation: Swift SDK 21 tests passed on Linux (19 previous + 2 health contract tests). App Swift parser and pure Swift slot/language and vault logic harness; iOS XCTest files added for Xcode. No iOS SDK/Xcode, so no app type check, device build, TestFlight or live Sandbox verification. See the delivery report for exact checks.

## UI03 — Personal Banking

Cumulative overlay over UI01/UI02. The client now uses the existing card directory,
link/OTP/primary/revoke, virtual-card balance, P2P/activity and funding methods of
SpyderPayKit 0.29.0. It does not implement new server endpoints or a local ledger.
NFC Spider Card remains separately accessible. Account transfers and legacy wallet
invoice payment/recovery remain unchanged except for cross-operation gating.

### Recovery and limitations
- One bank operation per origin and authenticated subject is persisted in device-only
  Keychain; the record is created before preparation, contains immutable request UUIDs,
  and marks submitted before execute/funding confirm. No OTP or tokens are persisted.
- Unknown execution is status-only (or explicit server cancellation while pending).
  Explicit recovery of unknown preparation reuses the same UUID and terms. A terminal
  validated server snapshot is required before dismissing. A stale/invalid Keychain
  record or a request rejected after session change may require operator reconciliation;
  there is deliberately no user-facing force-clear or replacement request.
- OTP issuance is via trusted server operator (`tools.bank_card_lab issuer-code`),
  not SMS. OIDC step-up must preserve sid. If the session changes and a challenge is
  no longer accessible, the operator must reconcile the original request. Do not delete
  the app's Keychain records to bypass this. Test profiles must have separately provisioned cards.
- Funding confirmed is a consent only; settlement requires independent bank_consent,
  bank_ops, bank_review, bank_dispatch, evidence and reconciliation as specified by
  server RELEASE_V17_RU.md. No operator role or bank key in iOS. No final success until
  bank_state=settled. Two ledgers displayed separately; missing/stale data is not zero.
- P2P by linked card UUID, not PAN or phone. A separate card activity page lists up to 50
  returned P2P operations. A shareable operation confirmation is not a fiscal or official
  bank receipt. Full financial history, localized forms, checkout receipts and analytics
  remain follow-up work. UI03 banking forms are in Russian.

### Staging acceptance (not run in this environment)
1. Signed build with private HTTPS Sandbox API/OIDC, API v3, real_money=false, card and
   movement features enabled. Provision distinct customer accounts and assigned fixtures.
2. Sign in A, link UZCARD via operator OTP, refresh and record server card balance and UUID.
   Sign in B, link HUMO, record its server card balance and UUID; return to A.
3. Prepare 100000 UZS P2P A→B: verify fee 500 and total 100500 from server. OTP and MFA,
   execute once. Read settled status, refresh A, switch to B, refresh card balance and
   verify matching incoming operation ID and amount. Compare authoritative server records.
4. Interrupt connectivity during execute; relaunch and verify the same saved operation,
   status/cancel only, no second execute. Test expired/wrong OTP and cancellation.
5. Prepare deposit and withdrawal; confirmed must remain pending until operator finishes
   settlement. Verify each ledger after refresh. Test revoke/primary, expired token, user
   isolation, stale balances and incompatible health. Use a private test environment only.
6. Xcode 26 iOS 17+ build, compact iPhone light/dark/large text, TestFlight; no such
   acceptance is claimed by Linux parsing or unit tests.

## UI04 — Payments & Autopay

- Uses the existing kepler-pay 0.29.0 `/v3/sandbox/services`, `/v3/sandbox/payments`, `/v3/sandbox/autopay` and bank card challenge routes. No backend changes, mock balances, scheduler or real money integration.
- Server catalogue, local category/account search, assigned service accounts, server debt lookup, saved templates/favourites, partial debt payment within server bounds. Accounts, bills and offers are created by authorised providers, not by consumers. A saved template is a saved service account, not a separate custom payment instruction.
- Card checkout: service invoice creation or preview of exact `spiderpay://sandbox/invoice/<lowercase UUID>` links from manual entry, camera (existing VisionKit scanner on supported devices) or image. Existing signed wallet QR flow retained. No automatic external URL opening or OS-level link registration.
- Autopay: select an existing service offer (fixed amount and daily/weekly/monthly frequency), first due, expiry, count 1–24, server-bound consent, OTP, MFA, pause/resume/cancel, server run history. Resume requires a compatible server session; no local scheduler. Generic non-service offers are not exposed in UI04.
- Durable Keychain record per origin and authenticated identity, separate from bank P2P, cross-blocks new client monetary operations while unresolved, keeps UUIDs stable, saves before execute/approve. No OTP storage. Recovery only uses status for known operations, or explicit same-ID preparation for unknown drafts. If preparation cannot be recovered after session change or invoice expiry, operator reconciliation is needed; no unsafe reset. Cancellation is not refund. Paid checkout uses official non-fiscal receipt and ShareLink. Receipt is only retained for the active operation here; unified persistent history is UI05.
- Services forms are Russian, existing language and accent settings retained. Xcode/iOS semantic build, device, TestFlight, and actual Sandbox integration not verified; no API origin/OIDC values provided. SDK and pure Swift records/tests compile on Linux; 33 tests passed (21 SDK, 6 UI03 record tests, 6 UI04 record/link tests). App sources parse only. SDK models changed from Decodable to Codable to persist validated records; no routes added.

## UI05 — Financial Management

- `SpyderPayFinancialHistory.swift`: read-only projection across wallet postings, virtual P2P, indexed virtual card receipts, and mandate runs. No balance or financial execution is implemented locally.
- `SpyderPayFinancialView.swift`: filters for period/source/category/status and search, incremental display (30 rows), detail sheets and explicitly test-only sharing. Separate analytics for wallet gross merchant payments, indexed card payments net of confirmed refunds, and successful mandate runs. No combined total across ledgers; transfers, funding, reserves, refunds as independent ledger entries, and unknown kinds are excluded from expenses. P2P pending/declined amounts are proposed, not debits. Refunds on card receipts reflect current receipt state, not refund-date cash flow. Results reflect fetched records and active filters, not a complete statement.
- Server bounds: 50 wallet postings per account (up to first 10 accounts per refresh), 50 P2P records, up to 10 most recent mandates with 100 runs each, 30 most recent local receipt references per refresh. Errors and truncation are surfaced; authorization failure clears the session. No global history, older card receipt discovery, full funding history, or cross-device receipt index exists in Core 0.29.0.
- `SpyderPayReceiptIndex.swift`: one validated, immutable paid Checkout reference per Keychain item, scoped to HTTPS origin and authenticated identity, WhenUnlockedThisDeviceOnly, no sync. On terminal checkout dismissal, save reference before removing recovery record. All receipts displayed by history are fetched from the server and validated against the saved reference. The index is not an archive of actual receipts or authoritative balances. Earlier checkouts not recorded by this version are not backfilled.
- `SpyderPaySecurityView.swift`: local device-owner authentication preference (Face ID/Touch ID or passcode, if available), verified when changed and before login when enabled. Existing OAuth, OTP, MFA and background session locking remain mandatory as before. Device auth is an optional UI gate, not an independent financial authorization or replacement for server identity. It is device-wide within Pay, not a per-user backend policy. Notification authorization status and system settings only; no payment push or simulated payment alerts. Amount masking is a presentation preference, not access control; entered form values and required confirmation details can remain visible.
- History and new security UI localized RU/UZ/EN. Existing Russian-only banking/payment forms and raw server/error values are not fully localized. iOS 17+, Xcode 26 target unchanged. No new external dependency or server change.
- Test: 21 SDK + 6 UI03 + 6 UI04 + 7 UI05 pure Swift tests passed on Linux Swift 6.2.1 (test harness imports production SDK, copies the pure operation/history source into test target). Swift parser validation and Auto Unpack verified. No iOS build, device Face ID, Keychain integration, or live Sandbox acceptance in Linux.

## UI06 — Business & Checkout + branded notifications

- Sandbox Center adds a third, separate Business slot (merchant role only); A/B remain customer-only. Role is verified by `/v3/accounts`, plus the merchant directory endpoint. No service or partner credentials on device.
- Merchant workspace uses the existing `/v3/sandbox/business/directory`, `orders/create`, `orders/status`, `events`, `desks/{id}/report` endpoints. Invoice status/cancel/refund use `/v3/sandbox/payments/invoices/{id}` and its documented mutations. Stores and desks must be provisioned by a Sandbox operator. Server code is unchanged.
- Order creation and refund parameters are persisted per origin + identity in Keychain before dispatch. Unknown results require explicit reconciliation; same ID and fresh MFA, never automatic retry. A refund read-only check cannot uniquely establish whether an individual partial refund executed. Reconciliation may execute the original request if not already processed. Cancellation is not a debit and status can be checked using the original order reference.
- QR and share use the exact `spiderpay://sandbox/invoice/<uuid>` format. An incoming link in the unlocked Wallet shell only offers preview after customer sign-in; it does not debit. Background/lock clears in-memory incoming links. Cold launch while locked and system routing must be tested on device; scanning and paste remain supported.
- `Packages/NativeSoundKit` contains the original owner-provided library (0.1.0 from NativeUIComponents 0.8.0). The unchanged MP3 is preserved. `Console/Resources/PaySounds/spyder-pay-chime.caf` is decoded PCM 16-bit 44.1 kHz stereo for the system notification facility; explicitly copied to the main app bundle. This path uses UserNotifications, not AVAudioPlayer, so there is no manual background playback or silent-mode override. MP3 license status remains unverified as noted by the original library.
- Profile > Notifications > Test notification requests alert/sound permission and schedules a clearly marked local test after two seconds. It is not a server event. Existing Wallet/chat push behavior is preserved; pay/pay_test taps do not trigger chat navigation. For remote alerts the APNs provider must use `aps.sound = "spyder-pay-chime.caf"` and `spyder_event = "pay"`. The supplied `Docs/pay-test.apns` is a simulator fixture, not a delivery provider. Test with `xcrun simctl push booted com.spyder.wallet <path-to-pay-test.apns>` after installing a build. No Pay device registration or server delivery API is available in kepler-pay 0.29.0; actual APNs delivery and iPhone playback are not verified.
- All UI06 monetary data comes from server responses. Server address/OIDC configuration, provisioning, Xcode build, physical device notification sound, real APNs provider, and end-to-end Sandbox acceptance remain open. No real money support.


## UI06 CI compatibility hotfix

The TestFlight job 131867405748 stopped in the Python regression suite before Xcode compilation: 302 tests, 12 assertion failures and 4 missing-file errors. The assertions now track the approved independent Pay platform, right-hand menu mark, server-backed virtual cards, and session boundaries. No tests were deleted or bypassed. Duplicate root tests were also synchronized with existing authentication and chat routing.

Local checks (Linux, Swift 6.2.1): CI suite 299 passed, 3 Apple-SDK-only checks skipped; root suite 31 passed; SpyderPayKit 27 passed; 23 portable financial model tests passed; MessageChain 7 passed; Swift frontend parsing and repository integrity passed. Xcode compilation, signing, TestFlight and device/Sandbox acceptance remain unverified.

## UI06 Xcode compiler hotfix 2

TestFlight job 131873459351 passed all 302 pre-build regression tests on macOS, then failed at the iOS Release archive with exit 65. The compiler reported `SpyderPayServicesView.swift:196:171: the compiler is unable to type-check this expression in reasonable time` (recurring run history). The uploaded log ZIP has a truncated central directory, but the full main job log was recovered from its complete deflate stream. No other compiler error appears in that log.

The recurring-run summary is now compiled in an independent Foundation-only helper using the SDK's actual `SandboxRecurringRun` type. The services screen uses explicit types and smaller result-builder subviews for categories, service accounts, offers, mandate forms/actions/history and history rows. Analogous nested expressions in financial analytics and Business checkout were simplified. Existing SDK, monetary execution, authentication, security gates, sound resource, signing configuration and prior regression tests are unchanged. Two new XCTest cases cover display of server values and hidden amounts.

Verification on Linux is not an iOS archive: the real Apple SwiftUI type checker and Xcode Release linker are unavailable here. The next macOS build must validate them. No warnings in unrelated Wallet code were suppressed or treated as failures.
