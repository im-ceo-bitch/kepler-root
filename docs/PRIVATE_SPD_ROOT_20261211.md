# Root — постоянная эмиссия SPD: офлайн-подготовка

NO-GO для реальных средств. Root по-прежнему администрирует только закреплённую `spider-devnet-1` (iOS/macOS). Текущие Info.plist, ключи, Node/service.py, Rust Engine и данные сети не заменяются. В Engine/testnet добавлен тот же Python-инструмент подготовки, что в spider-update.zip от 11.12.2026. Это синхронизация формата кандидата, не синхронизация ядра.

В приложении: Сеть → Эмиссия SPD → импорт candidate.json → просмотр точной эмиссии, распределения, ключей и хешей → импорт proofs.json. Экран пересчитывает хеши и проверяет представленные подписи, показывает количество; не подписывает, не импортирует seed, не сохраняет новую сеть, не запускает её. Swift JSONDecoder не является строгим валидатором дублирующихся полей; обязательна независимая строгая Python и Rust-проверка исходных файлов. Не загружать seed или приватные ключи в JSON.

На доверенном компьютере (не CI, не чат), из корня Root:

```
python3 -m pip install -r Node/requirements.txt
python3 Engine/testnet/private_spd.py prepare --spec /path/to/spec.json --out /path/to/candidate.json
python3 Engine/testnet/private_spd.py verify --candidate /path/to/candidate.json --proofs /path/to/proofs.json
```

Шаблон `Engine/testnet/private-spd-spec.example.json` намеренно не заполнен. Нужны утверждённая эмиссия, новые ключи, распределение и подписи всех участников. Не переиспользовать ключи тестовой сети. Строгий Rust verifier и release gates находятся в отдельном обновлении блокчейна; встроенный Engine Root отличается и не заменён. До живой сети требуется синхронизировать Engine, согласовать новый контроллер, отдельные trust anchors, новый gateway, signer/custody, параметры монет, провести независимый аудит и проверки консенсуса. Никакой автоматической миграции старых тестовых балансов.

Проверено: 7/7 Python issuance tests, 69 Node tests (51 passed, 18 skipped), Swift frontend syntax parse. Добавлены XCTest с Python fixture (u64 max, signatures, tamper), не исполнялись: Linux без Apple SDK. Xcode build и живой запуск не проверены. Обновление применяется штатным ci/unpack.py, содержит project.yml как обязательный маркер; workflows и текущие pins не меняются.
