import SwiftUI
import UIKit
import PhotosUI
import AVFoundation
import SpyderPayKit

@MainActor
struct SpyderPayHomeView: View {
    @ObservedObject var model:SpyderPayModel
    @Environment(\.spyderPayAccent) private var accent
    @Environment(\.spyderPayLanguage) private var language
    @AppStorage("spyder.pay.privacyHidden") private var privacyHidden=false
    @State private var qr=""
    @State private var photo:PhotosPickerItem?
    @State private var inputNotice:String?
    @State private var camera=false
    private enum Confirmation {
        case pay, revoke(String), transfer(String, Int64), cancelTransfer
        var title:String {switch self {case .pay:return "Подтвердить тестовую оплату?";case .revoke:return "Отозвать тестовую карту?";case .transfer:return "Подтвердить тестовый перевод?";case .cancelTransfer:return "Отменить неопределённый перевод?"}}
    }
    @State private var confirmation:Confirmation?
    @State private var transferTarget=""
    @State private var transferAmount=""
    @State private var copied=false
    @State private var bankTransfers = true
    @ScaledMetric(relativeTo:.largeTitle) private var balanceSize:CGFloat=42
    private let corner=WalletTheme.cornerRadius

    var body: some View {
        ScrollView(showsIndicators:false) {
            VStack(alignment:.leading,spacing:20) {
                header
                if !model.connected && model.page != .home && model.page != .card { gatedPage }
                else if !model.configured {unconfigured}
                else if !model.connected {login}
                else {
                    if let notice=model.notice {noticeView(notice)}
                    if model.storageBlocked {noticeView("Не удалось проверить сохранённые операции. Новые платежи заблокированы до восстановления данных.")}
                    if model.pendingElsewhere {noticeView("Есть незавершённая оплата на другом счёте. Выберите его и проверьте результат.")}
                    if let pending=model.pending {pendingView(pending)}
                    if let pending=model.pendingTransfer {pendingTransferView(pending)}
                    SpyderPayBankingView(model: model, section: .operation)
                    SpyderPayServicesView(model: model, operationOnly: true)
                    switch model.page {
                    case .home: home
                    case .payment:
                        SpyderPayServicesView(model: model, operationOnly: false)
                        DisclosureGroup("QR и платёжные ссылки") { payment }
                    case .transfer: transferModes
                    case .history: SpyderPayFinancialView(model: model)
                    case .card:
                        SpyderPayBankingView(model: model, section: .cards)
                        DisclosureGroup("Spider Card · NFC") { card }
                    case .profile: EmptyView()
                    }
                }
                if model.busy {ProgressView("Выполняется защищённый запрос…").frame(maxWidth:.infinity).padding(.vertical,12)}
            }
            .padding(.horizontal,WalletTheme.pageInset)
            .padding(.top,8).padding(.bottom,24)
            .frame(maxWidth:700)
            .frame(maxWidth:.infinity)
        }
        .background(WalletTheme.canvas)
        .refreshable {if model.connected {if model.page == .payment {model.loadServices()} else if model.page == .history {model.loadFinancialHistory()} else {model.refresh()}}}
        .confirmationDialog(LocalizedStringKey(confirmation?.title ?? "Подтверждение"),isPresented:Binding(get:{confirmation != nil},set:{if !$0 {confirmation=nil}}),titleVisibility:.visible,presenting:confirmation) { item in
            switch item {
            case .pay: Button("Подтвердить и пройти MFA") {model.pay()}
            case .revoke(let id): Button("Отозвать карту",role:.destructive) {model.revoke(id)}
            case .transfer(let target,let amount): Button("Подтвердить и пройти MFA") {model.transfer(target:target,amount:amount)}
            case .cancelTransfer: Button("Отменить исходный перевод",role:.destructive) {model.recoverTransfer(cancel:true)}
            }
            Button("Закрыть",role:.cancel){}
        } message: {item in
            switch item {
            case .pay:
                if let p=model.preview {Text("\(p.amount.formatted()) UZS · получатель \(p.merchant_account). Это тестовая операция без реальных денег.")}
            case .revoke: Text("Для отзыва потребуется повторная аутентификация. Это не блокирует криптовалютный кошелёк и не меняет его ключи.")
            case .transfer(let target,let amount):Text("\(amount.formatted()) UZS на счёт \(target). Проверьте идентификатор получателя. Только тестовые UZS.")
            case .cancelTransfer:Text("Если списание уже совершено, сервер вернёт подтверждённую проводку. Если нет, он заблокирует выполнение исходного запроса. Это не возврат средств.")
            }
        }
        .onChange(of:photo) {_,item in
            guard let item else {return}
            Task { @MainActor in
                defer {photo=nil}
                do {
                    guard let data=try await item.loadTransferable(type:Data.self),let token=SpyderPayQRInput.fromPhoto(data) else {inputNotice="На фото не найден один корректный QR-счёт SpyderPay.";return}
                    qr=token;inputNotice=nil
                } catch {inputNotice="Не удалось прочитать фотографию."}
            }
        }
        #if canImport(VisionKit) && os(iOS) && !targetEnvironment(macCatalyst)
        .sheet(isPresented:$camera) {
            NavigationStack {
                SpyderPayCameraScanner(onToken:{value in qr=value;camera=false;inputNotice=nil},onFailure:{camera=false;inputNotice="Камера недоступна. Используйте фото или введите код."})
                    .navigationTitle("QR-счёт")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {ToolbarItem(placement:.cancellationAction){Button("Закрыть"){camera=false}}}
            }.spyderNativeSheetChrome()
        }
        #endif
        .onChange(of:model.connected) {_,connected in if !connected {qr="";photo=nil;camera=false;inputNotice=nil;confirmation=nil;transferTarget="";transferAmount="";copied=false}}
    }
    private var header:some View {
        HStack(alignment:.top) {
            VStack(alignment:.leading,spacing:5) {
                Text("Spider Pay").font(.headline).foregroundStyle(WalletTheme.ink)
                Label(language.text("Тестовая среда · UZS", "Sinov muhiti · UZS", "Test environment · UZS"),systemImage:"shield.lefthalf.filled").font(.subheadline).foregroundStyle(WalletTheme.secondary)
            }
            Spacer()
            if model.connected {
                Button {model.lock()} label:{Image(systemName:"rectangle.portrait.and.arrow.right").font(.title3).frame(width:44,height:44).spyderControlGlass()}
                    .buttonStyle(.plain)
                    .accessibilityLabel("Выйти из SpyderPay")
                    .disabled(model.busy)
            }
        }
    }
    private var virtualCards: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Мои банковские карты").font(.title3.bold())
            if !model.connected {
                Text("Войдите, чтобы загрузить карты Sandbox.").font(.subheadline).foregroundStyle(WalletTheme.secondary)
            } else if let directory = model.bankDirectory {
                if directory.cards.isEmpty {
                    Text("Нет привязанных банковских карт").font(.subheadline).foregroundStyle(WalletTheme.secondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(directory.cards) { card in
                                VStack(alignment: .leading, spacing: 14) {
                                    HStack { Text(card.brand).font(.title2.bold()); Spacer(); Image(systemName: "creditcard") }
                                    Spacer(minLength: 0)
                                    Text("•••• " + card.last4).font(.title2.monospacedDigit())
                                    Text(model.accountsFresh ? model.bankBalances[card.id].map { money($0) } ?? "Баланс недоступен" : "Баланс не обновлён").font(.headline).monospacedDigit()
                                    Text(card.primary ? "Основная · Sandbox" : "Sandbox · привязана").font(.footnote)
                                }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                    .modifier(SpyderFinancialAspect()).foregroundStyle(.white)
                                    .background(card.primary ? accent.fill : Color(white: 0.12), in: RoundedRectangle(cornerRadius: WalletTheme.financialCardRadius))
                                    .containerRelativeFrame(.horizontal) { length, _ in length * 0.88 }
                                    .accessibilityElement(children: .combine)
                            }
                        }.scrollTargetLayout()
                    }.scrollTargetBehavior(.viewAligned)
                }
                if !directory.available.isEmpty { Text("Доступны тестовые карты: " + directory.available.map(\.brand).joined(separator: ", ")).font(.footnote).foregroundStyle(WalletTheme.secondary) }
                Button("Управление картами и привязка") { model.open(.card) }.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
            } else {
                Text(model.bankDirectoryUnavailable ? "Список карт недоступен. Обновите данные." : "Список карт ещё не загружен.").font(.subheadline).foregroundStyle(WalletTheme.secondary)
                Button("Обновить карты") { model.refresh() }.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
            }
        }
    }
    private var disconnectedPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Image("SpyderBrandText").resizable().renderingMode(.template).scaledToFit().frame(width: 85, height: 26); Text("Pay").font(.title2.bold()); Spacer() }
            Spacer(minLength: 0)
            Text("Баланс · UZS").font(.caption).foregroundStyle(.white.opacity(0.75))
            Text("— UZS").font(.largeTitle.weight(.semibold))
            Spacer(minLength: 0)
            Text("Платёжный счёт не подключён").font(.footnote)
        }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .modifier(SpyderFinancialAspect())
            .foregroundStyle(.white).background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: WalletTheme.financialCardRadius))
    }
    private var gatedPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "lock.shield").font(.largeTitle)
            Text(model.configured ? "Войдите в платёжный счёт" : "Сервер не настроен").font(.title2.bold())
            Text("Операции и история доступны только после подключения к Sandbox. Реальные деньги запрещены.").foregroundStyle(WalletTheme.secondary)
            if model.configured {
                Button(language.text("Войти безопасно", "Xavfsiz kirish", "Sign in securely")) { model.login() }.buttonStyle(SpyderPayActionStyle()).disabled(model.busy)
            }
            if let notice = model.notice { noticeView(notice) }
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: corner))
    }
    private var unconfigured:some View {
        VStack(alignment:.leading,spacing:16) {
            disconnectedPreview
            HStack(spacing: 8) {
                ForEach([("plus", "Пополнить"), ("arrow.up.right", "Перевести"), ("qrcode", "Оплатить"), ("clock", "История")], id: \.0) { item in
                    VStack(spacing: 8) {
                        Image(systemName: item.0).font(.title3).frame(width: 44, height: 44).background(WalletTheme.surface, in: Circle())
                        Text(LocalizedStringKey(item.1)).font(.caption2).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity).accessibilityLabel(item.1 + " · недоступно")
                }
            }.foregroundStyle(WalletTheme.secondary)
            virtualCards
            Text("Последние операции").font(.title3.bold())
            WalletCard { Label("История доступна после подключения счёта", systemImage: "clock").font(.subheadline).foregroundStyle(WalletTheme.secondary) }
            Image(systemName:"lock.shield").font(.system(size:33,weight:.medium)).foregroundStyle(WalletTheme.ink)
            Text("Платёжный контур не подключён").font(.title2.bold())
            Text("В этой сборке не настроены защищённый адрес API и провайдер идентификации SpyderPay. Балансы и операции не имитируются. Криптокошелёк продолжает работать независимо.").font(.body).foregroundStyle(WalletTheme.secondary)
            Button(language.text("Открыть Sandbox Center", "Sandbox Center’ni ochish", "Open Sandbox Center")) { model.open(.profile) }.buttonStyle(SpyderPayActionStyle(false))
            Divider()
            DisclosureGroup("Возможности после подключения тестового контура") {
                VStack(alignment:.leading,spacing:10) {
                    Label("Никаких реальных сумовых платежей",systemImage:"checkmark.shield")
                    Label("Ключи криптокошелька не передаются",systemImage:"key")
                    Label("Сумовый счёт и история проводок",systemImage:"wallet.pass")
                    Label("QR-счёт, MFA и восстановление чека",systemImage:"qrcode.viewfinder")
                    Label("Регистрация и отзыв тестовой Spider Card",systemImage:"creditcard")
                }.font(.subheadline).padding(.top,8)
            }
        }
    }
    private var login:some View {
        VStack(alignment:.leading,spacing:16) {
            disconnectedPreview
            virtualCards
            Text("Войти в платёжный счёт").font(.title2.bold())
            Text("Используется отдельная идентификация SpyderPay. Seed-фраза и приватные ключи не нужны. Все денежные операции в этой версии тестовые.").foregroundStyle(WalletTheme.secondary)
            if let notice=model.notice {noticeView(notice)}
            Button(language.text("Настроить Sandbox", "Sandbox’ni sozlash", "Sandbox setup")) { model.open(.profile) }.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
            Button {model.login()} label:{Label(language.text("Войти безопасно", "Xavfsiz kirish", "Sign in securely"),systemImage:"lock.shield").frame(maxWidth:.infinity)}.buttonStyle(SpyderPayActionStyle()).disabled(model.busy)
        }
    }
    private func noticeView(_ text:String)->some View {
        Label(LocalizedStringKey(text),systemImage:"info.circle").font(.subheadline).foregroundStyle(WalletTheme.ink).padding(14).frame(maxWidth:.infinity,alignment:.leading).background(WalletTheme.surface,in:RoundedRectangle(cornerRadius:corner))
    }
    private func money(_ amount:Int64)->String {privacyHidden ? "•••• UZS" : amount.formatted()+" UZS"}
    private func accountLabel(_ id:String)->String {String(id.prefix(8))+"…"+String(id.suffix(4))}
    private func status(_ raw:String)->String {switch raw {case "active":return "Активен";case "frozen":return "Заморожен";case "closed":return "Закрыт";default:return "Недоступен"}}
    @ViewBuilder private var accountPicker:some View {
        if !model.accounts.isEmpty {
            Menu {
                ForEach(model.accounts,id:\.id) {account in Button {model.select(account.id)} label:{if account.id==model.selectedID {Label(accountLabel(account.id)+" · "+status(account.status),systemImage:"checkmark")} else {Text(accountLabel(account.id)+" · "+status(account.status))}}}
            } label: {
                HStack {Image(systemName:"wallet.pass");Text(model.selected.map{accountLabel($0.id)} ?? "Выбрать счёт").monospacedDigit();Spacer();Image(systemName:"chevron.down").font(.caption.bold())}
                    .foregroundStyle(WalletTheme.ink).padding(14).frame(minHeight:44).background(WalletTheme.canvas,in:RoundedRectangle(cornerRadius:12))
            }.disabled(model.busy).accessibilityLabel("Выбрать сумовый счёт")
        }
    }
    private var home:some View {
        VStack(alignment:.leading,spacing:20) {
            if let a=model.selected {
                VStack(alignment:.leading,spacing:14) {
                    HStack { Image("SpyderBrandText").resizable().renderingMode(.template).scaledToFit().frame(width: 85, height: 24); Text("Pay").font(.title2.bold()); Spacer(); Button{privacyHidden.toggle()}label:{Image(systemName:privacyHidden ? "eye.slash":"eye").frame(width:44,height:44)}.accessibilityLabel(privacyHidden ? "Показать баланс":"Скрыть баланс") }
                    Spacer(minLength: 0)
                    Text("Выбранный счёт кошелька · UZS").font(.caption).foregroundStyle(.white.opacity(0.78))
                    Text(money(a.balance)).font(.system(size:balanceSize,weight:.semibold)).monospacedDigit().minimumScaleFactor(0.55).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(LocalizedStringKey(status(a.status))).font(.footnote).foregroundStyle(.white.opacity(0.78))
                }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .modifier(SpyderFinancialAspect())
                    .foregroundStyle(.white).background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: WalletTheme.financialCardRadius))
                if !model.accountsFresh {Text("Баланс не обновлён. Новые операции недоступны.").font(.footnote).foregroundStyle(.red)}
                accountPicker
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10) {
                    action("Оплатить QR",symbol:"qrcode.viewfinder",page:.payment)
                    action("Перевести",symbol:"arrow.left.arrow.right",page:.transfer)
                    action("История",symbol:"clock",page:.history)
                    action("Карты",symbol:"creditcard",page:.card)
                }
                balanceSummary
                virtualCards
                VStack(alignment:.leading,spacing:8) {
                    Text("Получить тестовый перевод").font(.headline)
                    Text(a.id).font(.footnote.monospaced()).textSelection(.enabled)
                    Button {UIPasteboard.general.string=a.id;copied=true} label:{Label(copied ? "Скопировано":"Скопировать ID счёта",systemImage:copied ? "checkmark":"doc.on.doc").frame(maxWidth:.infinity)}.buttonStyle(SpyderPayActionStyle(false))
                    Text("Внутренний идентификатор SpyderPay, не номер банковской карты.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                }.padding(16).background(WalletTheme.surface,in:RoundedRectangle(cornerRadius:corner))
                VStack(alignment:.leading,spacing:10) {
                    Text("Последние операции").font(.title3.bold())
                    if let activity=model.activity {
                        if activity.activity.isEmpty {Text("Проводок пока нет.").foregroundStyle(WalletTheme.secondary)}
                        ForEach(Array(activity.activity.prefix(4))) {item in activityRow(item)}
                        if activity.activity.count>4 {Button("Все последние операции"){model.open(.history)}.buttonStyle(SpyderPayActionStyle(false))}
                    } else {Text("История ещё не загружена.").font(.subheadline).foregroundStyle(WalletTheme.secondary)}
                }
            } else {
                Text("Сумовый счёт ещё не создан").font(.title2.bold())
                Text("В тестовой среде счета открывает уполномоченный оператор. Приложение не создаёт деньги и не подставляет тестовый баланс.").foregroundStyle(WalletTheme.secondary)
                action("Карты",symbol:"creditcard",page:.card)
                balanceSummary
                virtualCards
            }
            Text("Пополнение и вывод выполняются только в Sandbox с участием оператора. Внешние банковские переводы и реальные деньги недоступны. Криптоактивы не конвертируются в UZS автоматически.").font(.footnote).foregroundStyle(WalletTheme.secondary)
        }
    }
    private func action(_ title:String,symbol:String,page:SpyderPayModel.Page)->some View {
        Button {model.open(page)} label:{VStack(spacing:8){Image(systemName:symbol).font(.title2);Text(LocalizedStringKey(title)).font(.footnote.weight(.medium)).multilineTextAlignment(.center)}.frame(maxWidth:.infinity,minHeight:80).padding(.horizontal,4).background(WalletTheme.surface,in:RoundedRectangle(cornerRadius:corner))}.buttonStyle(.plain).disabled(model.busy)
    }
    private func sectionTitle(_ title:String)->some View {
        HStack {Button{model.open(.home)}label:{Image(systemName:"chevron.left").font(.headline).frame(width:44,height:44).background(WalletTheme.surface,in:Circle())}.accessibilityLabel("На главную SpyderPay").disabled(model.busy);Text(LocalizedStringKey(title)).font(.title2.bold());Spacer()}
    }
    private func pendingView(_ pending:PaymentIntent)->some View {
        VStack(alignment:.leading,spacing:12) {
            Label("Проверка незавершённой оплаты",systemImage:"clock.badge.exclamationmark").font(.headline)
            Text(money(pending.amount)).font(.title2.bold())
            Text("Исходный счёт: "+accountLabel(pending.invoice)).font(.footnote).foregroundStyle(WalletTheme.secondary)
            Text("Не оплачивайте повторно, пока сервер не подтвердит итог.").font(.subheadline)
            Button("Проверить результат"){model.recover()}.buttonStyle(SpyderPayActionStyle()).disabled(model.busy)
        }.padding(16).background(WalletTheme.surface,in:RoundedRectangle(cornerRadius:corner))
    }
    private var payment:some View {
        VStack(alignment:.leading,spacing:16) {
            sectionTitle("Оплата")
            if let receipt=model.receipt {receiptView(receipt)}
            else if model.pendingOperation==nil && !model.pendingElsewhere && !model.storageBlocked {
                if let p=model.preview {
                    VStack(alignment:.leading,spacing:12) {
                        Label("Счёт проверен сервером",systemImage:"checkmark.shield").font(.subheadline)
                        Text(p.amount.formatted()+" UZS").font(.largeTitle.bold()).monospacedDigit()
                        Text("Получатель (ID счёта продавца)").font(.caption).foregroundStyle(WalletTheme.secondary)
                        Text(p.merchant_account).font(.footnote.monospaced()).textSelection(.enabled)
                        Text("Номер счёта: "+p.id).font(.footnote).textSelection(.enabled)
                        Text("Действует до: "+formatDate(p.expires_at)).font(.footnote).foregroundStyle(WalletTheme.secondary)
                        Text("Счёт списания").font(.subheadline.bold());accountPicker
                        Text("Подтверждение через MFA. Оплата только тестовыми UZS.").font(.subheadline).foregroundStyle(WalletTheme.secondary)
                        if !model.paymentReady && !model.busy {Text("Оплата недоступна: проверьте баланс, статус счёта и срок действия.").font(.footnote).foregroundStyle(.red)}
                        Button("Подтвердить оплату"){confirmation = .pay}.buttonStyle(SpyderPayActionStyle()).disabled(!model.paymentReady)
                        Button("Отмена"){model.clearPreview();qr=""}.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
                    }.padding(16).background(WalletTheme.surface,in:RoundedRectangle(cornerRadius:corner))
                } else {
                    Text("Сканируйте QR продавца или загрузите фотографию. Сумма и получатель будут проверены платёжным сервером.").foregroundStyle(WalletTheme.secondary)
                    #if canImport(VisionKit) && os(iOS) && !targetEnvironment(macCatalyst)
                    if SpyderPayCameraScanner.supported {
                        Button {openCamera()} label:{Label("Сканировать камерой",systemImage:"qrcode.viewfinder").frame(maxWidth:.infinity)}.buttonStyle(SpyderPayActionStyle()).disabled(model.busy)
                    }
                    #endif
                    PhotosPicker(selection:$photo,matching:.images) {Label("QR из фотографии",systemImage:"photo").frame(maxWidth:.infinity)}.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
                    TextField("QR-код или ссылка Sandbox",text:$qr,axis:.vertical).lineLimit(2...4).font(.footnote.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never).padding(14).background(WalletTheme.surface,in:RoundedRectangle(cornerRadius:corner)).disabled(model.busy)
                    if let inputNotice {noticeView(inputNotice)}
                    Button("Проверить счёт"){if SpyderPaySandboxLink.invoiceID(qr) != nil {inputNotice=nil;model.previewServiceLink(qr)} else if let token=SpyderPayQRInput.token(qr){inputNotice=nil;model.previewQR(token)} else {inputNotice="Введите подписанный QR-код или точную ссылку Sandbox."}}.buttonStyle(SpyderPayActionStyle()).disabled(model.busy || model.bankBlocked || SpyderPayQRInput.accepted(qr)==nil || (SpyderPaySandboxLink.invoiceID(qr)==nil && model.selected==nil))
                }
            }
        }
    }
    private func receiptView(_ r:Receipt)->some View {
        VStack(alignment:.leading,spacing:12) {
            Label(r.state=="refunded" ? "Возврат подтверждён":"Проводка подтверждена",systemImage:r.state=="refunded" ? "arrow.uturn.backward.circle":"checkmark.circle").font(.headline).foregroundStyle(.green)
            Text(money(r.amount)).font(.largeTitle.bold())
            if let refunded=r.refunded_total,refunded>0 {Text("Возвращено: "+money(refunded)).font(.subheadline)}
            Text("Получатель: "+r.merchant_account).font(.footnote).textSelection(.enabled)
            Text("Счёт: "+r.id).font(.footnote).textSelection(.enabled)
            Text("Проводка: "+r.payment_journal).font(.footnote).textSelection(.enabled)
            Text("Тестовый чек. Не подтверждает движение реальных средств.").font(.footnote).foregroundStyle(WalletTheme.secondary)
            Button("Готово"){model.clearPreview();qr="";model.open(.home)}.buttonStyle(SpyderPayActionStyle()).disabled(model.busy)
        }.padding(16).background(WalletTheme.surface,in:RoundedRectangle(cornerRadius:corner))
    }
    private func pendingTransferView(_ intent:TransferIntent)->some View {
        VStack(alignment:.leading,spacing:12) {
            Label("Неопределённый перевод",systemImage:"clock.badge.exclamationmark").font(.headline)
            Text(money(intent.amount)).font(.title2.bold())
            Text("Получатель: "+intent.target).font(.footnote.monospaced()).textSelection(.enabled)
            Text("Пока результат неизвестен, повторная отправка запрещена. Проверьте исходный запрос или отмените его на сервере.").font(.subheadline)
            Button("Проверить перевод"){model.recoverTransfer()}.buttonStyle(SpyderPayActionStyle()).disabled(model.busy)
            Button("Отменить исходный запрос"){confirmation = .cancelTransfer}.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
        }.padding(16).background(WalletTheme.surface,in:RoundedRectangle(cornerRadius:corner))
    }
    private var transferCandidate:(String,Int64)? {
        guard model.canTransfer,let account=model.selected,
              let amount=Int64(transferAmount.trimmingCharacters(in:.whitespacesAndNewlines)),amount>0,amount<=100_000_000,amount<=account.balance,
              let target=UUID(uuidString:transferTarget.trimmingCharacters(in:.whitespacesAndNewlines)),target.uuidString.lowercased() != account.id.lowercased() else {return nil}
        return (target.uuidString.lowercased(),amount)
    }
    private var transferModes: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Вид перевода", selection: $bankTransfers) {
                Text("Банковские карты").tag(true)
                Text("Счета кошелька").tag(false)
            }.pickerStyle(.segmented).disabled(model.busy)
            if bankTransfers && model.pendingTransfer == nil && model.transferReceipt == nil {
                SpyderPayBankingView(model: model, section: .transfer)
            } else { transferPage }
        }
    }
    private var balanceSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Балансы по реестрам").font(.headline)
            HStack {
                Text("Счета кошелька"); Spacer()
                Text(model.accountsFresh ? sumBalances(model.accounts.map(\.balance)).map { money($0) } ?? "—" : "—").monospacedDigit()
            }
            HStack {
                Text("Привязанные карты"); Spacer()
                if model.accountsFresh, let cards = model.bankDirectory?.cards, cards.allSatisfy({ model.bankBalances[$0.id] != nil }) {
                    Text(sumBalances(cards.compactMap { model.bankBalances[$0.id] }).map { money($0) } ?? "—").monospacedDigit()
                } else { Text("—") }
            }
            Text("Раздельные серверные реестры; не суммируем в единый доступный к списанию остаток.").font(.caption).foregroundStyle(WalletTheme.secondary)
        }.padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: corner))
    }
    private func sumBalances(_ values: [Int64]) -> Int64? {
        var total: Int64 = 0
        for value in values { let (sum, overflow) = total.addingReportingOverflow(value); guard !overflow else { return nil }; total = sum }
        return total
    }
    private var transferPage:some View {
        VStack(alignment:.leading,spacing:16) {
            sectionTitle("Переводы")
            if let result=model.transferReceipt {
                VStack(alignment:.leading,spacing:12) {
                    Label(result.state=="committed" ? "Перевод подтверждён":"Перевод отменён",systemImage:result.state=="committed" ? "checkmark.circle":"xmark.circle").font(.headline)
                    Text(money(result.amount)).font(.largeTitle.bold())
                    Text("Получатель: "+result.target).font(.footnote.monospaced()).textSelection(.enabled)
                    if let journal=result.journal_id {Text("Проводка: "+journal).font(.footnote).textSelection(.enabled)}
                    Text("Только тестовые средства.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                    Button("Готово"){model.clearTransferReceipt();transferTarget="";transferAmount="";model.open(.home)}.buttonStyle(SpyderPayActionStyle())
                }.padding(16).background(WalletTheme.surface,in:RoundedRectangle(cornerRadius:corner))
            } else if model.pendingOperation==nil && !model.pendingElsewhere && !model.storageBlocked {
                Text("Перевод между тестовыми сумовыми счетами SpyderPay. Получатель должен находиться в том же платёжном контуре.").foregroundStyle(WalletTheme.secondary)
                Text("Счёт списания").font(.headline);accountPicker
                Text("ID счёта получателя").font(.subheadline.weight(.medium))
                TextField("UUID счёта",text:$transferTarget,axis:.vertical).font(.footnote.monospaced()).lineLimit(2...3).autocorrectionDisabled().textInputAutocapitalization(.never).padding(14).background(WalletTheme.surface,in:RoundedRectangle(cornerRadius:corner)).disabled(model.busy)
                Text("Сумма в UZS").font(.subheadline.weight(.medium))
                TextField("0",text:$transferAmount).font(.title2.monospacedDigit()).keyboardType(.numberPad).padding(14).background(WalletTheme.surface,in:RoundedRectangle(cornerRadius:corner)).disabled(model.busy)
                if let a=model.selected {Text("Доступно: "+money(a.balance)).font(.footnote).foregroundStyle(WalletTheme.secondary)}
                if transferCandidate==nil && !model.busy {Text("Укажите корректный ID другого счёта и целую сумму в пределах доступного баланса.").font(.footnote).foregroundStyle(WalletTheme.secondary)}
                Button("Проверить и подтвердить"){if let c=transferCandidate {confirmation = .transfer(c.0,c.1)}}.buttonStyle(SpyderPayActionStyle()).disabled(transferCandidate==nil)
            }
        }
    }
    private var history:some View {
        VStack(alignment:.leading,spacing:14) {
            sectionTitle("История операций")
            accountPicker
            if let page=model.activity {
                if page.activity.isEmpty {Text("Операций нет.").foregroundStyle(WalletTheme.secondary)}
                ForEach(page.activity){item in activityRow(item)}
                if page.has_more {Text("Показаны последние 50 проводок. Более ранние записи пока доступны через операционную систему.").font(.footnote).foregroundStyle(WalletTheme.secondary)}
            } else {Text("История недоступна. Обновите данные.").foregroundStyle(WalletTheme.secondary)}
            Button("Обновить историю"){model.refresh()}.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
        }
    }
    private func activityName(_ kind:String)->String {
        switch kind {case "merchant_payment":return "Оплата продавцу";case "merchant_refund":return "Возврат";case "transfer":return "Перевод";case "sandbox_credit":return "Тестовое пополнение";case "bank_reserve":return "Резерв средств";case "bank_release":return "Освобождение резерва";default:return "Бухгалтерская проводка"}
    }
    private func activityRow(_ item:LedgerActivity)->some View {
        Button {if let invoice=item.invoice_id {model.loadReceipt(invoice)}} label:{
            HStack(spacing:12) {
                Image(systemName:item.amount>0 ? "arrow.down.left":"arrow.up.right").font(.headline).frame(width:42,height:42).background(WalletTheme.surface,in:Circle())
                VStack(alignment:.leading,spacing:4){Text(LocalizedStringKey(activityName(item.kind))).font(.subheadline.weight(.medium));Text(formatDate(item.created_at)).font(.caption).foregroundStyle(WalletTheme.secondary)}
                Spacer()
                VStack(alignment:.trailing,spacing:3){Text(money(item.amount)).font(.subheadline.weight(.semibold)).monospacedDigit();if item.invoice_id != nil {Text("Чек").font(.caption).foregroundStyle(WalletTheme.secondary)}}
                if item.invoice_id != nil {Image(systemName:"chevron.right").font(.caption).foregroundStyle(WalletTheme.secondary)}
            }.frame(minHeight:54).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(item.invoice_id==nil || model.busy).accessibilityLabel(activityName(item.kind)+", "+money(item.amount))
    }
    private var card:some View {
        VStack(alignment:.leading,spacing:16) {
            sectionTitle("Spider Card")
            VStack(alignment:.leading,spacing:18) {
                HStack {Text("SPIDER CARD").font(.headline);Spacer();Image(systemName:"wave.3.right").font(.title2)}
                Spacer(minLength:14)
                Image(systemName:"cpu").font(.title)
                Text("NFC · TEST ONLY").font(.caption.weight(.medium))
            }.foregroundStyle(WalletTheme.onInk).padding(20).frame(maxWidth:.infinity,minHeight:155,alignment:.leading).background(WalletTheme.ink,in:RoundedRectangle(cornerRadius:corner))
            Text("Тестовая регистрация и отзыв карты. Даже подтверждённое владение картой не разрешает списание и не подтверждает аппаратную аттестацию.").font(.subheadline).foregroundStyle(WalletTheme.secondary)
            if model.cardsLoaded {
                if model.cards.isEmpty {Text("Нет зарегистрированных карт.").foregroundStyle(WalletTheme.secondary)}
                ForEach(model.cards){card in
                    VStack(alignment:.leading,spacing:8){HStack{Image(systemName:"creditcard");Text(accountLabel(card.id)).font(.headline);Spacer();Text(card.revoked_at==nil ? "Зарегистрирована":"Отозвана").font(.caption).foregroundStyle(WalletTheme.secondary)};Text(formatDate(card.created_at)).font(.caption).foregroundStyle(WalletTheme.secondary);if card.revoked_at==nil {Button("Отозвать карту",role:.destructive){confirmation = .revoke(card.id)}.frame(minHeight:44).disabled(model.busy)}}.padding(14).background(WalletTheme.surface,in:RoundedRectangle(cornerRadius:corner))
                }
            }
            Button("Привязать тестовую NFC-карту"){model.enrollCard()}.buttonStyle(SpyderPayActionStyle()).disabled(!model.cardAvailable || model.busy)
            if !model.cardAvailable {Text("Для NFC необходимы совместимый Secure Element, зарегистрированный AID и разрешение Apple. В этой сборке аппаратный режим не активирован.").font(.footnote).foregroundStyle(WalletTheme.secondary)}
            Button("Обновить список карт"){model.loadCards()}.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
        }
    }
    private func formatDate(_ raw:String)->String {
        let f=ISO8601DateFormatter();f.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
        if let d=f.date(from:raw) ?? ISO8601DateFormatter().date(from:raw) {return d.formatted(date:.abbreviated,time:.shortened)}
        return "Дата недоступна"
    }
    private func openCamera() {
        Task { @MainActor in
            let authorized:Bool
            switch AVCaptureDevice.authorizationStatus(for:.video) {
            case .authorized:authorized=true
            case .notDetermined:authorized=await AVCaptureDevice.requestAccess(for:.video)
            default:authorized=false
            }
            if authorized {camera=true} else {inputNotice="Доступ к камере не разрешён. Используйте фото или введите код."}
        }
    }
}
