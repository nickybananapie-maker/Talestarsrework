import SwiftUI
import TradeCheckKit

struct TradesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if model.source == .sample {
                    Label("Sample account. None of these trades are real.", systemImage: "theatermasks")
                        .font(.subheadline)
                }
                if let problem = model.problem {
                    Label(problem, systemImage: "wifi.exclamationmark")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                }
                if let portfolio = model.portfolio {
                    summary(portfolio)
                    if model.assessments.isEmpty {
                        Text("You have no open trades or orders.").foregroundStyle(.secondary)
                    }
                    ForEach(Verdict.allCases, id: \.self) { verdict in
                        section(verdict)
                    }
                }
            }
            .navigationTitle("Trades")
            .navigationDestination(for: String.self) { TradeDetailView(id: $0) }
            .refreshable { await model.refresh() }
            .overlay {
                if model.portfolio == nil && model.isLoading { ProgressView("Checking your trades") }
            }
            .onChange(of: model.assessments.isEmpty) { _ in openStartTrade() }
        }
    }

    private func summary(_ portfolio: Portfolio) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(headline).font(.title2.bold())
                Text("Account \(dollars(portfolio.balance.total)), with \(dollars(portfolio.balance.cash)) in cash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("Checked \(portfolio.loaded.formatted(date: .omitted, time: .shortened))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private var headline: String {
        let bad = model.assessments.filter { $0.verdict == .bad }.count
        let check = model.assessments.filter { $0.verdict == .watch }.count
        if bad == 0 && check == 0 { return "Nothing to remove" }
        let parts = [bad > 0 ? "\(bad) bad" : nil, check > 0 ? "\(check) to check" : nil]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder
    private func section(_ verdict: Verdict) -> some View {
        let items = model.assessments
            .filter { $0.verdict == verdict }
            .sorted { ($0.profitNow ?? 0) < ($1.profitNow ?? 0) }
        if !items.isEmpty {
            Section(verdict.label) {
                ForEach(items) { item in
                    NavigationLink(value: item.id) { TradeRow(assessment: item) }
                }
            }
        }
    }

    private func openStartTrade() {
        #if DEBUG
        // Lets the build take a screenshot of a trade's page.
        if let ticker = UserDefaults.standard.string(forKey: "startTrade"),
           let match = model.assessments.first(where: { $0.trade.ticker == ticker }) {
            path = [match.id]
        }
        #endif
    }
}

struct TradeRow: View {
    let assessment: Assessment

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: assessment.verdict.symbol)
                .foregroundStyle(assessment.verdict.color)
                .font(.title3)
                .accessibilityLabel(assessment.verdict.label)
            VStack(alignment: .leading, spacing: 3) {
                Text(assessment.trade.title).font(.headline).lineLimit(2)
                Text(position).font(.subheadline).foregroundStyle(.secondary)
                if let reason = assessment.findings.first {
                    Text(reason.title).font(.subheadline)
                }
            }
            Spacer(minLength: 8)
            if let profit = assessment.profitNow {
                Text(signedDollars(profit))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(gainColor(profit))
            } else if assessment.trade.isOrder {
                Text("Order").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var position: String {
        let trade = assessment.trade
        return "\(trade.pick), \(number(trade.count)) at \(cents(trade.price))"
    }
}
