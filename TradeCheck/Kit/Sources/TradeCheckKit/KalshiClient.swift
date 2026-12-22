import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public protocol RequestSigner: Sendable {
    var keyID: String { get }
    func sign(_ message: Data) throws -> Data
}

public enum KalshiEnvironment: String, Codable, Sendable, CaseIterable {
    case production, demo

    public var baseURL: URL {
        switch self {
        case .production: return URL(string: "https://external-api.kalshi.com/trade-api/v2")!
        case .demo: return URL(string: "https://external-api.demo.kalshi.co/trade-api/v2")!
        }
    }
}

public enum KalshiError: LocalizedError, Equatable {
    case badKey, notAllowed, busy, unconfirmed
    case server(status: Int, message: String)
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .badKey:
            return "Kalshi rejected the key. Check that the key ID matches the private key, that it's for the right account type, and that your phone's clock is set automatically."
        case .notAllowed:
            return "Your Kalshi key isn't allowed to do that. Removing trades needs a key with trading permission."
        case .busy: return "Kalshi is getting too many requests. Wait a few seconds and try again."
        case .unconfirmed:
            return "The connection dropped before Kalshi answered, so this may or may not have gone through. Refresh and check before trying again."
        case .server(let status, let message): return "Kalshi said: \(message) (\(status))"
        case .unreadable: return "Kalshi sent back something the app couldn't read. The app may need an update."
        }
    }
}

/// What happened when you closed a position.
public struct CloseResult: Sendable, Equatable {
    public let filled: Double
    public let averagePrice: Double?
}

public struct KalshiClient: Sendable {
    let baseURL: URL
    let signer: RequestSigner
    let transport: HTTPTransport
    let now: @Sendable () -> Date

    public init(environment: KalshiEnvironment, signer: RequestSigner, transport: HTTPTransport,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.baseURL = environment.baseURL
        self.signer = signer
        self.transport = transport
        self.now = now
    }

    // MARK: Reading

    public func balance() async throws -> Balance { try await get("/portfolio/balance") }

    public func positions() async throws -> [Position] {
        struct Page: Decodable, CursorPage {
            let cursor: String?
            let items: [Position]
            enum CodingKeys: String, CodingKey { case cursor, items = "market_positions" }
        }
        let query = [URLQueryItem(name: "count_filter", value: "position")]
        return try await pages(Page.self, "/portfolio/positions", query).filter { $0.count > 0 }
    }

    public func restingOrders() async throws -> [Order] {
        struct Page: Decodable, CursorPage {
            let cursor: String?
            let items: [Order]
            enum CodingKeys: String, CodingKey { case cursor, items = "orders" }
        }
        let query = [URLQueryItem(name: "status", value: "resting")]
        return try await pages(Page.self, "/portfolio/orders", query).filter { $0.remaining > 0 }
    }

    public func settlements(maxPages: Int = 20) async throws -> [Settlement] {
        struct Page: Decodable, CursorPage {
            let cursor: String?
            let items: [Settlement]
            enum CodingKeys: String, CodingKey { case cursor, items = "settlements" }
        }
        return try await pages(Page.self, "/portfolio/settlements", [], maxPages: maxPages)
    }

    public func markets(_ tickers: [String]) async throws -> [Market] {
        struct Page: Decodable { let markets: [Market] }
        var result: [Market] = []
        // With only `tickers` set, Kalshi returns every match at once and ignores paging.
        for batch in Self.batches(tickers, of: 40) {
            let query = [URLQueryItem(name: "tickers", value: batch.joined(separator: ","))]
            let page: Page = try await get("/markets", query)
            result += page.markets
        }
        return result
    }

    public func events(_ tickers: [String]) async throws -> [Event] {
        struct Page: Decodable { let events: [Event] }
        var result: [Event] = []
        for batch in Self.batches(tickers, of: 40) {
            let query = [URLQueryItem(name: "tickers", value: batch.joined(separator: ","))]
            let page: Page = try await get("/events", query)
            result += page.events
        }
        return result
    }

    public func series(_ ticker: String) async throws -> Series {
        struct Page: Decodable { let series: Series }
        let page: Page = try await get("/series/\(ticker)")
        return page.series
    }

    // MARK: Removing trades

    public func cancel(_ order: Order) async throws {
        var query = [URLQueryItem(name: "market_ticker", value: order.ticker)]
        if let subaccount = order.subaccount, subaccount != 0 {
            query.append(URLQueryItem(name: "subaccount", value: String(subaccount)))
        }
        _ = try await write("DELETE", "/portfolio/events/orders/\(order.id)", query, body: nil)
    }

    /// Sells a position at `price` or better, right away. Whatever can't fill
    /// immediately is dropped, and it can never sell more than you hold.
    public func close(_ position: Position, price: Double) async throws -> CloseResult {
        struct Response: Decodable {
            let filled: Double
            let average: Double?
            enum CodingKeys: String, CodingKey { case filled = "fill_count", average = "average_fill_price" }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                filled = try c.fixed(.filled)
                average = try c.fixedIfPresent(.average)
            }
        }
        // Everything is quoted from the YES side: selling YES is an ask, and
        // selling NO at 30¢ is a YES bid at 70¢.
        let isYes = position.side == .yes
        let yesPrice = isYes ? price : 1 - price
        let body: [String: Any] = [
            "ticker": position.ticker,
            "client_order_id": UUID().uuidString,
            "side": isYes ? "ask" : "bid",
            "count": String(format: "%.2f", position.count),
            "price": String(format: "%.4f", yesPrice),
            "time_in_force": "immediate_or_cancel",
            "reduce_only": true,
            "self_trade_prevention_type": "taker_at_cross",
        ]
        let data = try await write("POST", "/portfolio/events/orders", [],
                                   body: JSONSerialization.data(withJSONObject: body, options: .sortedKeys))
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw KalshiError.unconfirmed
        }
        return CloseResult(
            filled: response.filled,
            averagePrice: response.average.map { isYes ? $0 : 1 - $0 })
    }

    // MARK: Requests

    private func pages<P: Decodable & CursorPage>(
        _ type: P.Type, _ path: String, _ query: [URLQueryItem], maxPages: Int = 50
    ) async throws -> [P.Item] {
        var items: [P.Item] = []
        var cursor: String?
        for _ in 0..<maxPages {
            var query = query + [URLQueryItem(name: "limit", value: "100")]
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
            let page: P = try await get(path, query)
            items += page.items
            guard let next = page.cursor, !next.isEmpty, next != cursor else { break }
            cursor = next
        }
        return items
    }

    private func get<T: Decodable>(_ path: String, _ query: [URLQueryItem] = []) async throws -> T {
        var attempt = 0
        while true {
            do {
                let data = try await send(try request("GET", path, query, body: nil))
                do { return try JSONDecoder().decode(T.self, from: data) } catch { throw KalshiError.unreadable }
            } catch let limit as RateLimited {
                attempt += 1
                guard attempt <= 5 else { throw KalshiError.busy }
                try await Task.sleep(nanoseconds: UInt64(limit.wait * 1_000_000_000))
            }
        }
    }

    /// Never retried: repeating a trade that already went through costs money.
    private func write(_ method: String, _ path: String, _ query: [URLQueryItem], body: Data?) async throws -> Data {
        let request = try request(method, path, query, body: body)
        do {
            return try await send(request)
        } catch is RateLimited {
            throw KalshiError.busy
        } catch let error as KalshiError {
            if case .server(let status, _) = error, status >= 500 { throw KalshiError.unconfirmed }
            throw error
        } catch {
            throw KalshiError.unconfirmed
        }
    }

    func request(_ method: String, _ path: String, _ query: [URLQueryItem], body: Data?) throws -> URLRequest {
        var parts = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query }
        var request = URLRequest(url: parts.url!, timeoutInterval: 20)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }

        // Kalshi signs timestamp + method + path, without the query string.
        let timestamp = String(Int(now().timeIntervalSince1970 * 1000))
        let signature = try signer.sign(Data((timestamp + method + parts.percentEncodedPath).utf8))
        request.setValue(signer.keyID, forHTTPHeaderField: "KALSHI-ACCESS-KEY")
        request.setValue(timestamp, forHTTPHeaderField: "KALSHI-ACCESS-TIMESTAMP")
        request.setValue(signature.base64EncodedString(), forHTTPHeaderField: "KALSHI-ACCESS-SIGNATURE")
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await transport.send(request)
        switch response.statusCode {
        case 200..<300: return data
        case 401: throw KalshiError.badKey
        case 403: throw KalshiError.notAllowed
        case 429:
            // Kalshi says how many seconds until the request would fit.
            let reset = response.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(Double.init) ?? 1
            throw RateLimited(wait: min(max(reset, 0.1), 5) + Double.random(in: 0...0.2))
        default: throw KalshiError.server(status: response.statusCode, message: Self.message(in: data))
        }
    }

    private static func message(in data: Data) -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "no details" }
        let error = json["error"] as? [String: Any] ?? json
        return error["message"] as? String ?? error["code"] as? String ?? "no details"
    }

    private static func batches(_ items: [String], of size: Int) -> [[String]] {
        stride(from: 0, to: items.count, by: size).map { Array(items[$0..<min($0 + size, items.count)]) }
    }
}

private struct RateLimited: Error {
    let wait: Double
}

private protocol CursorPage {
    associatedtype Item
    var cursor: String? { get }
    var items: [Item] { get }
}
