# Spyder Root — iOS Lab integration fix

Обновление для ревизии 467a302ae9bfbfd693169bdd11fb383703c27dba. Установка через существующий root-update*.zip. Сами workflow не изменены, запуск TestFlight только вручную.

- ci/archive.sh вызывает ci/verify.py --prepare-ios, собирает Rust и Qt framework, затем генерирует project-lab.yml. В режиме both macOS target остаётся прежним. Без Lab архив iOS не проходит проверки.
- OSLab/build-ios.sh --framework-only собирает только framework. Проверяются ARM64, install name, отсутствие неупакованных зависимостей и экспорт SpyderLabPresent. После архива проверяется реальная линковка приложения.
- На экране входа и в обзоре Root добавлены независимые входы Spider Connect и Spyder OS Lab. Lab не требует административного ключа Root и не получает RootStore. Используйте отдельные тестовые сид-фразы.
- Фирменные GPU-эффекты разрешены, при уходе в фон Lab закрывается и очищается runtime. Функции оборудования по-прежнему симулируются.
- Bundle ID, версия 2.0, резервирование номеров сборки, существующий экспорт и подпись сохранены. Qt распространять только при наличии подходящей лицензии и соблюдении её условий; для эксперимента по TestFlight необходимо проверить также экспортный комплаенс криптографии.

Проверка на iPhone: запустить ручной workflow «Spyder Root - TestFlight iOS only», установить новый билд, открыть «Spyder OS Lab», проверить Identity onboarding с тестовым ID, Home, Settings, System, Blur, выход/повторный вход, уход в фон и возврат. Не использовать реальные Root/Treasury seed в Lab.

Локальные проверки в Linux не заменяют Xcode Archive, подпись, TestFlight или запуск Qt на физическом iPhone. В данном окружении macOS/Xcode и Qt iOS SDK отсутствуют; сборка framework и тест на устройстве не выполнены.
