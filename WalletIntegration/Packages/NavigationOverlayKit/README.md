# NavigationOverlayKit 0.2.0 — Reference implementation

Независимый Swift Package для полноэкранной навигации поверх существующего экрана. Эталон поведения — предоставленная владельцем 32.198-секундная запись (512×1108, 30 fps). Исходный код написан заново; нет приватных API, сторонних зависимостей, сетевых запросов или ресурсов ChatGPT. Демонстрационные данные условные. Исходное видео не включено в архив.

**Статус:** первая реализация для калибровки, не сертифицированный pixel-perfect релиз. Тесты модели перехода и геометрии выполнены в Swift/Linux (см. Docs/Swift-test.log). UIKit/SwiftUI код не собран и не исполнен в iOS SDK в этой среде. Проверки устройства, жестов, VoiceOver, производительности и визуального совпадения обязательны до внедрения. Цель — 60 FPS на iPhone 11/13 mini, не измеренный результат.

## Запустить демонстрацию

1. Распакуйте архив целиком, не меняя структуру папок.
2. Откройте `Demo/OverlayDemo.xcodeproj` в Xcode (рекомендуется Xcode 26+).
3. Выберите схему OverlayDemo, iPhone Simulator или физический iPhone. На устройстве выберите свою Development Team в Signing & Capabilities.
4. Run. Кнопка меню вверху или свайп от левого края открывают слой. Свайп влево, нажатие на свободную область справа или выбор пункта закрывает. По умолчанию демо показывает макет Business; в настройках можно переключиться на исходный демонстрационный макет. Кнопки поиска и настроек работают локально. В настройках можно менять длительности и визуальные параметры.

## Интеграция в другой проект

В Xcode: File → Add Package Dependencies → Add Local → папка, содержащая Package.swift. Добавьте продукт `NavigationOverlayKit` к целевому приложению. Минимум iOS 17. На iOS 26 с Xcode 26 используется системный Liquid Glass для элементов, на старых версиях — native material.

```swift
import SwiftUI
import NavigationOverlayKit

struct AppRoot: View {
    @State private var menuOpen = false
    var body: some View {
        NavigationOverlay(isPresented: $menuOpen) {
            VStack {
                Button("Меню") { menuOpen = true }
                ScrollView { Text("Ваш основной экран") }
            }
        } menu: {
            ScrollView {
                VStack(alignment: .leading) {
                    OverlaySidebarRow("Главная", systemImage: "house", style: .primary) { menuOpen = false }
                    // Ваши пункты, проекты, разделы
                }.padding(24)
            }
        } closedControls: {
            EmptyView() // Или ваша нижняя навигация
        } openControls: {
            HStack {
                Button("Создать") { menuOpen = false }
                    .padding(14).overlayGlassCapsule()
                Spacer()
            }.padding(.horizontal, 24)
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
    }
}
```

Монтируйте `NavigationOverlay` на корневом уровне один раз, а не внутри `.sheet`, ячейки списка или каждого экрана. Передавайте содержимое, пункты меню и обе панели как отдельные View. Основная логика навигации, данные и авторизация остаются в приложении. Не задавайте `.id(isPresented)` или условную замену корня. Оставляйте нижний отступ в скроллах для плавающих кнопок. Если системный Back Swipe или горизонтальные карусели конфликтуют, отключите открытие от края через `edgeSwipeEnabled = false`. Используйте `.overlayGlassCapsule()` только на подходящих контролах, не на всём меню.

## Архитектура

- `Motion.swift`: общая прогресс-модель, независимые фазовые функции, пороги жестов, ограничение диапазона и затухание.
- `NavigationOverlay.swift`: SwiftUI слои; UIKit CADisplayLink для покадрового продвижения и остановки при покое; SwiftUI drag gesture; сохранение идентичности content/menu.
- `Demo`: автономный Xcode-проект, настройки калибровки.
- `Tests`: независимые тесты математики.
- `Docs/Reference-and-QA.md`: эталон и процедура проверки.

Параметры `.reference`: открытие 0.34 с, закрытие 0.30 с, размытие фона 25 pt, меню 9 pt, смещение меню 52 pt, расстояние свайпа 260 pt, зона начала 22 pt. Это стартовые инженерные настройки, а не извлечённые из оригинального приложения константы. Haptics по умолчанию выключен: запись не позволяет подтвердить его наличие. При Reduce Motion перемещение и размытие убираются; Reduce Transparency заменяет фон непрозрачным системным цветом при полном открытии.

На Mac: `swift test` проверяет модель перехода; для проверки самого приложения используйте `xcodebuild -project Demo/OverlayDemo.xcodeproj -scheme OverlayDemo -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build` (нужен Xcode и установленный SDK).

## 0.2.0: левосторонняя компоновка

- По умолчанию меню занимает 74% доступной ширины (до 420 pt); свободная зона справа не менее 76 pt на обычных iPhone. Фон по-прежнему размыт по всей ширине. В RTL используется противоположная сторона.
- `tapOutsideToDismiss` включает невидимую кнопку закрытия справа, под плавающими контролами; действия основного экрана блокируются до окончания перехода. Не накладывайте на правую область полноэкранный прозрачный Button или `contentShape` в `openControls`.
- `OverlaySidebarRow` (`.primary`: 23 pt semibold, высота от 54 pt; `.secondary`: 17 pt, высота от 46 pt) и `OverlaySidebarHeading` (17 pt medium) задают общий стиль без заливки и chevron. Текст масштабируется для Dynamic Type. Состав и маршрутизация принадлежат приложению.
- `menuWidthFraction`, `menuMaximumWidth`, `minimumDismissWidth` настраивают ширину. Отступ 27 pt и верхний отступ 28 pt используются в демо как начальные значения.
- В 0.1.0 меню было полноширинным, поэтому при замене пакета нужно также заменить старое содержимое меню Business, убрать заголовок «Быстрый доступ», сплошную CTA и кнопку «Закрыть». Подробный пример: `Docs/Business-integration.md`.
- Математика перехода, длительности, blur, слои, API и механика свайпа 0.1.0 сохранены. Реальная сборка Business и UI-тесты не выполнялись: исходники Business не входят в архив.
