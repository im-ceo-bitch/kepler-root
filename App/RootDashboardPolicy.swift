import Foundation

// Read-only presentation constants generated from Engine/docs/MONETARY_POLICY_1.0.json.
// No issuance or authority rules depend on these strings.
enum RootDashboardPolicy {
    static let maxSupply = "9 999 999 999"
    static let genesis = "7 499 999 999,25"
    static let reserve = "2 499 999 999,75"
    // Exact atomic units; UInt64 accommodates M-01, Int64 does not.
    struct Allocation: Identifiable, Equatable {
        let id: String
        let percent: Int
        let atomic: UInt64
        let years: Int
        let cliff: Int?
    }
    static let maxAtomic: UInt64 = 9999999999000000000
    static let genesisAtomic: UInt64 = 7499999999250000000
    static let reserveAtomic: UInt64 = 2499999999750000000
    static let allocations: [Allocation] = [
        .init(id: "community", percent: 35, atomic: 3499999999650000000, years: 12, cliff: nil),
        .init(id: "treasury", percent: 15, atomic: 1499999999850000000, years: 12, cliff: nil),
        .init(id: "team", percent: 10, atomic: 999999999900000000, years: 4, cliff: 1),
        .init(id: "founder", percent: 5, atomic: 499999999950000000, years: 6, cliff: 2),
        .init(id: "partners", percent: 5, atomic: 499999999950000000, years: 8, cliff: nil),
        .init(id: "security", percent: 5, atomic: 499999999950000000, years: 10, cliff: nil),
        .init(id: "validators", percent: 25, atomic: 2499999999750000000, years: 15, cliff: nil),
    ]
    static let rewards: [UInt64] = [
        314818295172088717,
        283336465654879846,
        255002819089391862,
        229502537180452675,
        206552283462407407,
        185897055116166667,
        167307349604550001,
        150576614644095000,
        135518953179685500,
        121967057861716950,
        109770352075545255,
        98793316867990730,
        88913985181191657,
        80022586663072491,
        72020327996765242,
    ]
    static let validatorFee = 90
    static let treasuryFee = 10
    static let burnFee = 0
    static func format(_ atomic: UInt64) -> String {
        let whole = String(atomic / 1_000_000_000)
        let grouped = String(whole.reversed().enumerated().flatMap { index, digit in
            index > 0 && index % 3 == 0 ? [Character(" "), digit] : [digit]
        }.reversed())
        let fraction = String(atomic % 1_000_000_000)
        return grouped + "," + String(repeating: "0", count: 9 - fraction.count) + fraction
    }
}
