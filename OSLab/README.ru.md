# Lab 007 — CI hotfix

Актуальная сборка: [IDENTITY-LAB-007.ru.md](IDENTITY-LAB-007.ru.md), [CI-007-FIX.ru.md](CI-007-FIX.ru.md). iOS target теперь включает Lab в `project.yml`, а не только в экспериментальной спецификации. Вход через Настройки → Рабочие среды и CPU в toolbar. macOS target остаётся без Qt. Ниже историческая документация; утверждения об отключённой интеграции больше не актуальны.

# ВАЖНО: Lab 002 Identity candidate

Актуальные изменения, ограничения и сборка: [IDENTITY-LAB-002.ru.md](IDENTITY-LAB-002.ru.md). Нижеследующее — историческое описание Lab 001; отсутствие сетевых запросов относится к предыдущей версии, обычный Root по-прежнему не изменён.

# Spyder OS Lab 001 — REVIEW ONLY

Источник: `spyder-os-main 9.zip`, фактическое дерево stage из `integration/foundation-029/release.py` (024–028). `upstream/experience` — неизменённая копия всех 45 файлов staged Experience; `upstream-sha256.json` проверяет их байты. `shared/experience` — будущий общий UI: четыре изменённых файла (HomeScreen, FoundationMain, FoundationPanel, LockSurface), два новых компонента (DynamicDock, SpyderWallpaper). Остальные ресурсы, дизайн-токены, QML, JS-физика, Settings/System — без изменений. Linux-адаптер не изменялся и OS ZIP не перепаковывался.

## Сценарии
- В экспериментальной iOS-сборке, после обычного входа Root, иконка CPU в toolbar открывает Lab. Внешняя полоса Exit OS Lab остаётся доступной даже при симуляции выключенного экрана. Возвращает в прежний Root; обычная защита Root при уходе в фон остаётся. В оригинальном проекте Spider Connect доступен на macOS, не на iOS; его исходники не изменены. Lab не получает RootStore, ключи, сетевые команды, доступ к файлам прошивки.
- Нижний Dock: 112 логических единиц фиксированной высоты, Qt SwipeView с тремя страницами (System, Power & thermal, Connectivity). Обычная навигационная полоска независима. Dock расположен на Home. Цифры и переключатели намеренно симулированы, без вмешательства в iOS или блокчейн. Нет изменений в реальных настройках iPhone.
- Верхняя панель по свайпу вниз; боковое меню по свайпу от левого края на Home или кнопке Menu; стандартные приложения Settings, System, Recent. Control: Wi-Fi, Bluetooth, Sound, громкость, яркость, тема, смена обоев. Две статические композиции адаптируются к Light/Dark. Lock Preview и двойное касание свободного фона Home/Lock для имитации сна, двойное касание чёрной области — возврат на Lock. Это не физическое выключение дисплея и не аутентификация.
- Native host: C++/Qt, Objective-C++ для UIKit. Swift — только вызов существующей оболочки. Rust-ядро/драйверы Linux не переносятся и не переписываются; симуляция реализована C++ в контракте monitor/deviceApi. Qt Virtual Keyboard заменён в генерируемой платформенной копии, штатный ввод iOS требует проверки. Эффекты/плавность и совпадение пикселей ещё не измерены. Живые обои, параллакс, редактор экрана блокировки, реальные безопасные системные состояния не добавлялись.

## Сборка кандидата iOS
Нужны macOS/Xcode, CMake, XcodeGen и установленный Qt 6 iOS kit с Qt Quick, Controls, Effects; проверить лицензию/условия распространения Qt до TestFlight. Qt 6.8+ предпочтительно, точная версия и совместимость с Xcode не проверены. Никаких загрузок SDK и ключей в архиве.

```sh
export QT_IOS_DIR=/path/to/Qt/6.x/ios
bash OSLab/build-ios.sh
```

Скрипт собирает ARM64 framework, проверяет архитектуру, генерирует отдельную спецификацию `project-lab.yml` и делает unsigned Debug build iOS. После успешной сборки открыть SpyderRoot.xcodeproj в Xcode, выбрать реальный iPhone и действующую команду подписи. Подпись и отправка TestFlight требуют отдельной приёмки; стандартный `project.yml`, bundle ID `com.spyder.root`, marketing version 2.0, release workflow и macOS targets не изменены. Штатный `xcodegen generate` восстанавливает обычный проект без Lab. Не загружать этот REVIEW архив как root-update: авто-unpacker не предназначен для эксперимента, а исходный ZIP содержит symlink в тестовом harness. Внести изменения в отдельную ветку, обычный CI не включает Lab.

Для Linux/macOS с установленным Qt Desktop SDK (не обязательно iOS) возможна отдельная проверка общего QML:
```sh
cmake -S OSLab -B OSLab/build-desktop -DCMAKE_PREFIX_PATH=/path/to/Qt/desktop
cmake --build OSLab/build-desktop
# запустить бинарник SpyderLabPreview из build-desktop
```

## Приёмка (pending)
1. Собрать Qt framework, проверить статические QML plugins, запуск UIKit/Qt на iOS и правильное встраивание окна. Проверить 20 входов/выходов, фон/возврат, отсутствие падений, безопасный Root lock. Проверить iPad, размеры iPhone 11 и 13 mini, ввод, safe areas, системные жесты, QML runtime warnings, Memory/Metal.
2. Пройти Settings/System, боковое меню, Control, переключение Light/Dark и обоев. Свайпать Dock при изменяющихся данных, проверить высоту и 20 double-tap циклов.
3. После приёмки перенести shared-изменения в соответствующие upstream-слои OS, адаптировать реальные системные API, пересчитать 029 inventory, собрать ARM64 RootFS и измерить на S9. Не копировать сгенерированную iOS-клавиатурную замену в Linux.
4. До TestFlight выполнить полный архив, подписать embedded framework, проверить загрузку Qt и зависимостей, затем включить экспериментальный путь в отдельном CI. Не менять production workflow вслепую.

## Выполненная проверка
- `python OSLab/verify.py`: PASS (45 файлов, четыре модификации и два новых компонента).
- `python ci/verify.py`: PASS (102 pinned blockchain files, plist, assets, target configuration).
- `python -m unittest discover -s ci/tests -q`: 28 PASS.
- `bash -n OSLab/build-ios.sh`: PASS.
- ConnectTools install/SPU tests не прошли setup: отсутствует macOS-бинарник `spu-crypto` (21+12 cases). Их исходники не изменены.
- Компиляция C++/QML, Xcode, линковка Qt, установка iOS, работа на S9 — НЕ выполнены. Это исходный кандидат, не рабочий релиз.
