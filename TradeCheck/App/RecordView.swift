import SwiftUI
import TradeCheckKit

struct RecordView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationStack {
            List {
                if model.source == .sample {
                    Label("Sample account. None of these bets are real.", systemImage: "theatermasks").font(.subheadline)
                }
                if let portfolio = model.portfolio {
                    if let problem = portfolio.recordProblem {
                        Label("Your past bets didn't load. \(problem)", systemImage: "wifi.exclamationmark")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    } else if portfolio.record.overall.bets == 0 {
                        Text("No settled bets yet. Once some finish, this shows which kinds make you money and which don't.")
                            .foregroundStyle(.secondary)
                    } else {
                        content(portfolio.record)
                    }
                }
            }
            .navigationTitle("Record")
            .refreshable { await model.refresh() }
            .overlay {
                if model.portfolio == nil && model.isLoading { ProgressView() }
            }
        }
    }

    @ViewBuilder
    private func content(_ record: TrackRecord) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(signedDollars(record.overall.profit))
                    .font(.title.bold().monospacedDigit())
                    .foregroundStyle(gainColor(record.overall.profit))
                Text("after fees, from \(record.overall.bets) settled bets on \(dollars(record.overall.staked)) staked")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        } footer: {
            if record.closedEarly > 0 {
                Text("Leaves out \(record.closedEarly) bets that were closed or hedged before the result.")
            }
        }
        Section("By market, biggest losses first") {
            ForEach(record.seriesWorstFirst) { RecordRow(line: $0) }
        }
        Section {
            ForEach(record.priceLines) { RecordRow(line: $0) }
        } header: {
            Text("By price paid")
        } footer: {
            Text("A label appears once a group covers 10 separate events and the result is hard to put down to luck. Past results don't promise future ones.")
        }
    }
}

struct RecordRow: View {
    let line: RecordLine

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(line.id).font(.headline)
                Text("Won \(line.wins) of \(line.bets)").font(.subheadline).foregroundStyle(.secondary)
                if let note { Label(note.text, systemImage: note.verdict.symbol).font(.subheadline).foregroundStyle(note.verdict.color) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(signedDollars(line.profit)).foregroundStyle(gainColor(line.profit))
                Text("\(line.roi >= 0 ? "+" : "")\(Int((line.roi * 100).rounded()))% return")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var note: (text: String, verdict: Verdict)? {
        switch line.reading {
        case .losing: return ("Losing", .bad)
        case .leaningBad: return ("Leaning bad", .watch)
        case .leaningGood: return ("Leaning good", .good)
        case .winning: return ("Winning", .good)
        case .neutral, .tooEarly: return nil
        }
    }
}
