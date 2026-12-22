import Foundation

/// How a group of settled bets did against the prices paid for them.
public struct RecordLine: Sendable, Equatable, Identifiable {
    public let id: String
    public private(set) var bets = 0
    public private(set) var wins = 0
    public private(set) var staked = 0.0
    public private(set) var profit = 0.0
    fileprivate var deviationByEvent: [String: Double] = [:]

    fileprivate init(id: String) { self.id = id }

    /// Separate real-world events. Ten bets on one game is one event, not ten.
    public var events: Int { deviationByEvent.count }
    public var roi: Double { staked > 0 ? profit / staked : 0 }
    public var winRate: Double { bets > 0 ? Double(wins) / Double(bets) : 0 }

    /// Standard deviations between this result and breaking even at the prices
    /// paid. Around zero is luck; past roughly 2 either way is hard to put down to luck.
    public var strength: Double {
        let variance = deviationByEvent.values.reduce(0) { $0 + $1 * $1 }
        return variance > 0 ? profit / variance.squareRoot() : 0
    }

    public enum Reading: Sendable { case tooEarly, losing, leaningBad, neutral, leaningGood, winning }

    public var reading: Reading {
        guard events >= 10 else { return .tooEarly }
        if strength <= -1.96 && events >= 20 { return .losing }
        if strength <= -1.28 { return .leaningBad }
        if strength >= 1.96 && events >= 20 { return .winning }
        if strength >= 1.28 { return .leaningGood }
        return .neutral
    }

    fileprivate mutating func add(_ bet: TrackRecord.Bet) {
        bets += 1
        if bet.profit > 0 { wins += 1 }
        staked += bet.cost
        profit += bet.profit
        // Bets on one event tend to win or lose together, so their swings add
        // up fully instead of partly cancelling out.
        let price = min(max(bet.price, 0.01), 0.99)
        deviationByEvent[bet.eventTicker, default: 0] += bet.count * (price * (1 - price)).squareRoot()
    }
}

/// What your settled bets say about which kinds of trade work for you.
public struct TrackRecord: Sendable, Equatable {
    struct Bet {
        let eventTicker: String
        let series: String
        let side: Side
        let count: Double
        let cost: Double
        let profit: Double
        var price: Double { cost / count }
    }

    public let overall: RecordLine
    public let bySeries: [String: RecordLine]
    public let byPrice: [String: RecordLine]
    /// Settled markets left out because you held both sides or nothing at the
    /// end. The bet was closed or hedged early, so it isn't a clean win or loss.
    public let closedEarly: Int

    public init(settlements: [Settlement]) {
        var overall = RecordLine(id: "All settled bets")
        var bySeries: [String: RecordLine] = [:]
        var byPrice: [String: RecordLine] = [:]
        var closedEarly = 0

        for item in settlements {
            let side: Side
            switch (item.yesCount > 0, item.noCount > 0) {
            case (true, false): side = .yes
            case (false, true): side = .no
            case (true, true), (false, false): closedEarly += 1; continue
            }
            let count = side == .yes ? item.yesCount : item.noCount
            let cost = side == .yes ? item.yesCost : item.noCost
            // A cost over $1 a contract means it includes contracts sold before the result.
            guard cost > 0, cost <= count else { closedEarly += 1; continue }
            let bet = Bet(eventTicker: item.eventTicker, series: Series.ticker(fromEvent: item.eventTicker),
                          side: side, count: count, cost: cost,
                          profit: item.revenue - cost - item.fees)
            overall.add(bet)
            bySeries[bet.series, default: RecordLine(id: bet.series)].add(bet)
            let band = Self.priceBand(bet.price)
            byPrice[band, default: RecordLine(id: band)].add(bet)
        }

        self.overall = overall
        self.bySeries = bySeries
        self.byPrice = byPrice
        self.closedEarly = closedEarly
    }

    public static let priceBands = ["Under 10¢", "10–30¢", "30–50¢", "50–70¢", "70–90¢", "90¢ and up"]

    public static func priceBand(_ price: Double) -> String {
        switch price {
        case ..<0.10: return priceBands[0]
        case ..<0.30: return priceBands[1]
        case ..<0.50: return priceBands[2]
        case ..<0.70: return priceBands[3]
        case ..<0.90: return priceBands[4]
        default: return priceBands[5]
        }
    }

    /// Biggest losers first.
    public var seriesWorstFirst: [RecordLine] {
        bySeries.values.sorted { ($0.profit, $0.id) < ($1.profit, $1.id) }
    }

    public var priceLines: [RecordLine] { Self.priceBands.compactMap { byPrice[$0] } }
}
