# Spider Blockchain → Spyder Root: проверенная синхронизация исходников (10.11.2026)

**Область:** Devnet v0.5.2. Это НЕ сертификат безопасности и НЕ разрешение запускать монету с реальными деньгами.

## Исходники

- Единственный эталон: предоставленный `kepler-blockchain-main.zip`.
- Обновлены девять разошедшихся файлов Root/Engine (BFT reactor, runtime, peer, finality, Rust-тесты, gateway/mTLS, Block1 gate).
- В Root/Engine дополнительно перенесены недостающие файлы upstream: `research`, `integration`, `rust-toolchain.toml`, новые тесты и документация, чтобы встроенный Engine не был урезанной копией.
- `Engine/src/bin/spider-root-validate.rs` **сохранён**, так как это специальный бинарник Genesis для Root; в исходном Blockchain такого файла нет.
- `docs/BLOCK_01_SHA256.txt` имел устаревшую ожидаемую сумму `tools/block1_release_gate.py` в исходном Blockchain. Мы проверили байты файла и исправили **только** контрольную строку на действительную SHA-256 `665f7b4ad2f6512f5bf0dd250c0ba76d5c03963dbfc707d26684d52485eb27de` в двух репозиториях. Сам Block1 gate не отключался.

## Проверки

```bash
python3 ci/verify.py
python3 -m unittest discover -s ci/tests -v
python3 -m unittest discover -s Node/tests -v
python3 -m unittest discover -s Engine/gateway/tests -v
bash ci/verify_engine_build.sh
```

Последняя команда требует Cargo, запускает Rust build/test/clippy; без исполнения её на macOS/Linux **нельзя** утверждать, что новая версия Rust успешно собирается. Отдельно необходим реальный четырёхузловой Devnet smoke с сертифицированной финальностью.

`ci/engine_snapshot.json` фиксирует SHA-256 93 критичных исходников/тестов и позволяет отлавливать непреднамеренный дрейф, но НЕ является подписью или свидетельством отсутствия вредоносного кода. При намеренном апгрейде повторите обзор upstream, обновите манифест и снова пройдите тесты.

## Доставка

Root: поместите `root-update.zip` в корень `kepler-root` и дайте штатному unpacker обработать файл; не добавляйте параллельно другой `root-update*.zip`. Распаковщик пропускает `.github`, поэтому workflow не меняется.

Blockchain: поместите `spider-update.zip` в корень `kepler-blockchain`, предварительно убрав другие архивы обновлений. Действующий installer проверяет Cargo на GitHub до коммита изменений. Если тесты падают, не обходите проверку.

Wallet: исходники кошелька НЕ менялись на этом этапе. Перед переводом требуются живые валидаторы, HTTPS gateway, genesis hash и Devnet token (их не надо отправлять в GitHub или чат).
