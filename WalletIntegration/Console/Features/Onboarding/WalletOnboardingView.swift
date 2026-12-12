import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WalletCore
import SpyderCore
import LocalAuthentication

private enum SetupStep { case start, backup, verify, importWallet, keychain, qr, complete }

struct WalletOnboardingView: View {
    @EnvironmentObject private var access: WalletAccess
    @Environment(\.dismiss) private var dismiss
    private let isAddingAccount: Bool
    private let onComplete: (() -> Void)?

    init(isAddingAccount: Bool = false, onComplete: (() -> Void)? = nil) {
        self.isAddingAccount = isAddingAccount
        self.onComplete = onComplete
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var step: SetupStep = .start
    @State private var identityImport = false
    @State private var identityEligible = false
    @State private var identityConnected = false
    @State private var identityBusy = false
    @State private var identityStatus = ""
    @State private var identityJob: Task<Void, Never>?
    @State private var identityContext: LAContext?
    @State private var showRecoveryOptions = false
    @State private var phrase = ""
    @State private var recovery = RecoveryInputModel()
    @State private var importIssue: String?
    @State private var showImportedWords = false
    @State private var challenge: RecoveryChallenge?
    @State private var walletName = ""
    @State private var cloudAttempt = UUID()
    @State private var answers = ["", "", ""]
    @State private var confirmOffline = false
    @State private var reveal = false
    @State private var hasShownPhrase = false
    @State private var testPhraseOnly = false
    @State private var showCopyWarning = false
    @State private var cloudBusy = false
    @State private var cloudFailure: String?

    @FocusState private var focusedImport: Int?

    private var words: [String] { phrase.split(separator: " ").map(String.init) }
    private var isVerified: Bool { challenge?.verifies(answers, words: words) == true }
    private var isValidImport: Bool {
        guard let phrase = recovery.completePhrase else { return false }
        return (!identityImport || recovery.count == 24) && (try? WalletVault.canonicalPhrase(phrase)) != nil
    }
    private var suggestions: [String] {
        guard let index = focusedImport, recovery.fields.indices.contains(index) else { return [] }
        let prefix = recovery.fields[index]
        guard !prefix.isEmpty else { return [] }
        return Array(Mnemonic.suggest(prefix: prefix).split(separator: " ").map(String.init).prefix(5))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if step != .start && step != .complete && !cloudBusy {
                    SpyderNavigationButton(symbol: "chevron.left", label: "Назад") { goBack() }
                } else if step == .start && isAddingAccount {
                    SpyderNavigationButton(symbol: "xmark", label: "Закрыть") { dismiss() }
                }
                Text(verbatim: "Spyder Wallet")
                    .font(.headline)
                Spacer()
                switch step {
                case .backup: stepLabel("01 / 02")
                case .verify: stepLabel("02 / 02")
                default: EmptyView()
                }
            }
            .foregroundStyle(WalletTheme.ink)
            .frame(minHeight: 48)
            .padding(.horizontal, WalletTheme.pageInset)
            Divider()

            GeometryReader { viewport in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        switch step {
                        case .start: welcome
                        case .backup: backup
                        case .verify: verification
                        case .importWallet: importFlow
                        case .keychain: keychainRecovery
                        case .qr: WalletQRReceiveView(onRecovered: { _ in finishLocalSetup() })
                        case .complete: completion
                        }
                    }
                    .frame(minHeight: step == .start ? max(0, viewport.size.height - 48) : nil, alignment: .top)
                    .frame(maxWidth: 540)
                    .padding(.horizontal, WalletTheme.pageInset)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .top)
                }
                .scrollDismissesKeyboard(.interactively)
                .id(step)
            }
        }
        .background(WalletTheme.canvas.ignoresSafeArea())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.27), value: step)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                access.cancelStoredRecovery()
                identityJob?.cancel(); identityContext?.invalidate(); identityJob = nil; identityBusy = false
                reveal = false; focusedImport = nil; showCopyWarning = false; showImportedWords = false
                if step == .backup || step == .verify { answers = ["", "", ""]; step = .backup }
                if step == .importWallet { recovery.reset(count: recovery.count); importIssue = nil; testPhraseOnly = false }
                if step == .keychain { testPhraseOnly = false }
                if step == .start { showRecoveryOptions = false }
                if cloudBusy { cloudAttempt = UUID(); cloudBusy = false }
            }
        }
        .onAppear {
            if !isAddingAccount, access.finishingSetup, access.unlocked, step == .start {
                finishLocalSetup()
            }
        }
        .onDisappear { identityJob?.cancel(); identityContext?.invalidate(); access.cancelStoredRecovery() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, step == .complete, identityEligible, !identityConnected, identityStatus.isEmpty { connectIdentity() }
        }
        .alert("Безопасность кошелька", isPresented: Binding(
            get: { access.errorMessage != nil },
            set: { if !$0 { access.errorMessage = nil } }
        )) {
            Button("Понятно", role: .cancel) { access.errorMessage = nil }
        } message: { Text(access.errorMessage ?? "") }
        .confirmationDialog("Копирование секретной фразы", isPresented: $showCopyWarning, titleVisibility: .visible) {
            Button("Скопировать на 45 секунд") {
                UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: phrase]], options: [
                    .expirationDate: Date().addingTimeInterval(45), .localOnly: true
                ])
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            }
        } message: {
            Text("Другие приложения могут прочитать буфер обмена. Предпочтительнее записать слова офлайн.")
        }
        .alert("iCloud Keychain", isPresented: Binding(get: { cloudFailure != nil }, set: { if !$0 { cloudFailure = nil } })) {
            Button("Понятно", role: .cancel) { cloudFailure = nil }
        } message: { Text(cloudFailure ?? "") }
        .overlay {
            if scenePhase != .active && (step == .backup || step == .verify || step == .importWallet || step == .keychain || step == .qr) {
                WalletTheme.canvas.ignoresSafeArea()
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 20)
            Image("SpyderLaunchLogo")
                .renderingMode(.template).resizable().scaledToFit().frame(width: 82, height: 82)
                .foregroundStyle(WalletTheme.contrast)
                .frame(width: 112, height: 112)
                .background(WalletTheme.accent, in: RoundedRectangle(cornerRadius: 30))
                .accessibilityHidden(true)
            Text(verbatim: "spyder.").font(.largeTitle.weight(.semibold))
            Text("Всё твоё. Только твоё.").font(.title2.weight(.semibold))
                .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            Text(isAddingAccount ? "Создай отдельный кошелёк или восстанови существующий. Ключи других кошельков останутся на устройстве." : "Криптовалютный кошелёк с самостоятельным хранением ключей. Административный ключ Root не используется.")
                .font(.body).foregroundStyle(WalletTheme.secondary).multilineTextAlignment(.center)
            Spacer(minLength: 24)
            Button("Создать новый кошелёк") { create() }.buttonStyle(SpyderActionButtonStyle())
            Button("Импорт кошелька · 12 или 24 слова") { identityImport = false; recovery.reset(count: 12); step = .importWallet }
                .buttonStyle(SpyderActionButtonStyle(.secondary))
            DisclosureGroup(isExpanded: $showRecoveryOptions) {
                VStack(spacing: 8) {
                    Button("Восстановить из Keychain") { access.refreshRecoveryOptions(); step = .keychain }
                        .buttonStyle(SpyderActionButtonStyle(.secondary))
                    Button("Восстановить по QR-коду") { step = .qr }
                        .buttonStyle(SpyderActionButtonStyle(.secondary))
                }.padding(.top, 8)
            } label: {
                Text("Другие способы восстановления").font(.subheadline.weight(.medium))
                    .frame(minHeight: 44, alignment: .leading)
            }
            .tint(WalletTheme.ink)
            .padding(.horizontal, 12)
            .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
            Label("Предрелизная версия. Не переводите реальные средства до аудита безопасности.", systemImage: "exclamationmark.shield")
                .font(.footnote).foregroundStyle(WalletTheme.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Label("Ключи хранятся на устройстве", systemImage: "lock")
                .font(.footnote).foregroundStyle(WalletTheme.secondary)
        }.foregroundStyle(WalletTheme.ink).frame(maxWidth: .infinity)
    }

    private var keychainRecovery: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Восстановление из Keychain", subtitle: "Выбери сохранённый ключ. Вход выполнится только после Face ID или кода iPhone.")
            if access.recoverableWalletIDs.isEmpty {
                Text("Локальные ключи не найдены. Используй фразу восстановления или iCloud Keychain.")
                    .foregroundStyle(WalletTheme.secondary)
            }
            ForEach(Array(access.recoverableWalletIDs.enumerated()), id: \.element) { index, id in
                Button {
                    Task { @MainActor in
                        if await access.restoreStoredAccount(id), step == .keychain { finishLocalSetup() }
                    }
                } label: {
                    Label(id == WalletVault.legacyID ? "Основной кошелёк" : "Сохранённый кошелёк \(index + 1) · \(id.prefix(6))", systemImage: "key.horizontal")
                }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(access.recoveringStoredWallet || cloudBusy)
            }
            if access.recoveringStoredWallet { ProgressView() }
            Button("Обновить список") { access.refreshRecoveryOptions() }
                .buttonStyle(SpyderActionButtonStyle(.tertiary)).disabled(access.recoveringStoredWallet || cloudBusy)
            Text("Предрелизная версия не прошла аудит безопасности. Не вводите фразу от кошелька с реальными средствами.")
                .font(.footnote.weight(.semibold))
            Button { testPhraseOnly.toggle() } label: {
                Label("Подтверждаю: не использую фразу с реальными средствами", systemImage: testPhraseOnly ? "checkmark.square.fill" : "square")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }.buttonStyle(.plain).disabled(cloudBusy || access.recoveringStoredWallet)
                .accessibilityValue(testPhraseOnly ? "Подтверждено" : "Не подтверждено")
            Button("Восстановить из iCloud Keychain") { restoreFromICloud() }
                .buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(!testPhraseOnly || cloudBusy || access.recoveringStoredWallet)
        }.foregroundStyle(WalletTheme.ink)
    }

    private var backup: some View {
        VStack(alignment: .leading, spacing: 19) {
            heading("Фраза восстановления", subtitle: isAddingAccount ? "Запиши слова на бумаге в правильном порядке. Они нужны для восстановления кошелька." : "Запиши слова на бумаге в правильном порядке. Они нужны для восстановления Spyder ID и основного кошелька.")
            Label("24 слова · Spyder ID", systemImage: "key.horizontal").font(.subheadline)
            ProgressView(value: 0.5).tint(WalletTheme.accent)
            WalletCard {
                VStack(spacing: 14) {
                    HStack {
                        Label("Фраза восстановления", systemImage: "key.horizontal")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Image(systemName: reveal ? "eye" : "eye.slash")
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(WalletTheme.ink)
                    if reveal {
                        wordGrid(words)
                            .transition(.opacity)
                            .privacySensitive()
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "eye.slash.fill")
                                .font(.system(size: 28))
                            Text("Слова скрыты")
                                .font(.system(size: 14))
                        }
                        .foregroundStyle(WalletTheme.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 180)
                    }
                    Button(reveal ? "Скрыть слова" : "Показать слова") {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { reveal.toggle(); if reveal { hasShownPhrase = true } }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(WalletTheme.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            if reveal {
                Button { showCopyWarning = true } label: {
                    Label("Копировать слова (45 секунд)", systemImage: "doc.on.doc")
                        .font(.system(size: 14, weight: .medium))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            Label("Никому не отправляй фразу. Скриншоты и обычные заметки не защищают твои средства.", systemImage: "exclamationmark.shield")
                .font(.footnote)
                .foregroundStyle(WalletTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button { confirmOffline.toggle() } label: {
                HStack(spacing: 12) {
                    Image(systemName: confirmOffline ? "checkmark.square.fill" : "square")
                        .font(.title3)
                    Text("Я сохранил фразу восстановления")
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(WalletTheme.ink)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!hasShownPhrase)
            .accessibilityLabel("Я сохранил фразу восстановления")
            .accessibilityValue(confirmOffline ? "Подтверждено" : "Не подтверждено")
            .accessibilityHint("Нужно подтвердить, чтобы перейти к проверке трёх слов")
            Button { reveal = false; answers = ["", "", ""]; step = .verify } label: {
                Text("Продолжить").spyderPrimaryButton()
            }
            .disabled(!confirmOffline)
            .opacity(confirmOffline ? 1 : 0.45)
            .buttonStyle(.plain)
        }
    }

    private var verification: some View {
        VStack(alignment: .leading, spacing: 22) {
            ProgressView(value: 1.0).tint(WalletTheme.accent)
            heading("Проверим твою фразу", subtitle: "Выбери три правильных слова. Вводить всю фразу заново не нужно.")
            if let challenge {
                ForEach(challenge.positions.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Слово №\(challenge.positions[index] + 1)").font(.headline)
                        HStack(spacing: 8) {
                            ForEach(challenge.choices[index], id: \.self) { choice in
                                Button { answers[index] = choice } label: {
                                    Text(choice).font(.subheadline.weight(.medium))
                                        .foregroundStyle(answers[index] == choice ? WalletTheme.contrast : WalletTheme.ink)
                                        .frame(maxWidth: .infinity, minHeight: 48)
                                        .background(answers[index] == choice ? WalletTheme.accent : WalletTheme.surface,
                                                    in: RoundedRectangle(cornerRadius: 12))
                                }.buttonStyle(.plain)
                                    .accessibilityAddTraits(answers[index] == choice ? .isSelected : [])
                            }
                        }
                    }
                }
            }
            if answers.allSatisfy({ !$0.isEmpty }) {
                Label(isVerified ? "Фраза подтверждена" : "Проверь выбранные слова",
                      systemImage: isVerified ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(isVerified ? Color.green : WalletTheme.secondary).font(.subheadline)
            }
            Button {
                guard isVerified else { return }
                if access.savePhrase(phrase) { finishLocalSetup() }
            } label: { Text("Создать кошелёк") }
                .buttonStyle(SpyderActionButtonStyle()).disabled(!isVerified)
        }.foregroundStyle(WalletTheme.ink).privacySensitive()
    }

    private var importFlow: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading(identityImport ? "Восстановить Spyder ID" : "Импорт кошелька", subtitle: "Вставь всю фразу или введи слова вручную. Вставленный текст автоматически распределится по полям.")
            if !identityImport {
            Picker("Длина фразы", selection: Binding(get: { recovery.count }, set: { value in
                recovery.reset(count: value); importIssue = nil; focusedImport = nil; showImportedWords = false
            })) {
                Text("12 слов").tag(12); Text("24 слова").tag(24)
            }.pickerStyle(.segmented)
            } else { Label("24 слова · Spyder ID", systemImage: "key.horizontal").font(.subheadline) }
            if recovery.count == 12 { Text("12 слов — импорт старого кошелька, не новый Spyder ID.").font(.footnote).foregroundStyle(WalletTheme.secondary) }
            ProgressView(value: Double(recovery.filled), total: Double(recovery.count))
                .tint(WalletTheme.accent)
                .accessibilityLabel("Заполнение фразы восстановления")
                .accessibilityValue("\(recovery.filled) из \(recovery.count)")
            Button {
                // Explicit user action: never read the pasteboard on view appearance.
                if let text = UIPasteboard.general.string { pastePhrase(text) }
            } label: { Label("Вставить из буфера обмена", systemImage: "doc.on.clipboard") }
                .buttonStyle(SpyderActionButtonStyle(.secondary))
            if showImportedWords {
                wordGrid(recovery.fields.map { $0.isEmpty ? "—" : $0 }).privacySensitive()
            } else {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(recovery.fields.indices, id: \.self) { index in
                    HStack(spacing: 6) {
                        Text("\(index + 1).").font(.caption.monospacedDigit()).foregroundStyle(WalletTheme.secondary)
                        SecureField("", text: Binding(get: {
                            recovery.fields.indices.contains(index) ? recovery.fields[index] : ""
                        }, set: { value in updateWord(value, at: index) }))
                            .font(.subheadline.weight(.medium))
                            .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                            .keyboardType(.asciiCapable).textContentType(nil)
                            .submitLabel(index == recovery.count - 1 ? .done : .next)
                            .focused($focusedImport, equals: index)
                            .onSubmit { advance(after: index) }
                            .accessibilityLabel("Слово №\(index + 1)")
                            .privacySensitive()
                    }.padding(.horizontal, 10).frame(minHeight: 46)
                        .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            }
            Button {
                focusedImport = nil; showImportedWords.toggle()
            } label: { Label(showImportedWords ? "Скрыть слова и редактировать" : "Показать введённые слова", systemImage: showImportedWords ? "eye.slash" : "eye") }
                .buttonStyle(SpyderActionButtonStyle(.tertiary))
            if !showImportedWords, !suggestions.isEmpty, let index = focusedImport {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions, id: \.self) { word in
                            Button(word) { _ = recovery.edit(word, at: index); importIssue = nil; advance(after: index) }
                                .font(.subheadline.weight(.medium)).padding(.horizontal, 12).frame(minHeight: 44)
                                .background(WalletTheme.surface, in: Capsule())
                        }
                    }
                }.privacySensitive()
            }
            HStack {
                Text("Заполнено \(recovery.filled) из \(recovery.count)").font(.caption).foregroundStyle(WalletTheme.secondary)
                Spacer()
                Button("Очистить") { recovery.reset(count: recovery.count); importIssue = nil; focusedImport = nil; showImportedWords = false }
                    .font(.subheadline).foregroundStyle(WalletTheme.accentText).frame(minHeight: 44)
            }
            if let importIssue { Label(importIssue, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red) }
            else if recovery.completePhrase != nil {
                Label(isValidImport ? "Фраза действительна" : "Проверь слова и их порядок",
                      systemImage: isValidImport ? "checkmark.circle" : "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(isValidImport ? Color.green : Color.red)
            }
            Label("Дополнительная парольная фраза BIP-39 пока не поддерживается.", systemImage: "info.circle")
                .font(.footnote).foregroundStyle(WalletTheme.secondary)
            Text("Предрелизная версия не прошла аудит безопасности. Не вводите фразу от кошелька с реальными средствами.")
                .font(.footnote.weight(.semibold))
            Button { testPhraseOnly.toggle() } label: {
                HStack(spacing: 12) {
                    Image(systemName: testPhraseOnly ? "checkmark.square.fill" : "square").font(.title3)
                    Text("Подтверждаю: не использую фразу с реальными средствами").font(.subheadline)
                    Spacer(minLength: 0)
                }.frame(minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(cloudBusy).accessibilityValue(testPhraseOnly ? "Подтверждено" : "Не подтверждено")
            Button {
                guard testPhraseOnly, let phrase = recovery.completePhrase, isValidImport else { return }
                focusedImport = nil
                if access.savePhrase(phrase) { finishLocalSetup() }
            } label: { Text("Восстановить") }
                .buttonStyle(SpyderActionButtonStyle()).disabled(!testPhraseOnly || !isValidImport || cloudBusy)
            if !identityImport {
            Button { restoreFromICloud() } label: {
                Label(cloudBusy ? "Проверяем iCloud Keychain…" : "Восстановить из iCloud Keychain", systemImage: "icloud.and.arrow.down")
            }.buttonStyle(SpyderActionButtonStyle(.tertiary)).disabled(cloudBusy || !testPhraseOnly)
            Text("Для iCloud требуется тот же Apple Account и включённый iCloud Keychain.")
                .font(.footnote).foregroundStyle(WalletTheme.secondary)
            }
        }.foregroundStyle(WalletTheme.ink).privacySensitive()
    }

    private func pastePhrase(_ text: String) {
        if identityImport && RecoveryInputModel.tokens(text).count != 24 {
            importIssue = "Для Spyder ID нужны все 24 слова."; return
        }
        guard recovery.paste(text) else {
            importIssue = sidText("Нужно ровно 12 или 24 английских слова без номеров.", "Enter exactly 12 or 24 English words without numbering.")
            return
        }
        focusedImport = nil; importIssue = nil
    }

    private func updateWord(_ value: String, at index: Int) {
        if RecoveryInputModel.tokens(value).count > 1 { pastePhrase(value); return }
        guard recovery.edit(value, at: index) else {
            importIssue = sidText("Используй английские буквы.", "Use English letters."); return
        }
        importIssue = nil
        if value.last?.isWhitespace == true && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { advance(after: index) }
    }

    private func advance(after index: Int) {
        focusedImport = index + 1 < recovery.count ? index + 1 : nil
    }

    private func finishLocalSetup() {
        identityEligible = false
        identityStatus = ""; identityConnected = false
        phrase = ""; challenge = nil; answers = ["", "", ""]
        recovery.reset(); focusedImport = nil; showImportedWords = false; walletName = access.activeAccountName
        step = .complete
        if identityEligible { connectIdentity() }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private var completion: some View {
        VStack(alignment: .center, spacing: 20) {
            Image(systemName: "checkmark").font(.largeTitle.weight(.semibold))
                .foregroundStyle(WalletTheme.contrast).frame(width: 84, height: 84)
                .background(WalletTheme.accent, in: Circle())
            Text(LocalizedStringKey(identityEligible ? (identityConnected ? "Spyder ID создан локально" : "Настройка Spyder ID") : "Кошелёк готов")).font(.largeTitle.weight(.semibold)).foregroundStyle(WalletTheme.ink)
            Text(LocalizedStringKey(identityEligible ? (identityConnected ? "Локальная настройка завершена. Регистрация в сети и публичное имя пока не подтверждены." : "Кошелёк сохранён. Завершаем защищённую локальную настройку.") : "Твой кошелёк готов к использованию."))
                .font(.body).foregroundStyle(WalletTheme.secondary).multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 8) {
                Text("Название кошелька").font(.subheadline.weight(.medium))
                TextField("Основной кошелёк", text: $walletName)
                    .padding(14).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            }
            if !isAddingAccount {
                WalletCard {
                    Toggle(isOn: Binding(get: { access.appLockEnabled }, set: { access.setAppLockEnabled($0) })) {
                        Label("Блокировка приложения", systemImage: "faceid").font(.headline)
                    }.tint(WalletTheme.accent)
                }
                Text("Необязательно. Настройку можно изменить позже. Секретные ключи остаются защищены.")
                    .font(.footnote).foregroundStyle(WalletTheme.secondary)
            }
            if identityEligible {
                WalletCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Spyder ID").font(.headline)
                        Text(LocalizedStringKey(identityConnected ? "Spyder ID и личное хранилище Spider Pass настроены на этом устройстве." : "Подтверди локальную настройку кодом устройства или Face ID.")).font(.footnote)
                        Label("Регистрация в сети не подтверждена", systemImage: "clock")
                            .font(.footnote).foregroundStyle(WalletTheme.secondary)
                        if identityBusy { ProgressView() }
                        else if !identityConnected {
                            Button("Повторить настройку") { connectIdentity() }.buttonStyle(SpyderActionButtonStyle(.secondary))
                        }
                        if !identityStatus.isEmpty { Text(identityStatus).font(.footnote) }
                    }
                }
            }
            Text("Резервное копирование в iCloud Keychain доступно в настройках безопасности.")
                .font(.footnote).foregroundStyle(WalletTheme.secondary)
            Button("Открыть Spyder Wallet") {
                guard access.unlocked else { return }
                access.renameActive(walletName)
                access.finishSetup()
                onComplete?()
            }.buttonStyle(SpyderActionButtonStyle()).disabled(identityBusy || !access.unlocked)

        }.frame(maxWidth: .infinity).padding(.vertical, 24).foregroundStyle(WalletTheme.ink)
    }

    private func connectIdentity() {
        guard identityEligible, !identityBusy, access.unlocked else { return }
        let accounts = access.accounts.map(\.id)
        let context = LAContext()
        identityContext = context
        identityBusy = true; identityStatus = ""
        identityJob = Task { @MainActor in
            defer { context.invalidate(); if !Task.isCancelled { identityBusy = false; identityContext = nil } }
            do {
                _ = try await SpyderPersonalSetup.shared.prepare(accounts: accounts, context: context)
                guard !Task.isCancelled, access.unlocked, access.accounts.map(\.id) == accounts else { return }
                access.refreshIdentityBinding()
                identityConnected = true
            } catch {
                if !Task.isCancelled { identityStatus = error.localizedDescription }
            }
        }
    }

    @ViewBuilder private func heading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(LocalizedStringKey(title)).font(.largeTitle.bold()).foregroundStyle(WalletTheme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(LocalizedStringKey(subtitle)).font(.body).foregroundStyle(WalletTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stepLabel(_ text: String) -> some View {
        Text(text).font(.caption.monospacedDigit())
            .tracking(1).foregroundStyle(WalletTheme.secondary)
    }

    private func wordGrid(_ words: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))], spacing: 9) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                HStack(spacing: 8) {
                    Text(String(format: "%02d", index + 1))
                        .font(.system(.footnote, design: .monospaced, weight: .medium))
                        .foregroundStyle(WalletTheme.secondary)
                    Text(word)
                        .font(.subheadline.weight(.medium))
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(WalletTheme.ink)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11).padding(.vertical, 12)
                .background(WalletTheme.canvas, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func restoreFromICloud() {
        guard !cloudBusy, testPhraseOnly else { return }
        cloudBusy = true
        let attempt = UUID(); cloudAttempt = attempt
        Task.detached(priority: .userInitiated) {
            do {
                let recovered = try WalletICloudRecovery.restore()
                await MainActor.run {
                    guard cloudAttempt == attempt else { return }
                    cloudBusy = false
                    guard (step == .importWallet || step == .keychain), testPhraseOnly else { return }
                    if access.savePhrase(recovered) { finishLocalSetup() }
                }
            } catch {
                await MainActor.run { guard cloudAttempt == attempt else { return }; cloudBusy = false; cloudFailure = error.localizedDescription }
            }
        }
    }

    private func create() {
        do {
            let generated = try WalletVault.makeNewPhrase(wordCount: 24)
            let decoys = try WalletVault.makeNewPhrase(wordCount: 24)
            guard let next = RecoveryChallenge(words: RecoveryInputModel.tokens(generated), decoys: RecoveryInputModel.tokens(decoys)) else {
                access.errorMessage = "Не удалось подготовить проверку. Попробуйте ещё раз."; return
            }
            phrase = generated; challenge = next
            answers = ["", "", ""]
            confirmOffline = false
            hasShownPhrase = false
            reveal = false
            step = .backup
        } catch {
            access.errorMessage = error.localizedDescription
        }
    }

    private func goBack() {
        switch step {
        case .backup:
            phrase = ""; challenge = nil
            reveal = false
            confirmOffline = false
            step = .start
        case .verify:
            answers = ["", "", ""]
            step = .backup
        case .importWallet:
            recovery.reset(); importIssue = nil; focusedImport = nil; showImportedWords = false
            testPhraseOnly = false
            step = .start
        case .keychain, .qr:
            access.cancelStoredRecovery(); testPhraseOnly = false; step = .start
        case .start, .complete: break
        }
    }
}

struct WalletUnlockView: View {
    @EnvironmentObject private var access: WalletAccess

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Image("SpyderLaunchLogo")
                .resizable().scaledToFit()
                .frame(width: 80, height: 80)
                .accessibilityHidden(true)
                .spyderReveal(0.05)
            Text("Spyder Wallet")
                .font(.title.bold())
                .foregroundStyle(WalletTheme.ink)
            Text("Ваш кошелёк заблокирован")
                .font(.body)
                .foregroundStyle(WalletTheme.secondary)
            Spacer()
            Button { access.unlock() } label: {
                Label("Разблокировать", systemImage: "faceid")
                    .spyderPrimaryButton()
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 22)
            .padding(.bottom, 25)
        }
        .frame(maxWidth: .infinity)
        .background(WalletTheme.canvas.ignoresSafeArea())
        .alert("Не удалось разблокировать", isPresented: Binding(
            get: { access.errorMessage != nil },
            set: { if !$0 { access.errorMessage = nil } }
        )) {
            Button("Понятно", role: .cancel) { access.errorMessage = nil }
        } message: { Text(access.errorMessage ?? "") }
    }
}
