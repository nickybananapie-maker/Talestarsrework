import Foundation

/// Kalshi's quadratic trading fee: rate x contracts x price x (1 - price).
/// An estimate. Kalshi's own confirmation is the exact figure.
public struct FeeSchedule: Sendable, Equatable {
    public static let takerRate = 0.07

    public let type: String
    public let multiplier: Double

    public init(type: String?, multiplier: Double?) {
        self.type = type ?? "quadratic"
        self.multiplier = multiplier ?? 1
    }

    public static let standard = FeeSchedule(type: nil, multiplier: nil)

    /// Fee when you trade against an order already on the book.
    public func taker(price: Double, count: Double) -> Double {
        fee(rate: Self.takerRate, price: price, count: count)
    }

    /// Fee when your resting order gets filled.
    public func maker(price: Double, count: Double) -> Double {
        switch type {
        case "quadratic_with_maker_fees":
            return fee(rate: Self.takerRate * 0.25, price: price, count: count)
        case "quadratic_with_combo_maker_fees":
            return fee(rate: Self.takerRate * 0.5, price: price, count: count)
        default:
            return 0
        }
    }

    private func fee(rate: Double, price: Double, count: Double) -> Double {
        guard count > 0, price > 0, price < 1 else { return 0 }
        let raw = rate * multiplier * count * price * (1 - price)
        // Accounts opened directly with Kalshi are charged to the hundredth of a cent, rounded up.
        return (raw * 10_000 - 1e-9).rounded(.up) / 10_000
    }
}
