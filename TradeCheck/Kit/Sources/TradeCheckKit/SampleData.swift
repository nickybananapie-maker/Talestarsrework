import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A made-up account, served through the real client so the app can be tried
/// without a key. Nothing here touches the network.
public struct SampleTransport: HTTPTransport {
    let now: Date

    public init(now: Date = Date()) { self.now = now }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let path = url.path.components(separatedBy: "/trade-api/v2").last ?? ""
        let body: [String: Any]?
        switch path {
        case _ where request.httpMethod != "GET": body = nil
        case "/portfolio/balance":
            body = ["balance_dollars": "412.6500", "portfolio_value_dollars": "587.3500"]
        case "/portfolio/positions": body = ["cursor": "", "market_positions": positions]
        case "/portfolio/orders": body = ["cursor": "", "orders": orders]
        case "/portfolio/settlements": body = ["cursor": "", "settlements": settlements]
        case "/markets": body = ["cursor": "", "markets": markets]
        case "/events": body = ["cursor": "", "events": events]
        case _ where path.hasPrefix("/series/"):
            let ticker = String(path.dropFirst("/series/".count))
            body = ["series": ["ticker": ticker, "title": ticker, "fee_type": "quadratic", "fee_multiplier": 1]]
        default: body = nil
        }
        let status = body == nil ? 404 : 200
        let data = try JSONSerialization.data(withJSONObject: body ?? ["error": ["message": "Not part of the sample account"]])
        return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private func ahead(_ days: Double) -> String { KalshiDate.format(now.addingTimeInterval(days * 86_400)) }

    private var positions: [[String: Any]] {
        func position(_ ticker: String, _ count: String, _ cost: String) -> [String: Any] {
            ["ticker": ticker, "position_fp": count, "market_exposure_dollars": cost,
             "fees_paid_dollars": "0.4000", "realized_pnl_dollars": "0.0000"]
        }
        return [
            position("KXHIGHNY-S1-T44", "80.00", "36.8000"),
            position("KXNFLGAME-S1-BUF", "120.00", "62.4000"),
            position("KXFEDDECISION-S1-H0", "90.00", "85.5000"),
            position("KXRAINSEA-S1-Y", "-60.00", "33.0000"),
            position("KXTSAW-S1-A18", "40.00", "21.2000"),
        ]
    }

    private var orders: [[String: Any]] {
        func order(_ id: String, _ ticker: String, _ side: String, _ yes: String, _ no: String,
                   _ count: String, _ age: Double) -> [String: Any] {
            ["order_id": id, "ticker": ticker, "outcome_side": side, "yes_price_dollars": yes,
             "no_price_dollars": no, "remaining_count_fp": count, "created_time": ahead(-age), "status": "resting"]
        }
        return [
            order("sample-1", "KXBTCD-S1-T100", "yes", "0.4800", "0.5200", "50.00", 0.1),
            order("sample-2", "KXOSCARPIC-S1-A", "yes", "0.0600", "0.9400", "200.00", 5),
        ]
    }

    private var markets: [[String: Any]] {
        func market(_ ticker: String, _ title: String, _ outcome: String, _ bid: String, _ ask: String,
                    _ days: Double, status: String = "active", size: String = "850.00") -> [String: Any] {
            ["ticker": ticker, "event_ticker": ticker.components(separatedBy: "-").dropLast().joined(separator: "-"),
             "title": title, "yes_sub_title": outcome, "status": status, "yes_bid_dollars": bid,
             "yes_ask_dollars": ask, "yes_bid_size_fp": size, "yes_ask_size_fp": size,
             "close_time": ahead(days), "expected_expiration_time": ahead(days),
             "rules_primary": "This is a made-up market for the sample account."]
        }
        return [
            market("KXHIGHNY-S1-T44", "Highest temperature in NYC tomorrow?", "44° or above", "0.2100", "0.2300", 1),
            market("KXNFLGAME-S1-BUF", "Buffalo vs Miami winner?", "Buffalo", "0.6200", "0.6300", 3),
            market("KXFEDDECISION-S1-H0", "Fed decision at the next meeting?", "No change", "0.9600", "0.9700", 36),
            market("KXRAINSEA-S1-Y", "Rain in Seattle this weekend?", "Yes", "0.4400", "0.4600", 4),
            market("KXTSAW-S1-A18", "TSA check-ins this week?", "Above 18 million", "0.0000", "0.0000", -0.1, status: "closed"),
            market("KXBTCD-S1-T100", "Bitcoin price at 5pm?", "$100,000 or above", "0.4800", "0.5000", 0.2),
            market("KXOSCARPIC-S1-A", "Best Picture winner?", "The Long Winter", "0.0600", "0.0800", 75),
        ]
    }

    private var events: [[String: Any]] {
        markets.map { market in
            let event = market["event_ticker"] as! String
            return ["event_ticker": event, "series_ticker": Series.ticker(fromEvent: event), "title": market["title"]!]
        }
    }

    private var settlements: [[String: Any]] {
        // (series, bets, YES price in cents, wins)
        let history: [(String, Int, Int, Int)] = [
            ("KXBTCD", 60, 50, 19), ("KXNFLGAME", 30, 55, 21), ("KXHIGHNY", 24, 42, 10), ("KXRAINSEA", 8, 60, 5),
        ]
        return history.flatMap { series, bets, price, wins in
            (0..<bets).map { index -> [String: Any] in
                let won = index * wins / bets != (index + 1) * wins / bets
                let count = 20
                return ["ticker": "\(series)-P\(index)-A", "event_ticker": "\(series)-P\(index)",
                        "market_result": won ? "yes" : "no", "yes_count_fp": "\(count).00", "no_count_fp": "0.00",
                        "yes_total_cost_dollars": String(format: "%.4f", Double(count * price) / 100),
                        "no_total_cost_dollars": "0.0000", "revenue_dollars": won ? "\(count).0000" : "0.0000",
                        "fee_cost": "0.3500", "settled_time": ahead(-Double(index) - 1)]
            }
        }
    }
}

/// Stands in for a real key when showing the sample account.
public struct SampleSigner: RequestSigner {
    public let keyID = "sample"
    public init() {}
    public func sign(_ message: Data) throws -> Data { Data("sample".utf8) }
}
