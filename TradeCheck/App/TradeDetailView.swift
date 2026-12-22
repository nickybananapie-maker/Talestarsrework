import SwiftUI
import TradeCheckKit

struct TradeDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let id: String

    @State private var draft: Double?
    @State private var isConfirming = false
    @State private var isRemoving = false
    @State private var outcome: String?

    private var assessment: Assessment? { model.assessments.first { $0.id == id } }

    var body: some View {
        Group {
            if let assessment {
                List {
                    header(assessment)
                    reasons(assessment)
                    numbers(assessment)
                    if assessment.verdict != .waiting { yourNumber(assessment) }
                    actions(assessment)
                    if let rules = assessment.trade.market?.rules, !rules.isEmpty {
                        Section("How it's decided") { Text(rules).font(.subheadline) }
                    }
                }
            } else {
                Text("This trade is no longer open.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(assessment?.trade.isOrder == true ? "Order" : "Trade")
        .navigationBarTitleDisplayMode(.inline)
        .alert(outcome ?? "", isPresented: Binding(get: { outcome != nil }, set: { if !$0 { outcome = nil } })) {
            Button("OK") { if assessment == nil { dismiss() } }
        }
    }

    private func header(_ assessment: Assessment) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label(assessment.verdict.label, systemImage: assessment.verdict.symbol)
                    .font(.title2.bold())
                    .foregroundStyle(assessment.verdict.color)
                Text(assessment.trade.title).font(.headline)
                if let subtitle = assessment.trade.event?.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                Text("\(assessment.trade.pick), \(number(assessment.trade.count)) contracts")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private func reasons(_ assessment: Assessment) -> some View {
        Section("Why") {
            if assessment.findings.isEmpty {
                Text("Nothing stands out for or against this one. That isn't a sign it will win.")
                    .font(.subheadline)
            }
            ForEach(assessment.findings) { finding in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: finding.tone.symbol).foregroundStyle(finding.tone.verdict.color)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(finding.title).font(.subheadline.bold())
                        Text(finding.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func numbers(_ assessment: Assessment) -> some View {
        Section("Numbers") {
            row(assessment.trade.isOrder ? "Your price" : "You paid", cents(assessment.trade.price))
            if let chance = assessment.marketChance { row("Market's chance", percent(chance)) }
            if let sellNow = assessment.sellNow { row("Sell now, after fees", cents(sellNow)) }
            if let profit = assessment.profitNow { row("Total if you sell now", signedDollars(profit)) }
            if assessment.trade.isOrder, let breakEven = assessment.breakEven {
                row("Has to win", "\(percent(breakEven)) of the time")
            }
            if let date = assessment.trade.market?.resolves {
                row("Expected result", date.formatted(date: .abbreviated, time: .shortened))
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        LabeledContent(label) { Text(value).monospacedDigit() }
    }

    private func yourNumber(_ assessment: Assessment) -> some View {
        let trade = assessment.trade
        let saved = model.estimate(for: trade)
        let shown = draft ?? saved ?? assessment.marketChance ?? 0.5
        return Section {
            VStack(alignment: .leading) {
                Text(saved == nil && draft == nil ? "Drag to set your own chance" : "You say \(percent(shown))")
                    .font(.subheadline.monospacedDigit())
                Slider(value: Binding(get: { shown }, set: { draft = $0 }), in: 0.01...0.99, step: 0.01) { editing in
                    if !editing, let value = draft {
                        model.setEstimate(value, for: trade)
                        draft = nil
                    }
                }
                .accessibilityLabel("Your chance that \(trade.pick) wins")
                .accessibilityValue(percent(shown))
            }
            if saved != nil {
                Button("Clear my number") { model.setEstimate(nil, for: trade) }
            }
        } header: {
            Text("Your number")
        } footer: {
            Text("How likely do you think \(trade.pick) is? If you know something the market doesn't, this changes the verdict.")
        }
    }

    @ViewBuilder
    private func actions(_ assessment: Assessment) -> some View {
        let trade = assessment.trade
        let canAct = trade.isOrder || assessment.sellNow != nil
        Section {
            if model.canRemove && canAct {
                Button(role: .destructive) { isConfirming = true } label: {
                    HStack {
                        Text(trade.isOrder ? "Cancel this order" : "Sell all \(number(trade.count)) contracts")
                        if isRemoving { Spacer(); ProgressView() }
                    }
                }
                .disabled(isRemoving)
                .confirmationDialog(question(assessment), isPresented: $isConfirming, titleVisibility: .visible) {
                    Button(trade.isOrder ? "Cancel order" : "Sell now", role: .destructive) { remove(assessment) }
                    Button("Keep it", role: .cancel) {}
                }
            }
            if case .live(.production) = model.source,
               let url = URL(string: "https://kalshi.com/markets/\(trade.series.lowercased())") {
                Link("Open in Kalshi", destination: url)
            }
        } footer: {
            if !model.canRemove && canAct {
                Text(model.source == .sample
                     ? "Trades in the sample account can't be removed."
                     : "To cancel orders and sell from here, turn on removing trades in Settings.")
            }
        }
    }

    private func question(_ assessment: Assessment) -> String {
        let trade = assessment.trade
        if trade.isOrder {
            return "Cancel your order for \(number(trade.count)) \(trade.pick) at \(cents(trade.price))?"
        }
        guard let bid = trade.market?.bid(trade.side), let sellNow = assessment.sellNow, let profit = assessment.profitNow
        else { return "Sell this trade?" }
        return "Sell all \(number(trade.count)) \(trade.pick) at \(cents(bid)) or better? You'd get about \(dollars(sellNow * trade.count)) after fees, leaving you at \(signedDollars(profit)) on this market. This can't be undone."
    }

    private func remove(_ assessment: Assessment) {
        isRemoving = true
        Task {
            outcome = await model.remove(assessment)
            isRemoving = false
        }
    }
}
