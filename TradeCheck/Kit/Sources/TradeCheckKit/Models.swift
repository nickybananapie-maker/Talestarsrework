import Foundation

/// Which way a bet points. Kalshi quotes everything from the YES side; the app
/// always shows prices for the side you are on.
public enum Side: String, Codable, Sendable {
    case yes, no
    public var opposite: Side { self == .yes ? .no : .yes }
    public var label: String { rawValue.uppercased() }
}

// Kalshi sends money and contract counts as strings ("0.5600", "10.00").
extension KeyedDecodingContainer {
    func fixedIfPresent(_ key: Key) throws -> Double? {
        if let text = try? decodeIfPresent(String.self, forKey: key) {
            return Double(text)
        }
        return try? decodeIfPresent(Double.self, forKey: key)
    }

    func fixed(_ key: Key) throws -> Double {
        guard let value = try fixedIfPresent(key) else {
            throw DecodingError.dataCorruptedError(
                forKey: key, in: self, debugDescription: "Expected a number for \(key.stringValue)")
        }
        return value
    }

    func dateIfPresent(_ key: Key) -> Date? {
        guard let text = try? decodeIfPresent(String.self, forKey: key) else { return nil }
        return KalshiDate.parse(text)
    }
}

public enum KalshiDate {
    public static func parse(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        // Drop fractional seconds: Kalshi sends anywhere from 0 to 9 digits.
        let trimmed = text.replacingOccurrences(
            of: #"\.\d+"#, with: "", options: .regularExpression)
        return formatter.date(from: trimmed)
    }

    public static func format(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}

public struct Balance: Decodable, Sendable {
    public let cash: Double
    public let positionsValue: Double
    public var total: Double { cash + positionsValue }

    enum CodingKeys: String, CodingKey {
        case balance, balanceDollars = "balance_dollars"
        case portfolioValue = "portfolio_value", portfolioValueDollars = "portfolio_value_dollars"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let dollars = try c.fixedIfPresent(.balanceDollars) {
            cash = dollars
        } else {
            cash = try c.fixed(.balance) / 100
        }
        if let dollars = try c.fixedIfPresent(.portfolioValueDollars) {
            positionsValue = dollars
        } else {
            positionsValue = (try c.fixedIfPresent(.portfolioValue) ?? 0) / 100
        }
    }

    public init(cash: Double, positionsValue: Double) {
        self.cash = cash
        self.positionsValue = positionsValue
    }
}

public struct Position: Decodable, Sendable, Equatable {
    public let ticker: String
    /// Positive is YES contracts, negative is NO contracts.
    public let signedCount: Double
    /// What the contracts you still hold cost you, before fees.
    public let cost: Double
    public let feesPaid: Double
    /// Profit already locked in on this market by earlier sales, before fees.
    public let realized: Double

    public var side: Side { signedCount >= 0 ? .yes : .no }
    public var count: Double { abs(signedCount) }
    public var averagePrice: Double { count > 0 ? cost / count : 0 }

    enum CodingKeys: String, CodingKey {
        case ticker, position = "position_fp"
        case exposure = "market_exposure_dollars", fees = "fees_paid_dollars"
        case realized = "realized_pnl_dollars"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ticker = try c.decode(String.self, forKey: .ticker)
        signedCount = try c.fixed(.position)
        cost = abs(try c.fixed(.exposure))
        feesPaid = try c.fixedIfPresent(.fees) ?? 0
        realized = try c.fixedIfPresent(.realized) ?? 0
    }

    public init(ticker: String, signedCount: Double, cost: Double, feesPaid: Double = 0, realized: Double = 0) {
        self.ticker = ticker
        self.signedCount = signedCount
        self.cost = cost
        self.feesPaid = feesPaid
        self.realized = realized
    }
}

public struct Order: Decodable, Sendable, Equatable {
    public let id: String
    public let ticker: String
    public let side: Side
    /// Limit price for `side`, in dollars per contract.
    public let price: Double
    public let remaining: Double
    public let created: Date?
    public let expires: Date?
    public let subaccount: Int?

    enum CodingKeys: String, CodingKey {
        case id = "order_id", ticker, side = "outcome_side"
        case yesPrice = "yes_price_dollars", noPrice = "no_price_dollars"
        case remaining = "remaining_count_fp"
        case created = "created_time", expires = "expiration_time"
        case subaccount = "subaccount_number"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        ticker = try c.decode(String.self, forKey: .ticker)
        side = try c.decode(Side.self, forKey: .side)
        price = try c.fixed(side == .yes ? .yesPrice : .noPrice)
        remaining = try c.fixed(.remaining)
        created = c.dateIfPresent(.created)
        expires = c.dateIfPresent(.expires)
        subaccount = try? c.decodeIfPresent(Int.self, forKey: .subaccount)
    }

    public init(id: String, ticker: String, side: Side, price: Double, remaining: Double,
                created: Date? = nil, expires: Date? = nil, subaccount: Int? = nil) {
        self.id = id
        self.ticker = ticker
        self.side = side
        self.price = price
        self.remaining = remaining
        self.created = created
        self.expires = expires
        self.subaccount = subaccount
    }
}

public struct Market: Decodable, Sendable, Equatable {
    public let ticker: String
    public let eventTicker: String
    public let title: String?
    public let outcome: String?
    public let status: String
    public let closeTime: Date?
    public let expectedExpiration: Date?
    public let yesBid: Double
    public let yesAsk: Double
    public let yesBidSize: Double
    public let yesAskSize: Double
    public let rules: String?

    enum CodingKeys: String, CodingKey {
        case ticker, eventTicker = "event_ticker", title, outcome = "yes_sub_title", status
        case closeTime = "close_time", expectedExpiration = "expected_expiration_time"
        case yesBid = "yes_bid_dollars", yesAsk = "yes_ask_dollars"
        case yesBidSize = "yes_bid_size_fp", yesAskSize = "yes_ask_size_fp"
        case rules = "rules_primary"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ticker = try c.decode(String.self, forKey: .ticker)
        eventTicker = try c.decode(String.self, forKey: .eventTicker)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        outcome = try? c.decodeIfPresent(String.self, forKey: .outcome)
        status = try c.decode(String.self, forKey: .status)
        closeTime = c.dateIfPresent(.closeTime)
        expectedExpiration = c.dateIfPresent(.expectedExpiration)
        yesBid = try c.fixedIfPresent(.yesBid) ?? 0
        yesAsk = try c.fixedIfPresent(.yesAsk) ?? 0
        yesBidSize = try c.fixedIfPresent(.yesBidSize) ?? 0
        yesAskSize = try c.fixedIfPresent(.yesAskSize) ?? 0
        rules = try? c.decodeIfPresent(String.self, forKey: .rules)
    }

    public init(ticker: String, eventTicker: String, title: String? = nil, outcome: String? = nil,
                status: String = "active", closeTime: Date? = nil, expectedExpiration: Date? = nil,
                yesBid: Double, yesAsk: Double, yesBidSize: Double = 1000, yesAskSize: Double = 1000,
                rules: String? = nil) {
        self.ticker = ticker
        self.eventTicker = eventTicker
        self.title = title
        self.outcome = outcome
        self.status = status
        self.closeTime = closeTime
        self.expectedExpiration = expectedExpiration
        self.yesBid = yesBid
        self.yesAsk = yesAsk
        self.yesBidSize = yesBidSize
        self.yesAskSize = yesAskSize
        self.rules = rules
    }

    public var isTradable: Bool { status == "active" || status == "open" }

    /// When the bet should pay out, using the expected date when Kalshi gives one.
    public var resolves: Date? { expectedExpiration ?? closeTime }

    /// Best price someone will pay for `side`, or nil when nobody is bidding.
    public func bid(_ side: Side) -> Double? {
        let price = side == .yes ? yesBid : (yesAsk > 0 ? 1 - yesAsk : 0)
        return price > 0.00001 ? price : nil
    }

    /// Best price you could buy `side` at, or nil when nobody is offering.
    public func ask(_ side: Side) -> Double? {
        guard let other = bid(side.opposite) else { return nil }
        return 1 - other
    }

    /// Contracts wanted at the best bid for `side`.
    public func bidSize(_ side: Side) -> Double { side == .yes ? yesBidSize : yesAskSize }

    public func spread(_ side: Side) -> Double { (ask(side) ?? 1) - (bid(side) ?? 0) }

    /// The market's own estimate of the chance `side` wins: halfway between bid
    /// and ask. Nil when nobody is quoting at all.
    public func impliedChance(_ side: Side) -> Double? {
        if bid(side) == nil && ask(side) == nil { return nil }
        return ((bid(side) ?? 0) + (ask(side) ?? 1)) / 2
    }
}

public struct Event: Decodable, Sendable, Equatable {
    public let ticker: String
    public let seriesTicker: String
    public let title: String
    /// Often a short name with the date, like "NE vs NYJ (Dec 27)".
    public let subtitle: String?
    public let feeType: String?
    public let feeMultiplier: Double?

    enum CodingKeys: String, CodingKey {
        case ticker = "event_ticker", seriesTicker = "series_ticker", title, subtitle = "sub_title"
        case feeType = "fee_type_override", feeMultiplier = "fee_multiplier_override"
    }

    public init(ticker: String, seriesTicker: String, title: String, subtitle: String? = nil,
                feeType: String? = nil, feeMultiplier: Double? = nil) {
        self.ticker = ticker
        self.seriesTicker = seriesTicker
        self.title = title
        self.subtitle = subtitle
        self.feeType = feeType
        self.feeMultiplier = feeMultiplier
    }
}

public struct Series: Decodable, Sendable, Equatable {
    public let ticker: String
    public let title: String
    public let feeType: String?
    public let feeMultiplier: Double?

    enum CodingKeys: String, CodingKey {
        case ticker, title, feeType = "fee_type", feeMultiplier = "fee_multiplier"
    }

    public init(ticker: String, title: String, feeType: String? = nil, feeMultiplier: Double? = nil) {
        self.ticker = ticker
        self.title = title
        self.feeType = feeType
        self.feeMultiplier = feeMultiplier
    }

    /// Every Kalshi ticker starts with its series ("KXHIGHNY-26DEC22-T40").
    public static func ticker(fromEvent eventTicker: String) -> String {
        String(eventTicker.prefix { $0 != "-" })
    }
}

public struct Settlement: Decodable, Sendable, Equatable {
    public let ticker: String
    public let eventTicker: String
    public let yesCount: Double
    public let noCount: Double
    public let yesCost: Double
    public let noCost: Double
    public let revenue: Double
    public let fees: Double
    public let settled: Date?

    enum CodingKeys: String, CodingKey {
        case ticker, eventTicker = "event_ticker"
        case yesCount = "yes_count_fp", noCount = "no_count_fp"
        case yesCost = "yes_total_cost_dollars", noCost = "no_total_cost_dollars"
        case revenueDollars = "revenue_dollars", revenueCents = "revenue"
        case fees = "fee_cost", settled = "settled_time"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ticker = try c.decode(String.self, forKey: .ticker)
        eventTicker = try c.decode(String.self, forKey: .eventTicker)
        yesCount = try c.fixed(.yesCount)
        noCount = try c.fixed(.noCount)
        yesCost = try c.fixed(.yesCost)
        noCost = try c.fixed(.noCost)
        if let dollars = try c.fixedIfPresent(.revenueDollars) {
            revenue = dollars
        } else {
            revenue = try c.fixed(.revenueCents) / 100
        }
        fees = try c.fixedIfPresent(.fees) ?? 0
        settled = c.dateIfPresent(.settled)
    }

    public init(ticker: String, eventTicker: String, yesCount: Double = 0, noCount: Double = 0,
                yesCost: Double = 0, noCost: Double = 0, revenue: Double, fees: Double = 0,
                settled: Date? = nil) {
        self.ticker = ticker
        self.eventTicker = eventTicker
        self.yesCount = yesCount
        self.noCount = noCount
        self.yesCost = yesCost
        self.noCost = noCost
        self.revenue = revenue
        self.fees = fees
        self.settled = settled
    }
}
