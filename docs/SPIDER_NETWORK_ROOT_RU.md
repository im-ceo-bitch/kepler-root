# Spider Root — Spider Network / MacBook pilot

## Что обновляет этот ZIP

Нативный раздел **Сеть → Spider Network** (также **Ещё → Система → Spider Network**) и совместимую версию существующего Root Node. Отдельное приложение не требуется. iPhone отправляет подписанные административные запросы через существующий подтверждённый управляемый сеанс Root; MacBook запускает процессы. Старый SPD Devnet, его genesis, ключи, Engine и workflows не меняются. Сеть Messenger — отдельный `spider-names-devnet-1`, четыре валидатора на одном Mac, не Mainnet и не распределённый кластер.

Экран показывает фактически наблюдаемое состояние пяти launchd jobs, PID, CPU/RSS основного процесса, load average Mac, локальные ответы и высоты четырёх валидаторов, журнал команд. Ответ RPC не является доказательством финальности. Start/Stop/Restart работают для заранее установленных jobs. Stop отключает автоматический запуск job; Start включает его. KeepAlive перезапускает завершившийся процесс, но не гарантирует восстановление зависших процессов, отдельных дочерних валидаторов или доступность сети. Необработанные stdout/stderr остаются локально (могут содержать чувствительные сведения). Экспорт — только заранее проверенный публичный JSON, без служебного токена или приватных ключей.

## 1. Обновить приложение и существующий Root Node

Загрузить единственный `root-update-spider-network.zip` в корень **kepler-root**, применить штатным ZIP installer, затем собрать iOS-версию привычным workflow. Не отключать сборочные проверки. На Mac получить ту же версию исходников. Если Root Node уже установлен, сначала безопасно остановить существующий signing runtime и сделать проверенную резервную копию согласно `Node/ROOT-SESSIONS.md` и `docs/ON_DEMAND_NETWORK_RU.md`. Установщик откажет при активных процессах; не обходить проверку.

Из корня обновлённого kepler-root на Mac, под существующим пользователем, без sudo:

```sh
bash Node/upgrade-existing-mac.sh
```

Скрипт использует существующий публичный ключ владельца, проводит штатные проверки и сохраняет данные сети. При отсутствии существующего Root Node сначала следовать `Node/ROOT-PAIRING.md` и штатному `Node/install-mac.sh`. Не генерировать новый genesis или новый owner для существующего узла. Не передавать seed phrase установщику. Для работы iPhone требуется действующий защищённый HTTPS-доступ к Root Node и управляемый административный сеанс. Не открывать локальный HTTP-порт Root в интернет.

## 2. Однократно подготовить сеть Messenger

На том же Mac должны находиться обновлённые репозитории **kepler-blockchain** (предыдущий `spider-update.zip`) и **kepler-spider** (Final Completion 02–04 поверх Final Network 01). Использовать Python >=3.11, Rust/Cargo и Xcode/Swift 6. В примере переменные задаются оператором реальными абсолютными путями:

```sh
# BLOCKCHAIN и ROOT_REPO — абсолютные пути к локальным репозиториям.
cd "$BLOCKCHAIN"
python3 -m venv .venv-names
.venv-names/bin/python -m pip install -r gateway/requirements-ci.txt
cargo build --locked --release --bin spider-validator --bin spider-identity-gateway
cd "$ROOT_REPO"
"$BLOCKCHAIN/.venv-names/bin/python" Node/messenger_mac.py names \
  --blockchain "$BLOCKCHAIN" --python "$BLOCKCHAIN/.venv-names/bin/python" --initialize
```

`--initialize` только для НОВОЙ сети, один раз. Команда отказывается перезаписывать существующий names-каталог или launchd label. Не применять её для миграции существующего names genesis; перенос требует отдельной проверки. Данные: `~/Library/Application Support/SpyderRoot/data/messenger-control/names`. Порты 29400–29403, 29410–29413, 29420–29423, 29430 остаются loopback; проверить конфликты до установки. `private/` не публиковать и не коммитить. Публичный `network.json` содержит pins для клиента. После установки names job можно запустить в Spider Root.

## 3. Подготовить остальные процессы

Использовать инструкцию `docs/MESSENGER_NETWORK_INTEGRATION_1_RU.md` из kepler-blockchain для HTTPS, DNS, TLS, Directory и генерации network JSON. Бинарники Relay, Mailbox, Push Gateway находятся в kepler-spider; штатная сборка `deploy/messenger/build-nodes.sh`. Установить каждый сервис локально, проверить его параметры и секреты отдельно, затем зарегистрировать его foreground-команду в Root. Интерфейс iOS не принимает команды оболочки, аргументы, пути, PID или произвольные launchd labels.

Синтаксис локальной регистрации:

```sh
python3 Node/messenger_mac.py agent ingress -- "$NGINX_BINARY" -c "$NGINX_CONFIG" -g 'daemon off;'
```

`NGINX_BINARY` и `NGINX_CONFIG` — абсолютные пути к проверенной отдельной конфигурации Messenger; `nginx -t` должен пройти заранее. На непривилегированном macOS job может потребоваться высокий локальный порт и отдельная настройка внешнего HTTPS. Для `relay`, `mailbox`, `push` аналогично передать соответствующий абсолютный бинарник и его документированные аргументы. Не помещать токены в argv. Использовать приватные конфигурационные файлы. Не управлять существующими сторонними или SPD-процессами через эти labels. Root регистрирует только фиксированные отдельные jobs, не заменяет существующие plist. Автоматического развёртывания DNS, TLS, Relay, Mailbox, Directory или APNs нет.

Для доступа извне домашней сети необходим публично достижимый HTTPS и доступный клиентам транспорт Relay. При CGNAT потребуется отдельно настроить подходящий туннель/маршрутизацию, поддерживающие нужные протоколы. Два адреса одного Mac не являются независимыми узлами. Mac должен быть включён, подключён к интернету и питанию, не спать, с активным сеансом macOS. LaunchAgents работают после входа пользователя; FileVault/перезагрузка требуют входа. Root не меняет настройки сна/питания автоматически.

## 4. Экспорт конфигурации

Сгенерировать конфигурацию в kepler-blockchain штатным `deploy/messenger/build-network-config.py` по реальным проверенным адресам из предыдущего блока. Сверить genesis, validator set hash, все ключи/веса. Файл должен иметь права 0600 и содержать только публичную конфигурацию. Затем из kepler-root:

```sh
chmod 600 "$NETWORK_JSON"
python3 Node/messenger_mac.py approve-config "$NETWORK_JSON" --messenger "$MESSENGER_REPO"
```

Команда повторно сверяет pins с локальным names manifest и запускает реальный штатный Swift preflight Messenger. Она сохраняет проверенный JSON без перезаписи существующего файла. Для изменений endpoints оператор должен отдельно архивировать предыдущую конфигурацию, удалить старый утверждённый файл и повторно проверить новый; не менять genesis. После этого в iPhone: **Spider Network → TestFlight configuration → Получить проверенный JSON → Поделиться JSON**. В GitHub Messenger добавить содержимое в secret `SPYDER_MESSENGER_NETWORK_JSON`. Лицензионная проверка libsignal и другие release gates не отключены. Экспорт не подтверждает физическую доступность адресов или успешную TestFlight сборку.

## 5. Проверки и границы

В Linux выполнены Python unit/integration tests (Node, CI), проверка закреплённых исходников Engine, Swift syntax и typecheck новых Foundation-моделей. Реальный macOS launchd, сборка Xcode, Rust-бинарники, публичный HTTPS и APNs ещё не проверены. На Mac требуется проверить запуск/остановку/перезапуск каждого процесса, отсутствие влияния на SPD, восстановление после сна/отключения, финализацию блоков, сетевой обмен между двумя iPhone. До этих испытаний это пилотный административный интерфейс, не подтверждённая production-инфраструктура.
