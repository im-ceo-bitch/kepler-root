# Spyder Root — исправление сборочного контура

База: полный GitHub ZIP fd07d5063b4bfb23ce09f148216241e435e48a7b.

- Восстановлен контракт сообщения об отсутствующем framework; fail-closed не отключён.
- macOS release CI готовит native Lab до первой генерации Xcode-проекта. Повторный вызов archive проверяет ARM64 и экспорт framework и переиспользует его только в пределах того же runner и ревизии.
- Один путь сборки Rust/Qt для CI и локального iOS build; свежая директория CMake, явная iOS toolchain/arm64, проверка нативного entrypoint.
- Swift language mode 5.0 вместо 5.10, во всех трёх спецификациях. Swift 5.10 — версия toolchain, не language mode.
- Workflows, signing, bundle, versioning, Blockchain и Connect не изменены.

Загрузить только один root-update*.zip в корень репозитория. Если прежний ZIP остался в GitHub, удалить его в том же коммите. После распаковки вручную запустить iOS-only TestFlight workflow.

Граница проверки: Linux source/CI tests и синтаксис Swift/Bash. Xcode/Qt iOS SDK, Cargo, Apple credentials и физический iPhone отсутствуют; компиляция, подпись, загрузка и запуск на устройстве не подтверждены.
