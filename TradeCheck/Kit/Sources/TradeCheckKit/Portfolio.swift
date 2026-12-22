import Foundation

/// Everything the app needs to judge your trades, loaded in one go.
public struct Portfolio: Sendable {
    public let balance: Balance
    public let trades: [Trade]
    public let record: TrackRecord
    /// Set when past bets couldn't be loaded. Verdicts still work without them.
    public let recordProblem: String?
    public let loaded: Date

    public static func load(from client: KalshiClient, now: Date = Date()) async throws -> Portfolio {
        async let balance = client.balance()
        async let positions = client.positions()
        async let orders = client.restingOrders()

        let kinds = try await positions.map(Trade.Kind.position) + orders.map(Trade.Kind.order)
        let tickers = Set(kinds.map { Trade(kind: $0, market: nil).ticker }).sorted()
        let markets = Dictionary(try await client.markets(tickers).map { ($0.ticker, $0) }) { a, _ in a }
        let eventTickers = Set(markets.values.map(\.eventTicker)).sorted()

        // Titles and fee tables are nice to have. Losing them shouldn't hide your trades.
        let events = Dictionary(((try? await client.events(eventTickers)) ?? []).map { ($0.ticker, $0) }) { a, _ in a }
        var series: [String: Series] = [:]
        for ticker in Set(eventTickers.map { events[$0]?.seriesTicker ?? Series.ticker(fromEvent: $0) }).sorted() {
            series[ticker] = try? await client.series(ticker)
        }

        var record = TrackRecord(settlements: [])
        var problem: String?
        do {
            record = TrackRecord(settlements: try await client.settlements())
        } catch {
            problem = error.localizedDescription
        }

        let trades = kinds.map { kind -> Trade in
            let market = markets[Trade(kind: kind, market: nil).ticker]
            let event = market.flatMap { events[$0.eventTicker] }
            let parent = market.flatMap { series[event?.seriesTicker ?? Series.ticker(fromEvent: $0.eventTicker)] }
            let fees = FeeSchedule(type: event?.feeType ?? parent?.feeType,
                                   multiplier: event?.feeMultiplier ?? parent?.feeMultiplier)
            return Trade(kind: kind, market: market, event: event, fees: fees)
        }
        return Portfolio(balance: try await balance, trades: trades, record: record,
                         recordProblem: problem, loaded: now)
    }
}
