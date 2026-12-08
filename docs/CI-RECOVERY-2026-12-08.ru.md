# Spyder Root — исправление CI 08.12.2026

Основание: исходный ZIP `kepler-root-main 7.zip`, commit `a410f024274b4ca1583052396c19f448e4a12716`, лог `129742823409` (iOS-only #8).

## Причина
Rust host tests: 3/3 passed. ARM64 Rust release completed. Сбой был в проверке `lipo -verify_arch arm64 <library>`: Apple lipo интерпретировал имя файла как ещё одну архитектуру. Xcode archive и upload в этом запуске не выполнялись.

## Изменения
- Во всех четырёх ошибочных вызовах Apple lipo исправлен порядок аргументов; все проверки Mach-O используют инструменты активного Xcode через xcrun. Дополнительно проверяется ARM64 основного iOS executable; универсальная macOS сборка проверяет x86_64 и arm64.
- Rust 1.100.1 зафиксирован по успешному компилятору в логе; cross-build использует lock, разрешённый host tests. Между отдельными запусками полная воспроизводимость зависимостей пока не гарантируется: исходный Lab crate не содержит Cargo.lock.
- Учтены Bash 3.2, host Qt kit, Objective-C++17, статический iOS QPA plugin, SDK/Xcode в ключе повторного использования framework. Qt 6.10.2 сохранён. Эти изменения требуют проверки реальной сборкой Apple SDK.
- Сохранение Xcode result bundle в RUNNER_TEMP, очистка только временных archive/result путей. Никакого отключения проверки архитектуры, подписи, sandbox или обязательного SpyderLabKit.
- Повторяются временные сетевые ошибки при чтении Apple API. В unified workflow подтверждение после успешного upload различает явный FAILED/INVALID/blocked и ещё не законченный Apple processing: pending по таймауту выдаёт предупреждение, а не ложное падение компиляции; доступность TestFlight не объявляется подтверждённой.
- Workflow, bundle ID `com.spyder.root`, версия 2.0, сервер, блокчейн, интерфейс, криптография и существующие функции не изменены.

## Проверки в Linux
- CI unit tests: 58 passed, в том числе регрессия lipo с подменёнными Apple tools и 4 mock-теста ASC. Node service: 69 обнаружено, 51 passed, 18 skipped. Swift frontend parse для iOS ARM64 и macOS Intel. Shell syntax, YAML, JavaScript syntax, plist и pinned engine/upstream source checks passed.
- Не выполнены: реальная Qt/iOS C++ компиляция, Xcode typecheck/archive, подпись, Apple upload/processing. Среда не содержит macOS/Xcode и Cargo; Rust результаты относятся к предоставленному логу, не к новому CI запуску.

## Установка
Загрузить `root-update.zip` в корень действующего репозитория; дождаться успешного ручного или push-triggered Unpack Update. После завершения распаковки вручную запустить на main `Spyder Root - TestFlight iOS only` или `Spyder Root - TestFlight iOS and macOS`. Другие update ZIP убрать. ZIP рассчитан на применение к существующему проекту: сохранены workflow и уже находящиеся в Git symlink-файлы Swift harness; unpacker запрещает их в ZIP. Никаких секретов не включено.
