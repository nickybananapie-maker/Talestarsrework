import Foundation

public enum Verdict: String, Sendable, CaseIterable {
    case bad, watch, good, neutral, waiting

    public var label: String {
        switch self {
        case .bad: return "Bad"
        case .watch: return "Check"
        case .good: return "Good"
        case .neutral: return "No red flags"
        case .waiting: return "Waiting on result"
        }
    }
}

/// One reason behind a verdict.
public struct Finding: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        case yourNumber, marketMove, littleLeft, tooBig, eventTooBig, seriesRecord, priceRecord
        case noBuyers, wideSpread, thinBook, longShot, riskyPayoff, farFromMarket, staleOrder
        case closingOrder, oversizedClose, notTrading, noMarketData
    }
    public enum Tone: Sendable { case bad, caution, good, info }

    public let kind: Kind
    public let tone: Tone
    public let title: String
    public let detail: String
    public var id: String { kind.rawValue }
}

public struct Trade: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case position(Position)
        case order(Order)
    }

    public let kind: Kind
    public let market: Market?
    public let event: Event?
    public let fees: FeeSchedule

    public init(kind: Kind, market: Market?, event: Event? = nil, fees: FeeSchedule = .standard) {
        self.kind = kind
        self.market = market
        self.event = event
        self.fees = fees
    }

    public var id: String {
        switch kind {
        case .position(let p): return "position-\(p.ticker)"
        case .order(let o): return "order-\(o.id)"
        }
    }
    public var ticker: String {
        switch kind {
        case .position(let p): return p.ticker
        case .order(let o): return o.ticker
        }
    }
    public var side: Side {
        switch kind {
        case .position(let p): return p.side
        case .order(let o): return o.side
        }
    }
    public var count: Double {
        switch kind {
        case .position(let p): return p.count
        case .order(let o): return o.remaining
        }
    }
    /// Price paid for a position, or the limit price of an order.
    public var price: Double {
        switch kind {
        case .position(let p): return p.averagePrice
        case .order(let o): return o.price
        }
    }
    public var isOrder: Bool { if case .order = kind { return true } else { return false } }
    public var eventTicker: String { market?.eventTicker ?? ticker }
    public var series: String { event?.seriesTicker ?? Series.ticker(fromEvent: eventTicker) }
    /// The event's title first: a market's own title can be as vague as "Game ends in a tie".
    public var title: String { event?.title ?? market?.title ?? ticker }
}

/// Limits you can change in Settings.
public struct Limits: Codable, Sendable, Equatable {
    /// Largest share of your account one trade should take.
    public var maxShare = 0.10
    /// Price drop since you bought that marks a trade bad, in dollars.
    public var badDrop = 0.15
    /// Gap between buyers and sellers that counts as wide, in dollars.
    public var wideSpread = 0.06

    public init() {}
}

public struct Assessment: Sendable, Equatable, Identifiable {
    public let trade: Trade
    public let verdict: Verdict
    public let findings: [Finding]
    /// The market's estimate that your side wins.
    public let marketChance: Double?
    /// Per contract, after fees, if you sold right now. Positions only.
    public let sellNow: Double?
    /// Total result on this market if you sold everything right now, counting
    /// earlier sales and all fees. Positions only.
    public let profitNow: Double?
    /// Your side needs to win more often than this for the trade to be worth it.
    public let breakEven: Double?

    public var id: String { trade.id }
}

public struct Analyzer: Sendable {
    public let limits: Limits
    public let record: TrackRecord
    /// Cash plus the value of everything you hold.
    public let accountValue: Double
    /// Your own estimate that YES wins, by market ticker.
    public let yesEstimates: [String: Double]
    public let now: Date

    public init(limits: Limits = Limits(), record: TrackRecord = TrackRecord(settlements: []),
                accountValue: Double, yesEstimates: [String: Double] = [:], now: Date = Date()) {
        self.limits = limits
        self.record = record
        self.accountValue = accountValue
        self.yesEstimates = yesEstimates
        self.now = now
    }

    public func assess(_ trades: [Trade]) -> [Assessment] {
        var positions: [String: Position] = [:]
        var stakeByEvent: [String: Double] = [:]
        var tradesByEvent: [String: Int] = [:]
        for trade in trades {
            if case .position(let p) = trade.kind { positions[p.ticker] = p }
        }
        for trade in trades where !isClosing(trade, positions) {
            stakeByEvent[trade.eventTicker, default: 0] += stake(trade)
            tradesByEvent[trade.eventTicker, default: 0] += 1
        }

        return trades.map { trade in
            guard let market = trade.market else {
                return Assessment(
                    trade: trade, verdict: .waiting,
                    findings: [Finding(kind: .noMarketData, tone: .info, title: "No market data",
                                       detail: "Kalshi didn't return prices for this market, so it can't be judged right now.")],
                    marketChance: nil, sellNow: nil, profitNow: nil, breakEven: nil)
            }
            let eventStake = (tradesByEvent[trade.eventTicker] ?? 0) > 1 ? stakeByEvent[trade.eventTicker] : nil
            switch trade.kind {
            case .position(let position):
                return assess(position, trade, market, eventStake: eventStake)
            case .order(let order):
                return assess(order, trade, market, held: positions[order.ticker], eventStake: eventStake)
            }
        }
    }

    // MARK: Positions

    private func assess(_ position: Position, _ trade: Trade, _ market: Market, eventStake: Double?) -> Assessment {
        let side = position.side
        let chance = market.impliedChance(side)
        guard market.isTradable else {
            return Assessment(trade: trade, verdict: .waiting, findings: [notTrading],
                              marketChance: chance, sellNow: nil, profitNow: nil, breakEven: nil)
        }

        let sellNow = market.bid(side).map { bid in
            bid - trade.fees.taker(price: bid, count: position.count) / position.count
        }
        let estimate = sideEstimate(trade)
        var findings: [Finding] = []
        var youBackIt = false

        if let estimate, let sellNow {
            let edge = estimate - sellNow
            if edge <= -0.03 {
                findings.append(Finding(
                    kind: .yourNumber, tone: .bad, title: "Selling beats holding, by your number",
                    detail: "You put this at \(percent(estimate)). Selling now gets you \(cents(sellNow)) a contract after fees, which is more than \(percent(estimate)) is worth."))
            } else if edge >= 0.03 {
                youBackIt = true
                findings.append(Finding(
                    kind: .yourNumber, tone: .good, title: "Worth holding, by your number",
                    detail: "You put this at \(percent(estimate)). It only has to win \(percent(sellNow)) of the time to beat selling now."))
            } else {
                findings.append(Finding(
                    kind: .yourNumber, tone: .info, title: "Too close to call",
                    detail: "Your \(percent(estimate)) and the \(cents(sellNow)) you'd get for selling are about the same."))
            }
        }

        // A midpoint between far-apart quotes says little, so skip it when the book is wide open.
        if let chance, position.averagePrice > 0, market.spread(side) <= 0.10 {
            let move = chance - position.averagePrice
            if move <= -limits.badDrop || (position.averagePrice >= 0.10 && chance <= position.averagePrice / 2) {
                findings.append(Finding(
                    kind: .marketMove, tone: youBackIt ? .caution : .bad, title: "The market turned against this",
                    detail: "You paid \(cents(position.averagePrice)) and the market now gives it \(percent(chance)). What you've lost is gone either way, so keep it only if you think the real chance is above \(percent(sellNow ?? chance))."))
            } else if move <= -0.05 {
                findings.append(Finding(
                    kind: .marketMove, tone: .caution, title: "Slipping",
                    detail: "You paid \(cents(position.averagePrice)) and the market now gives it \(percent(chance))."))
            } else if move >= 0.05 {
                findings.append(Finding(
                    kind: .marketMove, tone: .good, title: "The market moved your way",
                    detail: "You paid \(cents(position.averagePrice)) and the market now gives it \(percent(chance))."))
            }
        }

        if let sellNow, sellNow >= 0.95, let resolves = market.resolves {
            let days = resolves.timeIntervalSince(now) / 86_400
            if days >= 7 {
                findings.append(Finding(
                    kind: .littleLeft, tone: youBackIt ? .info : .caution, title: "Little left to win",
                    detail: "You can have \(cents(sellNow)) now, or risk it for \(cents(1 - sellNow)) more over about \(Int(days.rounded())) days."))
            }
        }

        if market.bid(side) == nil {
            findings.append(Finding(
                kind: .noBuyers, tone: .caution, title: "Nobody is buying",
                detail: "There are no bids for your side right now, so you can't sell this at any price."))
        } else if market.spread(side) >= limits.wideSpread {
            findings.append(wideSpread(market, side))
        } else if market.bidSize(side) < position.count {
            findings.append(Finding(
                kind: .thinBook, tone: .info, title: "Only part would sell at this price",
                detail: "Buyers want \(number(market.bidSize(side))) contracts at the best price and you hold \(number(position.count))."))
        }

        findings += sizeFindings(trade, eventStake: eventStake)
        findings += recordFindings(trade, youBackIt: youBackIt)

        return Assessment(
            trade: trade, verdict: verdict(findings), findings: sorted(findings), marketChance: chance,
            sellNow: sellNow,
            profitNow: sellNow.map { $0 * position.count - position.cost + position.realized - position.feesPaid },
            breakEven: sellNow)
    }

    // MARK: Orders

    private func assess(_ order: Order, _ trade: Trade, _ market: Market, held: Position?, eventStake: Double?) -> Assessment {
        let side = order.side
        let chance = market.impliedChance(side)
        let feePerContract = order.remaining > 0
            ? trade.fees.maker(price: order.price, count: order.remaining) / order.remaining : 0
        let breakEven = order.price + feePerContract

        func result(_ verdict: Verdict, _ findings: [Finding], breakEven: Double?) -> Assessment {
            Assessment(trade: trade, verdict: verdict, findings: findings, marketChance: chance,
                       sellNow: nil, profitNow: nil, breakEven: breakEven)
        }

        guard market.isTradable else { return result(.waiting, [notTrading], breakEven: nil) }

        // Buying the other side of something you hold is how Kalshi records a sell.
        if let held, held.side != order.side {
            let sellPrice = 1 - order.price
            let extra = order.remaining - held.count
            if extra > 0.005 {
                return result(.watch, [Finding(
                    kind: .oversizedClose, tone: .caution, title: "Sells more than you hold",
                    detail: "This closes your \(number(held.count)) \(held.side.label) contracts, then opens a new \(order.side.label) bet with the other \(number(extra)).")],
                              breakEven: nil)
            }
            return result(.neutral, [Finding(
                kind: .closingOrder, tone: .info, title: "This closes a trade you hold",
                detail: "It sells \(number(order.remaining)) of your \(held.side.label) contracts at \(cents(sellPrice)). You paid \(cents(held.averagePrice)).")],
                          breakEven: nil)
        }

        var findings: [Finding] = []
        var youBackIt = false

        if let estimate = sideEstimate(trade) {
            let edge = estimate - breakEven
            if edge >= 0.03 {
                youBackIt = true
                findings.append(Finding(
                    kind: .yourNumber, tone: .good, title: "Good price, by your number",
                    detail: "You put this at \(percent(estimate)) and it needs \(percent(breakEven)) to break even."))
            } else if edge < 0 {
                findings.append(Finding(
                    kind: .yourNumber, tone: .bad, title: "Overpaying, by your number",
                    detail: "You put this at \(percent(estimate)) but it needs \(percent(breakEven)) to break even."))
            } else {
                findings.append(Finding(
                    kind: .yourNumber, tone: .info, title: "Barely worth it",
                    detail: "You put this at \(percent(estimate)) and it needs \(percent(breakEven)) to break even."))
            }
        }

        if order.price < 0.10 {
            findings.append(Finding(
                kind: .longShot, tone: youBackIt ? .info : .caution, title: "Long shot",
                detail: "Cheap contracts have won less often than their price suggests, according to a study of over 300,000 Kalshi contracts."))
        } else if order.price >= 0.95 {
            findings.append(Finding(
                kind: .riskyPayoff, tone: youBackIt ? .info : .caution, title: "Risks a lot to win a little",
                detail: "Each contract risks \(cents(order.price)) to win \(cents(1 - order.price)). One loss wipes out about \(Int((order.price / (1 - order.price)).rounded())) wins."))
        }

        if let bid = market.bid(side), bid - order.price >= 0.10 {
            findings.append(Finding(
                kind: .farFromMarket, tone: .caution, title: "Fills only if things go wrong",
                detail: "The best bid is \(cents(bid)) and this order is at \(cents(order.price)). It fills only after a big drop, which usually means bad news for your side."))
        }
        if market.spread(side) >= limits.wideSpread { findings.append(wideSpread(market, side)) }

        if let created = order.created, order.expires == nil {
            let days = now.timeIntervalSince(created) / 86_400
            if days >= 2 {
                findings.append(Finding(
                    kind: .staleOrder, tone: .caution, title: "Old order, no end date",
                    detail: "It has been open for \(Int(days)) days, and it can still fill at a price set back then."))
            }
        }

        findings += sizeFindings(trade, eventStake: eventStake)
        findings += recordFindings(trade, youBackIt: youBackIt)
        return result(verdict(findings), sorted(findings), breakEven: breakEven)
    }

    // MARK: Shared checks

    private var notTrading: Finding {
        Finding(kind: .notTrading, tone: .info, title: "Trading is stopped",
                detail: "This market is closed or paused, so there's nothing to change right now.")
    }

    private func wideSpread(_ market: Market, _ side: Side) -> Finding {
        Finding(kind: .wideSpread, tone: .caution, title: "Expensive to get out of",
                detail: "Buyers pay \(cents(market.bid(side) ?? 0)) and sellers want \(cents(market.ask(side) ?? 1)), so trading costs you the \(cents(market.spread(side))) gap.")
    }

    /// Money at risk now: sale value for a position, full cost for an order.
    private func stake(_ trade: Trade) -> Double {
        switch trade.kind {
        case .position(let p): return (trade.market?.impliedChance(p.side) ?? p.averagePrice) * p.count
        case .order(let o): return o.price * o.remaining
        }
    }

    private func isClosing(_ trade: Trade, _ positions: [String: Position]) -> Bool {
        guard case .order(let order) = trade.kind, let held = positions[order.ticker] else { return false }
        return held.side != order.side
    }

    private func sizeFindings(_ trade: Trade, eventStake: Double?) -> [Finding] {
        guard accountValue > 0, limits.maxShare > 0 else { return [] }
        let share = stake(trade) / accountValue
        if share > limits.maxShare {
            return [Finding(
                kind: .tooBig, tone: share > 2 * limits.maxShare ? .bad : .caution, title: "Too much on one trade",
                detail: "This is \(percent(share)) of your account. Your limit is \(percent(limits.maxShare)).")]
        }
        if let eventStake, eventStake / accountValue > limits.maxShare {
            return [Finding(
                kind: .eventTooBig, tone: .caution, title: "Too much on one event",
                detail: "Together, your trades on this event are \(percent(eventStake / accountValue)) of your account. Your limit is \(percent(limits.maxShare)).")]
        }
        return []
    }

    private func recordFindings(_ trade: Trade, youBackIt: Bool) -> [Finding] {
        var findings: [Finding] = []
        if let line = record.bySeries[trade.series] {
            findings += recordFinding(line, kind: .seriesRecord, what: "\(trade.series) markets", youBackIt: youBackIt)
        }
        if let line = record.byPrice[TrackRecord.priceBand(trade.price)] {
            // A price band covers unrelated bets, so only a clear losing record counts.
            if line.reading == .losing {
                findings += recordFinding(line, kind: .priceRecord, what: "bets priced \(line.id.lowercased())",
                                          youBackIt: true)
            }
        }
        return findings
    }

    private func recordFinding(_ line: RecordLine, kind: Finding.Kind, what: String, youBackIt: Bool) -> [Finding] {
        let result = "\(line.bets) settled bets, \(dollars(line.profit)) overall."
        switch line.reading {
        case .losing:
            return [Finding(kind: kind, tone: youBackIt ? .caution : .bad, title: "You lose on these",
                            detail: "Your record on \(what): \(result) That's worse than bad luck usually explains.")]
        case .leaningBad:
            return [Finding(kind: kind, tone: .caution, title: "Weak record on these",
                            detail: "Your record on \(what): \(result)")]
        case .winning, .leaningGood:
            return [Finding(kind: kind, tone: .good, title: "You do well on these",
                            detail: "Your record on \(what): \(result)")]
        case .neutral, .tooEarly:
            return []
        }
    }

    private func sideEstimate(_ trade: Trade) -> Double? {
        yesEstimates[trade.ticker].map { trade.side == .yes ? $0 : 1 - $0 }
    }

    /// One serious problem makes a trade bad, any caution means look at it, and
    /// "good" needs evidence for the trade, not just nothing against it.
    private func verdict(_ findings: [Finding]) -> Verdict {
        if findings.contains(where: { $0.tone == .bad }) { return .bad }
        if findings.contains(where: { $0.tone == .caution }) { return .watch }
        if findings.contains(where: { $0.tone == .good }) { return .good }
        return .neutral
    }

    private func sorted(_ findings: [Finding]) -> [Finding] {
        let order: [Finding.Tone] = [.bad, .caution, .good, .info]
        return order.flatMap { tone in findings.filter { $0.tone == tone } }
    }
}

// MARK: Formatting

public func cents(_ value: Double) -> String {
    let amount = (value * 1000).rounded() / 10
    return amount == amount.rounded() ? "\(Int(amount))¢" : String(format: "%.1f¢", amount)
}

public func percent(_ value: Double) -> String {
    let amount = value * 100
    if amount > 0 && amount < 1 { return "under 1%" }
    if amount > 99 && amount < 100 { return "over 99%" }
    return "\(Int(amount.rounded()))%"
}

public func dollars(_ value: Double) -> String {
    let rounded = (value * 100).rounded() / 100
    return (rounded < 0 ? "-$" : "$") + String(format: "%.2f", abs(rounded))
}

public func number(_ value: Double) -> String {
    value == value.rounded() ? String(Int(value)) : String(format: "%.2f", value)
}
