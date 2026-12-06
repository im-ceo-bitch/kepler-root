# Spyder Root — iOS / macOS + private node controller

Bundle ID: `com.spyder.root`. App Store Connect name: **Spyder Root**. Repository: **kepler-root**. iOS 17+, macOS 15+, native SwiftUI. macOS archive contains Intel x86_64 and Apple Silicon arm64 slices.

This is the first development release, not a production-money network. The app supports owner-key authentication, private Devnet creation, process control, treasury transfers and an operation journal. Public owner-key provisioning happens locally on the Mac. The server never receives a mnemonic or a private treasury key.

## 1. Install the two workflow files separately

Create these paths on `main` in GitHub and paste the contents of the separately delivered files:

- `.github/workflows/root-auto-unpack.yml`
- `.github/workflows/root-testflight.yml`

Do not place these YAML files at repository root. The ZIP intentionally excludes `.github/`. The unpacker preserves existing workflows.

If GitHub rejects bot commits, open repository Settings → Actions → General → Workflow permissions and allow Read and write permissions, subject to the repository/organization policy. Branch protection can also block direct bot pushes; the workflow reports the failure instead of force-pushing.

## 2. Add signing secrets to this NEW repository

Settings → Secrets and variables → Actions → New repository secret:

| Secret | Value |
|---|---|
| `APPLE_TEAM_ID` | The 10-character Apple Developer team ID that owns `com.spyder.root` |
| `APP_STORE_CONNECT_KEY_ID` | App Store Connect team API key ID |
| `APP_STORE_CONNECT_ISSUER_ID` | Issuer ID for that API key |
| `APP_STORE_CONNECT_API_KEY_BASE64` | The .p8 private key, encoded as Base64 (PEM text is also accepted) |
| `SPYDER_ROOT_SERVER_URL` | OPTIONAL: the future HTTPS admin hostname, e.g. `https://root.your-domain`; no seed/token/path |

Use the same working Apple API credentials as Wallet only if they belong to the team which owns Root and have access to its app and cloud signing. Repository secrets are not inherited automatically from another repository. No .p12 is required by this workflow. API/cloud-signing authorization is checked by Apple during upload; a local code check cannot verify your account permissions.

Never put the seed phrase, node keys or gateway token in GitHub secrets or source files. They are unnecessary for building the app.

## 3. Upload the source ZIP

Upload exactly one **`root-update.zip`** to the repository root on `main`. The unpacker accepts `root-update*.zip`, applies files, removes the archive and commits the source. Its completion starts the TestFlight workflow through `workflow_run`; this works even though the unpacker's bot commit does not trigger a normal push build.

UI patch bundles containing a README and patch files are review inputs, not deployable updates. Do not upload them using the root-update ZIP naming convention. Integrate reviewed changes on top of current sources, test the resulting commit, and trigger the unified TestFlight workflow manually. The unpacker does not apply a patch-only ZIP or start a release from it.

The build downloads the unpacker's exact applied-commit SHA and verifies it belongs to `main`. It builds that commit, runs Python and macOS XCTest checks, compiles both archives, then asks Xcode to cloud-sign and upload them. The runner is `macos-26-intel`; it uses the image's installed default Xcode rather than requiring one invented application path. The app deployment target remains macOS 15.

Manual retry: Actions → **Spyder Root - TestFlight iOS and macOS** → Run workflow → choose `both`, `ios`, or `macos`. If one upload succeeded, retry only the failed platform. Build numbers are read from Apple and incremented; the two platform archives get distinct numbers. Keep this workflow as the only publisher for Root to avoid external build-number races.

An upload success means Xcode accepted the upload. Apple processing and TestFlight tester access are separate; this workflow does not publish an App Store release or automatically assign external testers. A processing/error status must be checked in App Store Connect.

## 4. Install the node service on the Mac

The TestFlight application is a controller. The persistent service is installed separately so the TestFlight build's expiration/closing the UI does not stop the blockchain.

1. Install the app and create a NEW administrative phrase. Store it offline. On iPhone or a second Mac, import the same phrase. There are no email accounts or registration endpoints.
2. In the app, open **Подключение** and copy the **public owner key** (64 hex characters).
3. Download/clone the unpacked repository to the Mac. Install Xcode Command Line Tools (`xcode-select --install`) and, if needed, Homebrew from its official website. Install Rust and Python 3.11+ (`brew install rust python@3.12`). The installer reports missing dependencies rather than silently installing Homebrew.
4. In Terminal, from the repository directory:

```bash
bash Node/install-mac.sh YOUR_64_CHARACTER_PUBLIC_OWNER_KEY
```

Only the public key belongs in this command, NEVER the mnemonic. The installer builds the supplied Rust engine, creates a private virtual environment, copies runtime files to `~/Library/Application Support/SpyderRoot`, and registers a user LaunchAgent. Data lives in its `data/network` directory. Re-running the installer preserves the ledger and rejects an unexpected owner change.

The lightweight Root administration service automatically starts **after login**. Validators and the Wallet Gateway are OFF by default after the On-Demand update, including migration from the legacy `autostart` marker. Use Overview → Start or opt into auto-start at macOS login. Stop disables auto-start; Restart preserves it. Closing the TestFlight UI does not stop the service or the active chain. Mac sleep interrupts network availability. See `docs/ON_DEMAND_NETWORK_RU.md` for the shutdown protocol, upgrade requirements and verification limits.

5. On Mac, set the app server to `http://127.0.0.1:29100` and connect.
6. On **Сеть**, choose the initial test SPD allocation and create Devnet. This is one-time genesis creation, not additional minting. The treasury address is derived on the app from the administrative phrase using the existing Wallet SPD path. Root authentication uses a separate domain-derived signing key.
7. Start the network. Process status is distinct from BFT health; verify that certified height appears and advances. An authenticated app is not evidence that all validator processes are healthy.

## 5. Connect iPhone and the existing Wallet through Cloudflare

Set up a named Cloudflare Tunnel on the Mac and map two HTTPS public hostnames:

| Public hostname example | Local service | Client |
|---|---|---|
| `root.your-domain` | `http://127.0.0.1:29100` | Spyder Root admin app |
| `rpc.your-domain` | `http://127.0.0.1:29080` | Existing Spyder Wallet |

The names above are placeholders, not deployed URLs. Cloudflare setup requires your domain/account; it has not been performed in this delivery. Expose only these HTTP services; validator ports remain loopback. Do not place a browser-only Cloudflare Access login page in front of these native APIs without implementing the corresponding client authentication.

Enter the admin HTTPS origin in Root on iPhone. Only the locally provisioned owner public key can authorize requests. Each signature binds server identity, method, path, timestamp, unique nonce and exact request body. Nonces persist in SQLite; replay attempts fail. The mnemonic stays in device Keychain and administrative key material is cleared when the app locks.

After network creation, Root → Подключение → Показать настройки доступа Devnet exposes the gateway token and genesis after a local presence check. Enter these and the `rpc` hostname in the existing Wallet's Spider Chain settings. The RPC token authorizes only the existing devnet gateway, not Root admin routes.

## Implemented operations

- Local creation/import of a BIP-39 owner phrase; Keychain and local user-presence check.
- Signed admin connection from macOS and iOS to the same service.
- One-time creation of four unique validator identities, shared validated genesis, treasury allocation and private gateway token.
- Starting/stopping/restarting missing processes, certified height, disk free space, process status.
- Treasury balance and signed test-SPD transfers, server-persisted pending transaction, retry of the SAME signed transaction, BFT confirmation polling and audit journal. HTTP 202 is queued, never displayed as a confirmed transfer.
- Existing Wallet-compatible signing/address format, a copied snapshot of the user's supplied blockchain source under `Engine/`, plus a small Rust genesis validation utility.

## Not implemented in this release

Additional minting, validator reconfiguration/governance, mainnet launch, multi-server topology management, encrypted backup/restore UI, token listing/exchange pricing, APNs delivery. Registering Push Notifications in Apple Developer is compatible with later use; these builds do not yet request/register push notifications or include their entitlements. No functional button claims these capabilities.

There is no remote arbitrary command execution or OS root account requirement. Network creation refuses to replace an existing network. Before operating a valuable network, owner rotation, device revocation, independent security review, backup/restore and independent validator deployments remain necessary. The present server is a development tool with one owner identity; importing the same phrase on multiple devices gives them the same authority.

## Validation and limits of this delivery

Locally executed: Python authorization/replay/HTTP/configuration tests, ZIP extraction tests including path traversal and symlinks, plist/assets checks, shell/JavaScript syntax, and the supplied Python wallet-gateway/mTLS tests. Network creation tests stub the Rust validation subprocess; they do not claim to have run a real validator quorum.

Included for GitHub's macOS job: XCTest checks for deterministic owner-key derivation, domain separation, protocol fixtures and endpoint validation. Xcode, Swift and Rust toolchains were unavailable in the preparation container. iOS/macOS compilation, XCTest, macOS installer execution, real four-validator progress, Apple cloud signing, TestFlight upload and on-device layout checks have NOT been executed here. The workflow is set up to run the available build/test gates before upload; the first Actions run will supply that evidence.

Relevant platform documentation:
- https://developer.apple.com/help/account/certificates/cloud-managed-certificates
- https://docs.github.com/en/actions/reference/runners/github-hosted-runners
- https://developers.cloudflare.com/tunnel/

## Local testnet update — 2026-11-24

Root now reads the four validator certified RPC endpoints directly, comparing the
highest shared block, its transaction commitment and state root. The UI displays
individual heights and common height; missing or mismatched evidence blocks new
Root treasury submissions. A pending treasury transfer is cleared only after
matching receipts and inclusion on all four validators, or a consistent expiry
with unchanged nonce. This checks local certified responses, not independent
cryptographic verification of all consensus certificates. The existing Wallet
Gateway still reads one validator; this update does not change Wallet or Pay.

**Mac steps:** after the repository ZIP installer completes, download the new
source to the Mac and run `bash Node/testnet-mac.sh`. This builds the Rust engine,
creates an isolated acceptance network under `~/Library/Application Support/SpyderRoot/acceptance`,
checks two signed transfers before/after restart, and writes `acceptance.json`.
It does not change the operational treasury, owner key or genesis. Keep logs and
private keys local; share only the report and sanitized logs. If any gate fails,
do not proceed to real assets. Then run `bash Node/install-mac.sh PUBLIC_OWNER_KEY`
using the public owner key already shown in Root. The new server runtime must be
installed separately from the TestFlight app; updating the app alone is insufficient.
Existing configured genesis is preserved; no additional minting or reset is allowed.

On macOS Root connect to `http://127.0.0.1:29100`, create Devnet only if no network
exists, choose a test allocation (default 1,000,000 SPD), start and wait for four
matching nodes. Confirm that a test transfer appears in the audit as finalized
before trying the next one. Restart uses the existing signer keys and WALs.
For iPhone access the previously documented HTTPS tunnel setup is still necessary;
never expose the localhost validator ports directly. This update does not launch
public testnet/Mainnet or issue any real-value assets.

Local delivery checks: Python unit/model gates and Swift parser, not macOS Xcode
build, Rust native acceptance, actual Mac installation or TestFlight delivery.

## Spider Connect — USB-обновление Spyder OS (macOS)

Новый раздел находится в нативной боковой панели Spyder Root. Для реальной USB-прошивки используется локальная инженерная сборка того же macOS target: запустите `Build Spider Connect.command`. Официальный TestFlight target сохраняет App Sandbox; локальный build имеет отдельный bundle ID и не заменяет официальную установку. Документация: [интеграция Spider Connect](docs/SPIDER_CONNECT_INTEGRATION_RU.md).
