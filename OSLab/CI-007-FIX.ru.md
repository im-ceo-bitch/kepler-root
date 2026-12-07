# Root OS Lab 007 — исправление CI 129460822943

Лог: TestFlight завершился до сборки Xcode, при `python3 -m unittest discover -s ci/tests -v`. 31 тест, 2 FAIL. Ошибки: отсутствовали `RootPanel("Рабочие среды")` в `App/SpyderRootApp.swift` и ссылка `OSLab/prepare-ci.sh` в `ci/verify.py`. Предыдущий полный архив содержал старые файлы, но распаковщик сохранял новые тесты и workflows из текущей ветки.

Исправление: восстановлен фактический маршрут в Settings, сохранён CPU toolbar и Exit OS Lab; `ci/verify.py` запускает сборку Qt/Rust на macOS GitHub runner; `project.yml` содержит iOS-only framework; проверка обязательного ARM64 framework и экспортируемого entry point в архиве. macOS, номера сборок, подпись, bundle ID и workflows не изменены. Оригинальный `Engine` не изменён. Identity Protocol остаётся нефинансовым.

Сборка из источника: стандартный TestFlight workflow; локально `QT_IOS_DIR=/path/to/Qt/ios bash OSLab/build-ios.sh`. CI использует Qt 6.10.2, host desktop kit, aqtinstall 3.3.0 и stable Rust (переопределение SPYDER_QT_VERSION, SPYDER_RUST_TOOLCHAIN или QT_IOS_DIR). Условия распространения Qt должны быть соблюдены до публикации. Cargo.lock нового Lab crate пока не сгенерирован: Rust отсутствует в среде проверки. В CI генерируется в игнорируемом файле; для воспроизводимого production-релиза требуется зафиксировать проверенный lockfile и версию toolchain.

Ограничение: полный актуальный snapshot ветки, исходник оригинального `test_oslab_integration.py`, Xcode, Qt SDK и Cargo недоступны. Известные утверждения из лога проверены дополнительными тестами, а неизвестные оригинальные проверки не удалены и не заменены. Сборка framework, runtime и TestFlight не подтверждены. Для новых ошибок использовать полный лог и текущий ZIP репозитория.
