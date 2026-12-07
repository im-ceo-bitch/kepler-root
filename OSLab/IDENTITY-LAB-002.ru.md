# Spyder OS Lab 002 — Identity / Security Foundation (REVIEW CANDIDATE)

Это исходный кандидат отдельной лабораторной сборки Root. Не production, не обновление живых валидаторов, не доказательство готовности или успешной сборки iOS. Использовать только тестовые seed и SPD devnet.

## Основание и границы

- Root `kepler-root-main 4.zip`: исходный `OSLab/shared/experience` на Qt/QML и C++, UIKit/Objective-C++ host; существующий Swift launcher не изменялся. Платформа, Root Authority, `project.yml`, обычный TestFlight workflow и 102 pinned Engine files сохранены.
- Wallet `kepler-spider-main 3.zip`: `Packages/SpyderCore/Sources/SpyderCore/Identity.swift`, `IdentityTests.swift`, `Console/SpiderDevnet/SpiderCertifiedWalletClient.swift`. Identity ID совпадает с Wallet v1: HKDF-SHA256 от канонической 24-word English mnemonic, salt `com.spyder.wallet.root.v1`, info `identity-signing.v1`, Ed25519 public key (lowercase hex). Отдельный осевой ключ `os-anchor-signing.v1` и случайный device signing key. Новый OS device certificate имеет отдельный домен; не является Wallet/Kelvin role certificate и не выдаёт им полномочий.
- Blockchain `kepler-blockchain-main 3.zip`: transfer-only `src/tx.rs`, `src/ledger.rs`, `src/block3/certified_rpc.rs`, `src/block.rs`. Нет штатного IdentityRegister, identity state root, бесплатной регистрации, device revocation registry или публичного proof of BFT finality. Не добавлены фиктивные endpoints и не изменён Engine.

## Сценарий

1. В отдельной iOS Lab-сборке после существующей авторизации Root нажать CPU в toolbar. Лаборатория открывает свою QML-настройку. Desktop preview не создаёт/хранит реальные креденшелы.
2. Create test Spyder ID: CSPRNG 256 bits, BIP39 English + checksum. Записать 24 слова офлайн; повторить все слова. Restore test Spyder ID: ввести валидные 24 слова. Для создания существующая запись не перезаписывается. Профиль не импортирует кошелёк SPD и не управляет Root Authority.
3. Выбрать Standard или Sovereign. Создаётся защищённая запись iOS Keychain, `WhenPasscodeSetThisDeviceOnly` + `UserPresence`, без sync. Мнемоника и корневой ключ не сохраняются. Сохранены только scoped ключи устройства и anchor, их подписи корневым ключом, режим и при наличии подписанная транзакция. При повторном входе Keychain требует аутентификацию, затем выполняется локальная проверка подписи случайного challenge. Это не удалённый challenge-response. QML secret input и JSON/FFI временно содержат чувствительные данные; best-effort очистка, не доказанная полная zeroization. Не использовать реальные seed и не распространять эту сборку без аудита.
4. Settings → Spyder ID · Security Mode. Standard разрешает только явные сетевые операции identity Lab; Sovereign отказывает в них в C++ и Rust. Симулированные Wi-Fi/Bluetooth выключаются; не отключаются реальные iOS radio, камеры, модем, системные службы или Root networking. Kelvin, App sandbox, verified boot, attestation, TEE, peer pairing/revocation, recovery vault, полноценное разделение доменов ОС ещё не реализованы в Lab. Переключение требует защищённого чтения/обновления Keychain, фон/уход из Lab очищает сессию и токен. Скриншоты и отладчик не считаются безопасно заблокированными.
5. Сетевой опыт требует работающего **действительного** HTTPS wallet gateway, его devnet bearer token (не Root admin credential), ожидаемого genesis hash, запущенных валидаторов. Не вводить seed или ключ на сервер. Gateway origin вводится вручную из доверенной конфигурации. TLS стандартный, редиректы запрещены, сертификат не игнорируется, секрет токена в RAM, не хранится в settings. На iOS Qt SSL backend должен быть доступен; иначе запрос не запускается.
6. В Standard профиле виден отдельный anchor-address. Пополнить его из своего тестового SPD Wallet минимум на 21,001 atomic SPD (0.000021001 test SPD). Только после явного consent отправляется штатный signed self-transfer: 1 atomic SPD возвращается на свой адрес, комиссия 21,000 atomic SPD (0.000021 test SPD). Root identity key не подписывает финансовую транзакцию. Anchor private key не совпадает с Wallet SPD key. Подписанная привязка root public key ↔ anchor public key остаётся локально; её публичный JSON можно сохранить отдельно. Не считать это полноценной записью ID в consensus registry: в блоке находятся публичный anchor key и transfer, но не весь ID/certificate. Обязательная бесплатная регистрация потребует отдельного protocol upgrade.
7. До POST сохраняется точная подписанная транзакция и genesis в Keychain. HTTP 202 означает queued, не final. Check certified inclusion сверяет chain ID, genesis, gateway network/finality flags, txid, точный signed payload, подпись, block height/hash, Merkle root и наличие tx. Самостоятельная проверка validator quorum не реализована: доверяем certified gateway в отношении BFT finality; он не возвращает commit certificate через этот API. Публичный ID восстанавливается по 24 словам; ранее записанный anchor можно восстановить по публичному TXID с проверкой блока (не секрет и не альтернативный вход). При nonce != 0 новая регистрация не создаётся. При неизвестном результате разрешён только явный retry **той же** сохранённой подписи в той же genesis; истёкшая транзакция не заменяется автоматически. Текущий chain signing domain не содержит genesis hash, поэтому защита от replay между разными сетями с тем же chain ID требует протокольного изменения.

## Сборка (на Mac)

Нужны Xcode, XcodeGen, CMake, Rust stable/cargo/rustup, Qt 6 iOS kit с Quick, Controls, Effects, Network и рабочим TLS backend, доступ к crates.io. Проверить лицензию Qt. Никаких SDK/приватных ключей в ZIP. Новый Cargo.lock не сгенерирован в среде без Cargo; первый build должен разрешить зависимости и зафиксировать проверенный lock до релиза. Не изменять production workflow до ручной приёмки.

```sh
export QT_IOS_DIR=/path/to/Qt/6.x/ios
bash OSLab/build-ios.sh
```

Скрипт сначала запускает Rust unit tests на Mac, затем собирает ARM64 staticlib, Qt framework и unsigned iOS Debug по существующему `project-lab.yml`. В Xcode открыть `SpyderRoot.xcodeproj`, выбрать устройство и свою подпись. Это НЕ гарантирует успешную сборку, запуск Qt embedded host или upload TestFlight. Обычный `xcodegen generate` собирает стандартный Root без Lab. Не называть ZIP `root-update*.zip`: автоматический workflow игнорирует Lab и не рассчитан на этот эксперимент.

## Проверки выполненные в Linux sandbox

- `python OSLab/verify.py`: 45 upstream файлов неизменны, 5 shared adaptations и 3 additions (включая исходные адаптации предыдущей Lab).
- `python ci/verify.py`: PASS, 102 pinned Engine files.
- `python -m unittest discover -s ci/tests -q`: 28 PASS.
- `python -m unittest discover -s Node/tests -q`: 69 total, 51 PASS, 18 skipped.
- `python OSLab/identity/tests/reference_contract.py`: 2 PASS, независимая Python проверка Wallet vector и существующего gateway transaction validator. НЕ выполнение Rust или iOS.
- `bash -n OSLab/build-ios.sh`: PASS.
- Не выполнено: cargo test, Qt/C++/QML compilation, iOS build, Keychain runtime, actual devnet submit/finality, iPhone/iPad, independent BFT proof. Нет Rust toolchain, Qt SDK, Xcode и действующей devnet конфигурации/доступа. Не выдавать за протестированную production реализацию.

## Следующий консенсусный этап (не входит в этот архив)

Нужен версионированный IdentityRegister/DeviceEnroll/DeviceRevoke с отдельным signing domain и genesis binding, детерминированным identity state и state-root commit, правилами replay/idempotency, бесплатной или sponsor registration с anti-spam, проверяемыми Merkle + quorum proofs, RPC, миграцией старой сети, тестами BFT restart/replay и согласованным обновлением всех валидаторов. Не мигрировать существующую сеть без отдельного принятия протокола. После этого заменить anchor adapter, а не притворяться что self-transfer — нативный реестр идентичности.
