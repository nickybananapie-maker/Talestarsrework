import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import TradeCheckKit

final class FakeTransport: HTTPTransport, @unchecked Sendable {
    var requests: [URLRequest] = []
    var replies: [(Int, String)]
    var failure: Error?

    init(_ replies: (Int, String)...) { self.replies = replies }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        if let failure { throw failure }
        let (status, body) = replies.count > 1 ? replies.removeFirst() : replies[0]
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

final class EchoSigner: RequestSigner, @unchecked Sendable {
    let keyID = "key-1"
    func sign(_ message: Data) throws -> Data { message }
}

final class ClientTests: XCTestCase {
    func client(_ transport: HTTPTransport) -> KalshiClient {
        KalshiClient(environment: .production, signer: EchoSigner(), transport: transport,
                     now: { Date(timeIntervalSince1970: 1_800_000_000.123) })
    }

    func signed(_ request: URLRequest) -> String {
        String(decoding: Data(base64Encoded: request.value(forHTTPHeaderField: "KALSHI-ACCESS-SIGNATURE")!)!, as: UTF8.self)
    }

    func testSignsFullPathWithoutQuery() async throws {
        let transport = FakeTransport((200, #"{"markets":[]}"#))
        _ = try await client(transport).markets(["KXA-1-X", "KXB-1-Y"])
        let request = transport.requests[0]
        XCTAssertEqual(request.url!.absoluteString,
                       "https://external-api.kalshi.com/trade-api/v2/markets?tickers=KXA-1-X,KXB-1-Y")
        XCTAssertEqual(signed(request), "1800000000123GET/trade-api/v2/markets")
        XCTAssertEqual(request.value(forHTTPHeaderField: "KALSHI-ACCESS-KEY"), "key-1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "KALSHI-ACCESS-TIMESTAMP"), "1800000000123")
    }

    func testFollowsCursorAndSkipsEmptyPositions() async throws {
        let transport = FakeTransport(
            (200, #"{"cursor":"p2","market_positions":[{"ticker":"A","position_fp":"5.00","market_exposure_dollars":"2.5000","fees_paid_dollars":"0.1"}]}"#),
            (200, #"{"cursor":"","market_positions":[{"ticker":"B","position_fp":"-3.50","market_exposure_dollars":"1.7500"},{"ticker":"C","position_fp":"0.00","market_exposure_dollars":"0"}]}"#))
        let positions = try await client(transport).positions()
        XCTAssertEqual(positions.map(\.ticker), ["A", "B"])
        XCTAssertEqual(positions[1].side, .no)
        XCTAssertEqual(positions[1].count, 3.5)
        XCTAssertEqual(positions[1].averagePrice, 0.5)
        XCTAssertTrue(transport.requests[1].url!.query!.contains("cursor=p2"))
    }

    func testOrderUsesThePriceOfItsOwnSide() async throws {
        let json = #"{"cursor":"","orders":[{"order_id":"1","ticker":"A","outcome_side":"no","yes_price_dollars":"0.7000","no_price_dollars":"0.3000","remaining_count_fp":"4.00","created_time":"2026-12-20T10:11:12.123456Z"}]}"#
        let orders = try await client(FakeTransport((200, json))).restingOrders()
        XCTAssertEqual(orders[0].price, 0.3)
        XCTAssertEqual(orders[0].created, KalshiDate.parse("2026-12-20T10:11:12Z"))
    }

    func body(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
    }

    func testClosingYesSellsOnTheYesBook() async throws {
        let transport = FakeTransport((201, #"{"order_id":"1","fill_count":"8.00","remaining_count":"0.00","average_fill_price":"0.2200"}"#))
        let result = try await client(transport).close(Position(ticker: "A", signedCount: 10, cost: 5), price: 0.21)
        let sent = try body(transport.requests[0])
        XCTAssertEqual(transport.requests[0].httpMethod, "POST")
        XCTAssertEqual(sent["side"] as? String, "ask")
        XCTAssertEqual(sent["price"] as? String, "0.2100")
        XCTAssertEqual(sent["count"] as? String, "10.00")
        XCTAssertEqual(sent["reduce_only"] as? Bool, true)
        XCTAssertEqual(sent["time_in_force"] as? String, "immediate_or_cancel")
        XCTAssertEqual(result, CloseResult(filled: 8, averagePrice: 0.22))
    }

    func testClosingNoBuysYesAtTheMirrorPrice() async throws {
        let transport = FakeTransport((201, #"{"order_id":"1","fill_count":"10.00","remaining_count":"0.00","average_fill_price":"0.6500"}"#))
        let result = try await client(transport).close(Position(ticker: "A", signedCount: -10, cost: 5), price: 0.34)
        let sent = try body(transport.requests[0])
        XCTAssertEqual(sent["side"] as? String, "bid")
        XCTAssertEqual(sent["price"] as? String, "0.6600")
        XCTAssertEqual(result.averagePrice!, 0.35, accuracy: 1e-9)
    }

    func testCancelUsesTheCurrentEndpoint() async throws {
        let transport = FakeTransport((200, #"{"order_id":"abc","reduced_by":"4.00"}"#))
        try await client(transport).cancel(Order(id: "abc", ticker: "KXA-1", side: .yes, price: 0.5, remaining: 4, subaccount: 2))
        XCTAssertEqual(transport.requests[0].httpMethod, "DELETE")
        XCTAssertEqual(transport.requests[0].url!.absoluteString,
                       "https://external-api.kalshi.com/trade-api/v2/portfolio/events/orders/abc?market_ticker=KXA-1&subaccount=2")
    }

    func testTradesAreNeverRetried() async throws {
        let position = Position(ticker: "A", signedCount: 1, cost: 0.5)
        for (status, expected) in [(429, KalshiError.busy), (503, .unconfirmed), (403, .notAllowed)] {
            let transport = FakeTransport((status, "{}"))
            do {
                _ = try await client(transport).close(position, price: 0.5)
                XCTFail("Expected an error for \(status)")
            } catch { XCTAssertEqual(error as? KalshiError, expected) }
            XCTAssertEqual(transport.requests.count, 1)
        }
        let dropped = FakeTransport((200, "{}"))
        dropped.failure = URLError(.networkConnectionLost)
        do {
            _ = try await client(dropped).close(position, price: 0.5)
            XCTFail("Expected an error")
        } catch { XCTAssertEqual(error as? KalshiError, .unconfirmed) }
        XCTAssertEqual(dropped.requests.count, 1)
    }

    func testReadsRetryWhenBusyAndReportErrors() async throws {
        let busy = FakeTransport((429, "{}"), (200, #"{"balance_dollars":"10.50","portfolio_value_dollars":"4.50"}"#))
        let balance = try await client(busy).balance()
        XCTAssertEqual(balance.total, 15)
        do {
            _ = try await client(FakeTransport((401, "{}"))).balance()
            XCTFail("Expected an error")
        } catch { XCTAssertEqual(error as? KalshiError, .badKey) }
        do {
            _ = try await client(FakeTransport((400, #"{"error":{"code":"bad","message":"Nope"}}"#))).balance()
            XCTFail("Expected an error")
        } catch { XCTAssertEqual(error as? KalshiError, .server(status: 400, message: "Nope")) }
    }

    func testSampleAccountShowsEveryVerdict() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sample = KalshiClient(environment: .demo, signer: SampleSigner(), transport: SampleTransport(now: now))
        let portfolio = try await Portfolio.load(from: sample, now: now)
        XCTAssertNil(portfolio.recordProblem)
        XCTAssertEqual(portfolio.balance.total, 1000, accuracy: 1e-9)
        let results = Analyzer(record: portfolio.record, accountValue: portfolio.balance.total, now: now).assess(portfolio.trades)
        for result in results { print(result.trade.ticker, result.verdict, result.findings.map(\.kind)) }
        XCTAssertEqual(results.count, 7)
        XCTAssertEqual(Set(results.map(\.verdict)), Set(Verdict.allCases))
    }
}
