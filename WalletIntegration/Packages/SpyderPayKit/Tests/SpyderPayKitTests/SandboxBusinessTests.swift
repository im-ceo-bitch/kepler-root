import Foundation
import XCTest
@testable import SpyderPayKit

final class SandboxBusinessTests: XCTestCase {
    let desk="00000000-0000-0000-0000-000000000001"
    let invoice="00000000-0000-0000-0000-000000000002"
    let ref="00000000-0000-0000-0000-000000000003"
    var flags:[String:Any] {["currency":"UZS","ledger":"virtual_bank","sandbox":true,"real_money":false]}
    func decode<T:Decodable>(_ value:[String:Any]) throws -> T {try JSONDecoder().decode(T.self,from:JSONSerialization.data(withJSONObject:value))}
    func order(_ patch:[String:Any]=[:]) throws -> SandboxBusinessOrder {
        try decode(flags.merging(["desk_id":desk,"invoice_id":invoice,"order_id":ref,"state":"pending","checkout_path":"/v3/sandbox/checkout/"+String(repeating:"a",count:64),"amount":100,"expires":12345,"refunded_total":0]){_,n in n}.merging(patch){_,n in n})
    }
    func testOrderAndLink() throws {let o=try order();try o.validate();XCTAssertEqual(o.paymentLink,"spiderpay://sandbox/invoice/"+invoice)}
    func testRejectRealMoneyOrUnexpectedPath() throws {
        XCTAssertThrowsError(try order(["real_money":true]).validate());XCTAssertThrowsError(try order(["checkout_path":"https://other.example"]).validate())
    }
    func testRefundStateConsistency() throws {
        try order(["state":"paid","refunded_total":25]).validate()
        XCTAssertThrowsError(try order(["state":"refunded","refunded_total":25]).validate())
        XCTAssertThrowsError(try order(["state":"paid","refunded_total":100]).validate())
    }
    func testRefundExactRequestAndAmount() throws {
        let r:SandboxBusinessRefund=try decode(flags.merging(["id":desk,"invoice_id":invoice,"request_id":ref,"state":"refunded","amount":25,"created":12345]){_,n in n})
        try r.validate(invoice:invoice,request:ref,amount:25)
        XCTAssertThrowsError(try r.validate(invoice:invoice,request:desk,amount:25));XCTAssertThrowsError(try r.validate(invoice:invoice,request:ref,amount:26))
    }
    func testReportTotals() throws {
        let fields:[String:Any]=["desk_id":desk,"settlement":"virtual_only","orders":3,"paid_count":2,"gross":100,"refunded":25,"net":75]
        let r:SandboxBusinessReport=try decode(flags.merging(fields){_,n in n});try r.validate(desk:desk)
        let bad:SandboxBusinessReport=try decode(flags.merging(fields){_,n in n}.merging(["net":76]){_,n in n});XCTAssertThrowsError(try bad.validate(desk:desk))
    }
    func testCursorAndDeskBinding() throws {
        let event=flags.merging(["seq":2,"desk_id":desk,"order_id":ref,"invoice_id":invoice,"kind":"invoice.created","state":"pending","amount":100,"refunded_total":0,"created":123]){_,n in n}
        let r:SandboxBusinessEvents=try decode(flags.merging(["events":[event],"next_cursor":2]){_,n in n});try r.validate(desk:desk,after:1)
        XCTAssertThrowsError(try r.validate(desk:invoice,after:1));XCTAssertThrowsError(try r.validate(desk:desk,after:2))
    }
}
