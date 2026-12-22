import SwiftUI
import TradeCheckKit

extension Verdict {
    var color: Color {
        switch self {
        case .bad: return .red
        case .watch: return .orange
        case .good: return .green
        case .neutral, .waiting: return .secondary
        }
    }

    var symbol: String {
        switch self {
        case .bad: return "xmark.octagon.fill"
        case .watch: return "exclamationmark.triangle.fill"
        case .good: return "checkmark.circle.fill"
        case .neutral: return "circle.dashed"
        case .waiting: return "clock"
        }
    }
}

extension Finding.Tone {
    var verdict: Verdict {
        switch self {
        case .bad: return .bad
        case .caution: return .watch
        case .good: return .good
        case .info: return .neutral
        }
    }

    var symbol: String { self == .info ? "info.circle" : verdict.symbol }
}

extension Trade {
    /// "YES on Buffalo", or just "YES" when the outcome adds nothing.
    var pick: String {
        guard let outcome = market?.outcome, !outcome.isEmpty, outcome.lowercased() != "yes" else { return side.label }
        return "\(side.label) on \(outcome)"
    }
}

/// "+$4.20" or "-$4.20", so gain and loss never depend on color alone.
func signedDollars(_ value: Double) -> String {
    let text = dollars(value)
    return text.hasPrefix("-") || text == "$0.00" ? text : "+" + text
}

func gainColor(_ value: Double) -> Color {
    abs(value) < 0.005 ? .primary : (value > 0 ? .green : .red)
}
