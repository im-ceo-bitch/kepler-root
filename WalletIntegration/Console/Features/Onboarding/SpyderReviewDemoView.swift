import SwiftUI

/// Deliberately isolated from production environment objects and transaction signing.
struct SpyderReviewDemoView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var model = SpyderReviewDemoModel()
    @State private var tab = 0
    @State private var amount = ""
    @State private var query = ""
    @State private var draft = ""
    @State private var nickname = "review-demo"
    @State private var notice = ""
    @State private var revealed: UUID?
    @State private var editing: SpyderReviewDemoModel.Entry?
    @State private var showTransfer = false
    @State private var showAuth = false
    @State private var showConnected = false
    private func t(_ ru: String, _ en: String) -> String { sidText(ru, en) }
    var body: some View {
        TabView(selection: $tab) {
            demoPage { wallet }
                .tabItem { Label(t("Кошелёк", "Wallet"), systemImage: "wallet.pass") }.tag(0)
            demoPage { chat }
                .tabItem { Label(t("Чаты", "Chats"), systemImage: "message") }.tag(1)
            demoPage { vault }
                .tabItem { Label("Pass", systemImage: "lock.shield") }.tag(2)
            demoPage { identity }
                .tabItem { Label("Spyder ID", systemImage: "person.crop.circle") }.tag(3)
        }
            .modifier(SpyderNativeTabPolicy())
            .onChange(of: tab) { _, _ in notice = ""; revealed = nil }
            .sheet(item: $editing) { entry in
                SpyderReviewEntryEditor(entry: entry) { value in
                    if model.save(value) { notice = t("Демо-запись сохранена в памяти", "Demo entry saved in memory"); editing = nil }
                }
            }
            .sheet(isPresented: $showTransfer) { transferSheet }
            .sheet(isPresented: $showAuth) { authSheet }
            .sheet(isPresented: $showConnected) { connectedSheet }
        .tint(WalletTheme.ink)
        .onChange(of: phase) { _, next in if next == .background { revealed = nil; editing = nil; draft = ""; amount = ""; showTransfer = false; showAuth = false; showConnected = false } }
        .privacySensitive()
    }
    private func demoPage<Content: View>(@ViewBuilder content: @escaping () -> Content) -> some View {
        NavigationStack {
            VStack(spacing: 0) {
                Label(t("ДЕМО · Без реальных средств и данных", "DEMO · No real funds or data"), systemImage: "testtube.2")
                    .font(.footnote.weight(.semibold)).foregroundStyle(WalletTheme.secondary)
                    .frame(maxWidth: .infinity).padding(12).background(WalletTheme.surface)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        content()
                        if !notice.isEmpty { Text(notice).font(.footnote).foregroundStyle(WalletTheme.secondary) }
                    }.padding(.horizontal, 20).padding(.bottom, 24).frame(maxWidth: 600).frame(maxWidth: .infinity)
                }.scrollDismissesKeyboard(.interactively)
            }
            .background(WalletTheme.canvas)
            .navigationTitle("Spyder Demo").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("Выйти", "Exit")) { dismiss() } } }
        }
    }
    private var wallet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Spyder Wallet").font(.largeTitle.bold())
            WalletCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(t("Демонстрационный баланс", "Sample balance")).font(.subheadline).foregroundStyle(WalletTheme.secondary)
                    Text("\(NSDecimalNumber(decimal: model.balance).stringValue) DEMO").font(.largeTitle.bold()).monospacedDigit()
                    Text(t("Условные единицы, не криптовалюта", "Sample units, not cryptocurrency")).font(.caption).foregroundStyle(WalletTheme.secondary)
                }
            }
            HStack {
                Button { amount = ""; showTransfer = true } label: { Label(t("Отправить", "Send"), systemImage: "arrow.up") }.buttonStyle(SpyderActionButtonStyle())
                Button { model.receiveSample(); notice = t("Начислено 25 DEMO локально", "25 DEMO added locally") } label: { Label(t("Получить", "Receive"), systemImage: "arrow.down") }.buttonStyle(SpyderActionButtonStyle(.secondary))
            }
            Text(t("История", "Activity")).font(.title2.bold())
            if model.events.isEmpty { Text(t("Попробуйте тестовую операцию", "Try a sample transaction")).foregroundStyle(WalletTheme.secondary) }
            ForEach(model.events) { event in
                HStack {
                    Image(systemName: event.amount > 0 ? "arrow.up.right" : "arrow.down.left")
                    VStack(alignment: .leading) { Text(event.amount > 0 ? t("Демо-перевод", "Demo transfer") : t("Демо-пополнение", "Demo receipt")); Text(t("Симуляция · не отправлено в сеть", "Simulation · not broadcast")).font(.caption).foregroundStyle(WalletTheme.secondary) }
                    Spacer(); Text("\(NSDecimalNumber(decimal: -event.amount).stringValue) DEMO").monospacedDigit()
                }.padding(.vertical, 8)
                Divider()
            }
            Text(t("Реальные сети, создание кошелька и фиатный режим доступны в обычном приложении при выполнении их условий. Здесь транзакции только имитируются.", "Live networks, wallet creation and fiat features are available in the normal app subject to their requirements. Transactions here are simulated only.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
        }
    }
    private var identity: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Spyder ID").font(.largeTitle.bold())
            WalletCard {
                HStack(spacing: 18) {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: 88))
                    VStack(alignment: .leading) { Text("Spyder ID").font(.title2.bold()); Text("@" + model.username).foregroundStyle(WalletTheme.secondary) }
                    Spacer(); Image(systemName: "testtube.2")
                }
            }
            TextField(t("Имя пользователя", "Username"), text: $nickname).textInputAutocapitalization(.never).autocorrectionDisabled().padding(14).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 16))
            Button(t("Сохранить локальное имя", "Save local name")) { notice = model.rename(nickname) ? t("Имя обновлено только в демо", "Name updated in demo only") : t("3–32 латинских символа, цифры, _ или -", "Use 3–32 letters, digits, _ or -") }.buttonStyle(SpyderActionButtonStyle())
            Button { showAuth = true } label: { Label("Sign in with Spyder · Preview", systemImage: "faceid") }.buttonStyle(SpyderActionButtonStyle(.secondary))
            Button { showConnected = true } label: { Label("Connected Accounts · Preview", systemImage: "link") }.buttonStyle(SpyderActionButtonStyle(.secondary))
            Text(t("Публичная регистрация имени, сеть хранения и сервер авторизации ещё не развёрнуты.", "Public username registration, storage network and authorization server are not deployed.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
        }
    }
    private var vault: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("spyder pass").font(.largeTitle.bold())
            Text(t("Используйте только вымышленные данные. Записи существуют в памяти до выхода; это не защищённый сейф.", "Use fictional data only. Entries exist in memory until exit; this is not the secure vault.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
            WalletCard { Label(t("Пароли", "Passwords") + " · \(model.entries.count)", systemImage: "key") }
            HStack { Image(systemName: "magnifyingglass"); TextField(t("Найти пароль от Google…", "Find password for Google…"), text: $query).autocorrectionDisabled() }.padding(14).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 16))
            Button { editing = .init(title: "", username: "", password: "") } label: { Label(t("Добавить тестовый аккаунт", "Add sample account"), systemImage: "plus") }.buttonStyle(SpyderActionButtonStyle())
            ForEach(model.search(query)) { entry in
                WalletCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack { Image(systemName: "lock"); Text(entry.title).font(.headline); Spacer(); Button(t("Изменить", "Edit")) { editing = entry }.frame(minHeight: 44) }
                        Divider(); Text(entry.username).font(.subheadline)
                        HStack { Text(revealed == entry.id ? entry.password : "••••••••••••"); Spacer(); Button { revealed = revealed == entry.id ? nil : entry.id } label: { Image(systemName: revealed == entry.id ? "eye.slash" : "eye").frame(width: 44, height: 44) }.accessibilityLabel(t("Показать или скрыть", "Show or hide")) }
                        Button(t("Удалить демо-запись", "Delete demo entry"), role: .destructive) { model.delete(entry.id); revealed = nil }.frame(minHeight: 44)
                    }
                }
            }
        }
    }
    private var chat: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Spyder Chat").font(.largeTitle.bold())
            Button { tab = 2 } label: { Label("spyder pass", systemImage: "lock.fill") }.buttonStyle(SpyderActionButtonStyle(.secondary))
            Text(t("Локальный тестовый диалог", "Local sample conversation")).font(.headline)
            ForEach(model.messages) { message in
                HStack { if message.outgoing { Spacer(minLength: 32) }; Text(message.text).padding(12).foregroundStyle(message.outgoing ? WalletTheme.onInk : WalletTheme.ink).background(message.outgoing ? WalletTheme.ink : WalletTheme.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous)); if !message.outgoing { Spacer(minLength: 32) } }
            }
            HStack { TextField(t("Тестовое сообщение", "Sample message"), text: $draft).textFieldStyle(.roundedBorder); Button { if model.send(draft) { draft = "" } } label: { Image(systemName: "arrow.up.circle.fill").font(.title2).frame(width: 44, height: 44) }.accessibilityLabel(t("Добавить локально", "Add locally")) }
            Text(t("Сообщения не отправляются в сеть. Не вводите личные данные.", "Messages are not sent to the network. Do not enter personal data.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
        }
    }
    private var transferSheet: some View {
        NavigationStack { Form {
            Section(t("Симуляция перевода", "Transfer simulation")) {
                Text(t("Получатель: тестовый контакт", "Recipient: sample contact"))
                TextField("DEMO", text: $amount).keyboardType(.decimalPad)
                Button(t("Подтвердить демо-перевод", "Confirm demo transfer")) { if model.transfer(amount.replacingOccurrences(of: ",", with: ".")) { showTransfer = false; notice = t("Симуляция завершена", "Simulation completed") } else { notice = t("Проверьте сумму и баланс", "Check amount and balance") } }
                if !notice.isEmpty { Text(notice).font(.footnote) }
            }
        }.navigationTitle("DEMO").toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("Отмена", "Cancel")) { showTransfer = false } } } }
    }
    private var authSheet: some View {
        NavigationStack { VStack(spacing: 20) {
            Text("Sign in with Spyder").font(.title.bold()); Image(systemName: "person.crop.circle.fill").font(.system(size: 64)); Text("@" + model.username).font(.title2)
            Label(t("Публичное имя", "Public name"), systemImage: "checkmark.circle"); Label(t("Кошелёк и пароли не передаются", "Wallet and passwords are not shared"), systemImage: "shield")
            Button(t("Подтвердить пример", "Confirm example")) { notice = t("Предпросмотр согласия · без авторизации", "Consent preview · no authentication"); showAuth = false }.buttonStyle(SpyderActionButtonStyle())
            Text(t("Только пример интерфейса. Сервер не подключён.", "UI example only. No server connected.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
        }.padding(24).toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("Закрыть", "Close")) { showAuth = false } } } }
    }
    private var connectedSheet: some View {
        NavigationStack { List { ForEach(["Google", "Apple", "Microsoft"], id: \.self) { name in HStack { Text(name); Spacer(); Text(t("Не подключено", "Not connected")).foregroundStyle(WalletTheme.secondary) } }; Text(t("Интеграции пока недоступны", "Integrations are not available yet")) }.navigationTitle("Connected Accounts").toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("Закрыть", "Close")) { showConnected = false } } } }
    }
}

private struct SpyderReviewEntryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var entry: SpyderReviewDemoModel.Entry
    let onSave: (SpyderReviewDemoModel.Entry) -> Void
    var body: some View {
        NavigationStack { Form {
            Section(sidText("Только вымышленные данные", "Fictional data only")) {
                TextField(sidText("Сервис", "Service"), text: $entry.title)
                TextField(sidText("Логин", "Username"), text: $entry.username).autocorrectionDisabled().textInputAutocapitalization(.never)
                SecureField(sidText("Тестовый пароль", "Sample password"), text: $entry.password)
            }
            Button(sidText("Сохранить в демо", "Save in demo")) { onSave(entry) }.disabled(entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || entry.username.isEmpty || entry.password.isEmpty)
        }.navigationTitle("Demo Vault").toolbar { ToolbarItem(placement: .cancellationAction) { Button(sidText("Отмена", "Cancel")) { dismiss() } } } }
    }
}
