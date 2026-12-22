import XCTest
@testable import TradeCheckKit

final class AnalyzerTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func days(_ count: Double) -> Date { now.addingTimeInterval(count * 86_400) }

    func market(bid: Double, ask: Double, size: Double = 1000, status: String = "active",
                resolves: Double = 2, ticker: String = "KXA-1-X") -> Market {
        Market(ticker: ticker, eventTicker: ticker.split(separator: "-").dropLast().joined(separator: "-"),
               status: status, closeTime: days(resolves), yesBid: bid, yesAsk: ask,
               yesBidSize: size, yesAskSize: size)
    }

    func position(_ count: Double, paid: Double, _ market: Market) -> Trade {
        Trade(kind: .position(Position(ticker: market.ticker, signedCount: count, cost: abs(count) * paid)), market: market)
    }

    func order(_ side: Side, _ price: Double, _ count: Double = 10, _ market: Market,
               created: Date? = nil, expires: Date? = nil) -> Trade {
        Trade(kind: .order(Order(id: "o1", ticker: market.ticker, side: side, price: price, remaining: count,
                                 created: created, expires: expires)), market: market)
    }

    func assess(_ trades: Trade..., account: Double = 10_000, estimates: [String: Double] = [:],
                record: [Settlement] = []) -> Assessment {
        Analyzer(record: TrackRecord(settlements: record), accountValue: account, yesEstimates: estimates, now: now)
            .assess(trades)[0]
    }

    // MARK: Positions

    func testQuietPositionHasNoRedFlagsAndIsNotCalledGood() {
        let result = assess(position(10, paid: 0.50, market(bid: 0.49, ask: 0.51)))
        XCTAssertEqual(result.verdict, .neutral)
        XCTAssertEqual(result.findings, [])
    }

    func testBigDropIsBad() {
        let result = assess(position(10, paid: 0.46, market(bid: 0.21, ask: 0.23)))
        XCTAssertEqual(result.verdict, .bad)
        XCTAssertEqual(result.findings.first?.kind, .marketMove)
        // Sell at 21¢ less an 11.62¢ fee on ten contracts, against $4.60 paid.
        XCTAssertEqual(result.sellNow!, 0.19838, accuracy: 1e-9)
        XCTAssertEqual(result.profitNow!, 1.9838 - 4.60, accuracy: 1e-9)
    }

    func testResultCountsEarlierSalesAndFeesAlreadyPaid() {
        let m = market(bid: 0.21, ask: 0.23)
        let trade = Trade(kind: .position(Position(ticker: m.ticker, signedCount: 10, cost: 4.60, feesPaid: 0.30, realized: 1)), market: m)
        XCTAssertEqual(assess(trade).profitNow!, 1.9838 - 4.60 + 1 - 0.30, accuracy: 1e-9)
    }

    func testNoSidePositionReadsPricesFromTheNoSide() {
        // YES went from about 45¢ to 65¢, so NO bought at 55¢ is now worth about 35¢.
        let result = assess(position(-10, paid: 0.55, market(bid: 0.64, ask: 0.66)))
        XCTAssertEqual(result.marketChance!, 0.35, accuracy: 1e-9)
        XCTAssertEqual(result.sellNow!, 0.34 - 0.01571, accuracy: 1e-9)
        XCTAssertEqual(result.verdict, .bad)
    }

    func testMarketMovingYourWayIsGood() {
        XCTAssertEqual(assess(position(10, paid: 0.52, market(bid: 0.62, ask: 0.63))).verdict, .good)
        XCTAssertEqual(assess(position(-10, paid: 0.40, market(bid: 0.49, ask: 0.51))).verdict, .good)
    }

    func testWideQuotesDoNotCountAsAMove() {
        let result = assess(position(10, paid: 0.50, market(bid: 0.05, ask: 0.55)))
        XCTAssertFalse(result.findings.contains { $0.kind == .marketMove })
        XCTAssertEqual(result.findings.first?.kind, .wideSpread)
        XCTAssertEqual(result.verdict, .watch)
    }

    func testYourEstimateDecidesWhetherToHold() {
        let m = market(bid: 0.21, ask: 0.23)
        XCTAssertEqual(assess(position(10, paid: 0.22, m), estimates: [m.ticker: 0.10]).verdict, .bad)
        XCTAssertEqual(assess(position(10, paid: 0.22, m), estimates: [m.ticker: 0.40]).verdict, .good)
        // Believing in it softens a big drop to a warning instead of hiding it.
        XCTAssertEqual(assess(position(10, paid: 0.46, m), estimates: [m.ticker: 0.40]).verdict, .watch)
    }

    func testEstimateIsForYesAndFlipsForNo() {
        let m = market(bid: 0.49, ask: 0.51)
        XCTAssertEqual(assess(position(-10, paid: 0.50, m), estimates: [m.ticker: 0.20]).verdict, .good)
        XCTAssertEqual(assess(position(-10, paid: 0.50, m), estimates: [m.ticker: 0.80]).verdict, .bad)
    }

    func testLittleLeftToWinNeedsBothHighPriceAndTime() {
        let kinds = { (a: Assessment) in a.findings.map(\.kind) }
        XCTAssertTrue(kinds(assess(position(10, paid: 0.95, market(bid: 0.97, ask: 0.98, resolves: 36)))).contains(.littleLeft))
        XCTAssertFalse(kinds(assess(position(10, paid: 0.95, market(bid: 0.97, ask: 0.98, resolves: 1)))).contains(.littleLeft))
    }

    func testNoBuyersMeansNoSalePrice() {
        let result = assess(position(10, paid: 0.03, market(bid: 0, ask: 0.02)))
        XCTAssertNil(result.sellNow)
        XCTAssertNil(result.profitNow)
        XCTAssertTrue(result.findings.contains { $0.kind == .noBuyers })
    }

    func testClosedMarketWaits() {
        let result = assess(position(10, paid: 0.9, market(bid: 0.1, ask: 0.2, status: "closed")))
        XCTAssertEqual(result.verdict, .waiting)
        let missing = Trade(kind: .position(Position(ticker: "X", signedCount: 1, cost: 1)), market: nil)
        XCTAssertEqual(assess(missing).verdict, .waiting)
    }

    // MARK: Size

    func testSizeLimits() {
        let m = market(bid: 0.49, ask: 0.51)
        XCTAssertEqual(assess(position(10, paid: 0.5, m), account: 100).verdict, .neutral)
        XCTAssertEqual(assess(position(30, paid: 0.5, m), account: 100).verdict, .watch)
        XCTAssertEqual(assess(position(50, paid: 0.5, m), account: 100).verdict, .bad)
    }

    func testTradesOnOneEventAddUp() {
        let a = position(16, paid: 0.5, market(bid: 0.49, ask: 0.51, ticker: "KXA-1-X"))
        let b = position(16, paid: 0.5, market(bid: 0.49, ask: 0.51, ticker: "KXA-1-Y"))
        let other = position(16, paid: 0.5, market(bid: 0.49, ask: 0.51, ticker: "KXA-2-Y"))
        XCTAssertEqual(assess(a, b, account: 100).findings.map(\.kind), [.eventTooBig])
        XCTAssertEqual(assess(a, other, account: 100).verdict, .neutral)
    }

    // MARK: Orders

    func testOrderJudgedAgainstYourEstimate() {
        let m = market(bid: 0.48, ask: 0.50)
        XCTAssertEqual(assess(order(.yes, 0.48, 10, m), estimates: [m.ticker: 0.60]).verdict, .good)
        XCTAssertEqual(assess(order(.yes, 0.48, 10, m), estimates: [m.ticker: 0.40]).verdict, .bad)
        XCTAssertEqual(assess(order(.no, 0.50, 10, m), estimates: [m.ticker: 0.40]).verdict, .good)
    }

    func testOrderWarnings() {
        let m = market(bid: 0.48, ask: 0.50)
        let kinds = { (a: Assessment) in a.findings.map(\.kind) }
        XCTAssertEqual(kinds(assess(order(.yes, 0.30, 10, m))), [.farFromMarket])
        XCTAssertEqual(kinds(assess(order(.yes, 0.48, 10, m, created: days(-5)))), [.staleOrder])
        XCTAssertEqual(kinds(assess(order(.yes, 0.48, 10, m, created: days(-5), expires: days(1)))), [])
        XCTAssertEqual(kinds(assess(order(.yes, 0.06, 10, market(bid: 0.06, ask: 0.08)))), [.longShot])
        XCTAssertEqual(kinds(assess(order(.yes, 0.96, 10, market(bid: 0.96, ask: 0.97)))), [.riskyPayoff])
    }

    func testSellOrderIsRecognisedAndOversizedOneIsFlagged() {
        let m = market(bid: 0.48, ask: 0.50)
        let held = position(10, paid: 0.40, m)
        let analyzer = Analyzer(accountValue: 10_000, now: now)
        let full = analyzer.assess([held, order(.no, 0.40, 10, m)])[1]
        XCTAssertEqual(full.findings.map(\.kind), [.closingOrder])
        XCTAssertTrue(full.findings[0].detail.contains("60¢"))
        XCTAssertEqual(analyzer.assess([held, order(.no, 0.40, 15, m)])[1].findings.map(\.kind), [.oversizedClose])
    }

    // MARK: Track record

    func bets(_ series: String, _ count: Int, wins: Int, price: Double, sameEvent: Bool = false) -> [Settlement] {
        (0..<count).map { i in
            Settlement(ticker: "\(series)-\(i)-A", eventTicker: sameEvent ? "\(series)-0" : "\(series)-\(i)",
                       yesCount: 10, yesCost: 10 * price, revenue: i < wins ? 10 : 0, fees: 0.1)
        }
    }

    func testLosingRecordMakesNewTradesBad() {
        let trade = order(.yes, 0.48, 10, market(bid: 0.48, ask: 0.50))
        XCTAssertEqual(assess(trade, record: bets("KXA", 60, wins: 18, price: 0.5)).verdict, .bad)
        XCTAssertEqual(assess(trade, record: bets("KXA", 60, wins: 42, price: 0.5)).verdict, .good)
        XCTAssertEqual(assess(trade, record: bets("KXA", 60, wins: 30, price: 0.5)).verdict, .neutral)
        XCTAssertEqual(assess(trade, record: bets("KXOTHER", 60, wins: 42, price: 0.5)).verdict, .neutral)
    }

    func testAFewBetsOrOneBigEventProveNothing() {
        XCTAssertEqual(TrackRecord(settlements: bets("KXA", 9, wins: 0, price: 0.5)).overall.reading, .tooEarly)
        let oneEvent = TrackRecord(settlements: bets("KXA", 60, wins: 0, price: 0.5, sameEvent: true)).overall
        XCTAssertEqual(oneEvent.events, 1)
        XCTAssertEqual(oneEvent.reading, .tooEarly)
    }

    func testRecordTotalsAndClosedEarlyBets() {
        let settled = bets("KXA", 10, wins: 6, price: 0.5) + [
            Settlement(ticker: "KXA-99-A", eventTicker: "KXA-99", yesCount: 5, noCount: 5, yesCost: 2, noCost: 2, revenue: 0),
            Settlement(ticker: "KXA-98-A", eventTicker: "KXA-98", revenue: 0),
            Settlement(ticker: "KXA-97-A", eventTicker: "KXA-97", yesCount: 5, yesCost: 9, revenue: 5),
        ]
        let record = TrackRecord(settlements: settled)
        XCTAssertEqual(record.overall.bets, 10)
        XCTAssertEqual(record.overall.wins, 6)
        XCTAssertEqual(record.overall.profit, 60 - 50 - 1, accuracy: 1e-9)
        XCTAssertEqual(record.closedEarly, 3)
        XCTAssertEqual(record.priceLines.map(\.id), ["50–70¢"])
    }

    // MARK: Naming, fees and formatting

    func testEventTitleWinsOverAVagueMarketTitle() {
        let m = Market(ticker: "KXA-1-T", eventTicker: "KXA-1", title: "Game ends in a tie", yesBid: 0.1, yesAsk: 0.2)
        let kind = Trade.Kind.position(Position(ticker: m.ticker, signedCount: 1, cost: 0.1))
        let event = Event(ticker: "KXA-1", seriesTicker: "KXA", title: "New England vs New York J: Tie")
        XCTAssertEqual(Trade(kind: kind, market: m, event: event).title, "New England vs New York J: Tie")
        XCTAssertEqual(Trade(kind: kind, market: m).title, "Game ends in a tie")
    }

    func testFees() {
        XCTAssertEqual(FeeSchedule.standard.taker(price: 0.5, count: 100), 1.75, accuracy: 1e-9)
        XCTAssertEqual(FeeSchedule.standard.taker(price: 0.5, count: 1), 0.0175, accuracy: 1e-9)
        XCTAssertEqual(FeeSchedule.standard.maker(price: 0.5, count: 100), 0)
        let withMaker = FeeSchedule(type: "quadratic_with_maker_fees", multiplier: 2)
        XCTAssertEqual(withMaker.maker(price: 0.5, count: 100), 0.875, accuracy: 1e-9)
    }

    func testFormatting() {
        XCTAssertEqual(cents(0.48), "48¢")
        XCTAssertEqual(cents(0.198), "19.8¢")
        XCTAssertEqual(dollars(-2.624), "-$2.62")
        XCTAssertEqual(percent(0.004), "under 1%")
        XCTAssertEqual(number(12.5), "12.50")
    }
}
