import Foundation
import TradeCheckKit

struct URLSessionTransport: HTTPTransport {
    // Ephemeral, so account data is never written to a disk cache.
    private static let session = URLSession(configuration: .ephemeral)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

@MainActor
final class AppModel: ObservableObject {
    enum Source: Equatable { case none, sample, live(KalshiEnvironment) }

    @Published private(set) var source: Source = .none
    @Published private(set) var portfolio: Portfolio?
    @Published private(set) var assessments: [Assessment] = []
    @Published private(set) var isLoading = false
    @Published private(set) var problem: String?

    /// Your own chance that YES wins, by market.
    @Published private(set) var estimates: [String: Double] { didSet { save(estimates, "estimates"); assess() } }
    @Published var limits: Limits { didSet { save(limits, "limits"); assess() } }
    @Published var allowsRemoving: Bool { didSet { defaults.set(allowsRemoving, forKey: "allowsRemoving") } }

    private var client: KalshiClient?
    private let defaults = UserDefaults.standard

    init() {
        estimates = Self.read("estimates") ?? [:]
        limits = Self.read("limits") ?? Limits()
        allowsRemoving = UserDefaults.standard.bool(forKey: "allowsRemoving")

        if UserDefaults.standard.bool(forKey: "sample") {
            useSample()
        } else if let saved = KeyStore.load(), let signer = try? KeySigner(keyID: saved.keyID, pem: saved.pem) {
            client = KalshiClient(environment: saved.environment, signer: signer, transport: URLSessionTransport())
            source = .live(saved.environment)
        }
    }

    var canRemove: Bool {
        if case .live = source { return allowsRemoving }
        return false
    }

    // MARK: Connecting

    /// Checks the key with Kalshi before saving it.
    func connect(keyID: String, pem: String, environment: KalshiEnvironment) async throws {
        let signer = try KeySigner(keyID: keyID, pem: pem)
        let candidate = KalshiClient(environment: environment, signer: signer, transport: URLSessionTransport())
        _ = try await candidate.balance()
        try KeyStore.save(.init(keyID: signer.keyID, pem: pem, environment: environment))
        reset()
        client = candidate
        source = .live(environment)
    }

    func useSample() {
        reset()
        client = KalshiClient(environment: .demo, signer: SampleSigner(), transport: SampleTransport())
        source = .sample
    }

    func disconnect() {
        if case .live = source {
            KeyStore.delete()
            estimates = [:]
            allowsRemoving = false
        }
        reset()
        client = nil
        source = .none
    }

    private func reset() {
        portfolio = nil
        assessments = []
        problem = nil
    }

    // MARK: Trades

    func refresh() async {
        guard let client, !isLoading else { return }
        let startedFor = source
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await Portfolio.load(from: client)
            guard source == startedFor else { return }
            portfolio = loaded
            problem = nil
            assess()
        } catch is CancellationError {
        } catch {
            if source == startedFor { problem = error.localizedDescription }
        }
    }

    func estimate(for trade: Trade) -> Double? {
        estimates[trade.ticker].map { trade.side == .yes ? $0 : 1 - $0 }
    }

    func setEstimate(_ chance: Double?, for trade: Trade) {
        estimates[trade.ticker] = chance.map { trade.side == .yes ? $0 : 1 - $0 }
    }

    /// Cancels an order or sells a position, and says what happened.
    func remove(_ assessment: Assessment) async -> String {
        guard canRemove, let client else { return "Removing trades is turned off." }
        let message: String
        do {
            switch assessment.trade.kind {
            case .order(let order):
                try await client.cancel(order)
                message = "Order canceled."
            case .position(let position):
                guard let price = assessment.trade.market?.bid(position.side) else {
                    return "Nobody is buying right now, so there's no price to sell at."
                }
                let result = try await client.close(position, price: price)
                if result.filled <= 0 {
                    message = "Nothing sold. The price moved below \(cents(price)) first."
                } else {
                    let average = result.averagePrice.map { " at \(cents($0))" } ?? ""
                    let rest = position.count - result.filled
                    message = "Sold \(number(result.filled)) contracts\(average)."
                        + (rest > 0.005 ? " You still hold \(number(rest))." : "")
                }
            }
        } catch {
            await refresh()
            return error.localizedDescription
        }
        await refresh()
        return message
    }

    private func assess() {
        guard let portfolio else { return }
        assessments = Analyzer(limits: limits, record: portfolio.record, accountValue: portfolio.balance.total,
                               yesEstimates: estimates).assess(portfolio.trades)
    }

    // MARK: Saved settings

    private func save<T: Encodable>(_ value: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func read<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
