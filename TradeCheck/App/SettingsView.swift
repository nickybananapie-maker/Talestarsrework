import SwiftUI
import TradeCheckKit

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var isConfirming = false

    var body: some View {
        NavigationStack {
            Form {
                if case .live = model.source {
                    Section {
                        Toggle("Remove trades from this app", isOn: $model.allowsRemoving)
                    } footer: {
                        Text("Adds buttons to cancel orders and sell positions. You confirm each one. Your key needs trading access.")
                    }
                }
                Section {
                    Stepper(value: $model.limits.maxShare, in: 0.01...0.50, step: 0.01) {
                        LabeledContent("Most on one trade", value: percent(model.limits.maxShare))
                    }
                    Stepper(value: $model.limits.badDrop, in: 0.05...0.50, step: 0.01) {
                        LabeledContent("Drop that makes it bad", value: cents(model.limits.badDrop))
                    }
                    Stepper(value: $model.limits.wideSpread, in: 0.02...0.30, step: 0.01) {
                        LabeledContent("Wide price gap", value: cents(model.limits.wideSpread))
                    }
                    Button("Reset to defaults") { model.limits = Limits() }
                        .disabled(model.limits == Limits())
                } header: {
                    Text("What counts as bad")
                } footer: {
                    Text("The share is of your whole account. The gap is between what buyers pay and what sellers want.")
                }
                Section {
                    LabeledContent("Connected to", value: sourceName)
                    if model.source == .sample {
                        Button("Leave the sample account") { model.disconnect() }
                    } else {
                        Button("Disconnect", role: .destructive) { isConfirming = true }
                            .confirmationDialog("Delete your Kalshi key from this device?", isPresented: $isConfirming,
                                                titleVisibility: .visible) {
                                Button("Delete key", role: .destructive) { model.disconnect() }
                            }
                    }
                } footer: {
                    Text("TradeCheck isn't made by Kalshi. Its verdicts come from prices, fees and your own results. They can be wrong, and they aren't financial advice.")
                }
            }
            .navigationTitle("Settings")
        }
    }

    private var sourceName: String {
        switch model.source {
        case .live(.production): return "Kalshi"
        case .live(.demo): return "Kalshi demo"
        case .sample: return "Sample account"
        case .none: return "Nothing"
        }
    }
}
