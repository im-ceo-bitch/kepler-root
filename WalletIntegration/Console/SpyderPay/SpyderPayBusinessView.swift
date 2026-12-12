import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SpyderPayKit

@MainActor struct SpyderPayBusinessView: View {
    @ObservedObject var model: SpyderPayModel
    @Environment(\.spyderPayLanguage) private var language
    @AppStorage("spyder.pay.privacyHidden") private var hidden=false
    @State private var amount=""
    @State private var refund=""
    @State private var orderRef=""
    @State private var ttl=15
    @State private var confirm: Action?
    private enum Action: String, Identifiable { case create, refund, cancel, reconcile; var id:String {rawValue} }
    private func t(_ ru:String,_ uz:String,_ en:String)->String { language.text(ru,uz,en) }
    private func money(_ value:Int64)->String { hidden ? "••••" : value.formatted(.number.locale(language.locale))+" UZS" }
    private var amountValue:Int64? { guard let n=Int64(amount),(1...1_000_000).contains(n) else {return nil};return n }
    private var refundValue:Int64? { guard let n=Int64(refund),n>0,let o=model.businessOrder,n<=o.amount-o.refunded_total else {return nil};return n }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Label("Spider Pay Business",systemImage:"storefront").font(.title2.bold())
            Text(t("Только виртуальные средства · Sandbox", "Faqat virtual mablag‘lar · Sandbox", "Virtual funds only · Sandbox")).font(.caption).foregroundStyle(WalletTheme.secondary)
            if let notice=model.notice { Text(notice).font(.footnote).foregroundStyle(WalletTheme.secondary) }
            if model.busy { ProgressView() }
            if model.businessStorageBlocked { Text(t("Хранилище операций недоступно. Новые запросы заблокированы.","Amallar xotirasi mavjud emas.","Operation storage unavailable. New requests blocked.")).font(.footnote) }
            pendingPanel
            directoryPanel
            deskPanel
            orderPanel
        }.padding(18).frame(maxWidth:.infinity,alignment:.leading).background(WalletTheme.surface,in:RoundedRectangle(cornerRadius:28,style:.continuous))
        .confirmationDialog(t("Подтвердить тестовый запрос?","Sinov so‘rovini tasdiqlash?","Confirm Sandbox request?"),isPresented:Binding(get:{confirm != nil},set:{if !$0 {confirm=nil}}),titleVisibility:.visible,presenting:confirm) { action in
            Button(t("Подтвердить с MFA","MFA bilan tasdiqlash","Confirm with MFA"),role:action == .refund || action == .cancel ? .destructive:nil) {
                switch action {case .create:if let desk=model.businessDesk,let n=amountValue {model.createBusinessOrder(desk:desk,amount:n,ttl:Int64(ttl))};case .refund:if let n=refundValue {model.refundBusinessOrder(amount:n)};case .cancel:model.cancelBusinessOrder();case .reconcile:model.reconcileBusinessPending()}
            }
        } message:{ action in Text(action == .refund ? money(refundValue ?? 0) : action == .create ? money(amountValue ?? 0) : t("Только виртуальные средства.","Faqat virtual mablag‘lar.","Virtual funds only.")) }
    }
    @ViewBuilder private var pendingPanel: some View {
        if let pending=model.businessPending {
            VStack(alignment:.leading,spacing:8) {
                Text(t("Незавершённый запрос", "Tugallanmagan so‘rov", "Unresolved request")).font(.headline)
                Text(pending.kind == .refund ? t("Возврат", "Qaytarish", "Refund") : t("Создание счёта", "Hisob yaratish", "Create invoice"))
                Text(money(pending.amount)).font(.title3.bold());Text(pending.request.uuidString).font(.caption).textSelection(.enabled)
                Button(t("Проверить статус", "Holatni tekshirish", "Check status")) {model.checkBusinessPending()}.buttonStyle(SpyderPayActionStyle(false))
                Button(t("Сверить исходный запрос с MFA", "Asl so‘rovni MFA bilan tekshirish", "Reconcile original request with MFA")) {confirm = .reconcile}.buttonStyle(SpyderPayActionStyle(false))
                Text(t("Используется тот же ID. Если запрос не был исполнен, сервер может исполнить его сейчас. Новый возврат не создаётся.", "Bir xil ID ishlatiladi; bajarilmagan so‘rov bajarilishi mumkin.", "Uses the same ID. If not yet executed, the server may execute it now. No new refund is created.")).font(.caption)
            }.disabled(model.busy)
        }
    }
    @ViewBuilder private var directoryPanel: some View {
        Button(t("Обновить кассы", "Kassalarni yangilash", "Refresh desks")) {model.loadBusiness()}.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
        if let directory=model.businessDirectory {
            if let name=directory.name {Text(name).font(.headline)}
            if directory.stores.isEmpty {Text(t("Нет торговых точек. Создайте профиль и кассу через оператора Sandbox.", "Savdo nuqtalari yo‘q. Sandbox operatoriga murojaat qiling.", "No stores. Ask the Sandbox operator to provision a profile and desk.")).font(.footnote)}
            ForEach(directory.stores) { store in
                Text(store.name).font(.headline)
                ForEach(store.desks) { desk in
                    Button {model.selectBusinessDesk(desk.id)} label:{
                        HStack {Image(systemName:"cashregister");VStack(alignment:.leading){Text(desk.name);Text(desk.active ? t("Активна","Faol","Active") : t("Отключена","O‘chirilgan","Disabled")).font(.caption)};Spacer();Image(systemName:model.businessDesk == desk.id ? "checkmark.circle.fill":"chevron.right")}
                    }.buttonStyle(.plain).frame(minHeight:44).disabled(model.busy)
                }
            }
        }
    }
    private func canCreateOrder(desk: String) -> Bool {
        guard model.businessCanMutate, amountValue != nil, let directory = model.businessDirectory else { return false }
        return directory.stores.contains { store in
            store.desks.contains { item in item.id == desk && item.active }
        }
    }
    @ViewBuilder private var deskPanel: some View {
        if let desk=model.businessDesk {
            Divider()
            if let r=model.businessReport {
                Text(t("Отчёт кассы","Kassa hisoboti","Desk report")).font(.headline)
                LabeledContent(t("Оборот","Aylanma","Gross"),value:money(r.gross))
                LabeledContent(t("Возвраты","Qaytarishlar","Refunded"),value:money(r.refunded))
                LabeledContent(t("Нетто","Sof","Net"),value:money(r.net))
                LabeledContent(t("Оплачено счетов","To‘langan hisoblar","Paid orders"),value:"\(r.paid_count) / \(r.orders)")
            }
            Text(t("Новый счёт","Yangi hisob","New invoice")).font(.headline)
            TextField(t("Сумма UZS","Miqdor UZS","Amount UZS"),text:$amount).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
            Stepper(t("Срок, мин: ","Muddat, daq: ","TTL, min: ")+String(ttl),value:$ttl,in:1...60)
            Button(t("Создать счёт","Hisob yaratish","Create invoice")){confirm = .create}.buttonStyle(SpyderPayActionStyle()).disabled(!canCreateOrder(desk: desk))
            TextField(t("ID заказа","Buyurtma ID","Order ID"),text:$orderRef).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
            Button(t("Найти счёт","Hisobni topish","Find order")){model.inspectBusinessOrder(desk:desk,order:orderRef)}.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy || orderRef.isEmpty)
            Text(t("События кассы","Kassa hodisalari","Desk events")).font(.headline)
            ForEach(model.businessEvents.reversed()) { event in
                Button {model.inspectBusinessOrder(desk:event.desk_id,order:event.order_id)} label:{
                    VStack(alignment:.leading,spacing:4){HStack{Text(event.kind);Spacer();Text(money(event.amount))};Text(event.order_id).font(.caption2);Text(Date(timeIntervalSince1970:TimeInterval(event.created)),style:.date).font(.caption)}.frame(maxWidth:.infinity,alignment:.leading)
                }.buttonStyle(.plain).disabled(model.busy);Divider()
            }
            Button(t("Ещё события","Yana hodisalar","More events")){model.selectBusinessDesk(desk,more:true)}.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
        }
    }
    @ViewBuilder private var orderPanel: some View {
        if let order=model.businessOrder {
            Divider();Text(t("Счёт","Hisob","Invoice")).font(.headline)
            Text(money(order.amount)).font(.title.bold());Text(status(order.state)).font(.subheadline)
            Text(order.order_id).font(.caption).textSelection(.enabled)
            let expiration = Date(timeIntervalSince1970: TimeInterval(order.expires))
            let expiryLabel: String = t("Действует до", "Amal qilish muddati", "Expires")
            Text(verbatim: "\(expiryLabel): \(expiration.formatted(date: .omitted, time: .shortened))")
            if order.state == "pending", order.expires > Int64(Date().timeIntervalSince1970) {
                if let qr=Self.qr(order.paymentLink) { Image(uiImage:qr).interpolation(.none).resizable().scaledToFit().frame(maxWidth:200,maxHeight:200).padding(12).background(Color.white).accessibilityLabel(t("QR счёта","Hisob QR","Invoice QR")) }
                ShareLink(item:order.paymentLink){Label(t("Поделиться платёжной ссылкой","To‘lov havolasini ulashish","Share payment link"),systemImage:"square.and.arrow.up")}
                Button(t("Отменить счёт","Hisobni bekor qilish","Cancel invoice"),role:.destructive){confirm = .cancel}.disabled(!model.businessCanMutate)
            }
            Button(t("Проверить оплату","To‘lovni tekshirish","Check payment")){model.inspectBusinessOrder(desk:order.desk_id,order:order.order_id)}.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
            if order.refunded_total>0 {LabeledContent(t("Возвращено","Qaytarildi","Refunded"),value:money(order.refunded_total))}
            if order.state=="paid",order.refunded_total<order.amount {
                TextField(t("Сумма возврата","Qaytarish miqdori","Refund amount"),text:$refund).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                Button(t("Подготовить возврат","Qaytarishni tayyorlash","Prepare refund"),role:.destructive){confirm = .refund}.disabled(!model.businessCanMutate || refundValue==nil)
            }
            if let receipt=model.businessRefund,receipt.invoice_id==order.invoice_id { Text(t("Возврат подтверждён сервером","Qaytarish serverda tasdiqlandi","Refund confirmed by server")).font(.footnote);Text(receipt.id).font(.caption).textSelection(.enabled) }
        }
    }
    private func status(_ state:String)->String {
        switch state {case "pending":return t("Ожидает оплаты","To‘lov kutilmoqda","Awaiting payment");case "paid":return t("Оплачено","To‘langan","Paid");case "refunded":return t("Возвращено","Qaytarilgan","Refunded");case "cancelled":return t("Отменено","Bekor qilingan","Cancelled");default:return t("Истёк срок","Muddati tugagan","Expired")}
    }
    private static func qr(_ value:String)->UIImage? {
        let filter=CIFilter.qrCodeGenerator();filter.message=Data(value.utf8)
        guard let output=filter.outputImage?.transformed(by:CGAffineTransform(scaleX:8,y:8)),let cg=CIContext().createCGImage(output,from:output.extent) else {return nil}
        return UIImage(cgImage:cg)
    }
}
