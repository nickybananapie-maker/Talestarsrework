import SwiftUI
import TradeCheckKit
import UniformTypeIdentifiers

struct ConnectView: View {
    @EnvironmentObject private var model: AppModel
    @State private var keyID = ""
    @State private var pem = ""
    @State private var environment = KalshiEnvironment.production
    @State private var isImporting = false
    @State private var isConnecting = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("See which of your open Kalshi trades look good, which look bad, and why.")
                    Button("Try a sample account") { model.useSample() }
                }
                Section {
                    Text("1. Open [your Kalshi profile settings](https://kalshi.com/account/profile) and find API Keys.")
                    Text("2. Create a key. Give it read access, plus trading access if you want to remove trades from here.")
                    Text("3. Keep the key file it downloads and copy the key ID. Kalshi shows them only once.")
                } header: {
                    Text("Get a key")
                }
                Section {
                    TextField("Key ID", text: $keyID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    Button(pem.isEmpty ? "Choose private key file" : "Choose a different key file") { isImporting = true }
                    TextField("Or paste the private key", text: $pem, axis: .vertical)
                        .lineLimit(1...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())
                    Picker("Account", selection: $environment) {
                        Text("Real money").tag(KalshiEnvironment.production)
                        Text("Kalshi demo").tag(KalshiEnvironment.demo)
                    }
                } header: {
                    Text("Connect")
                } footer: {
                    Text("Your key stays in this device's Keychain and is only used to sign requests to Kalshi.")
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                Section {
                    Button { connect() } label: {
                        HStack {
                            Text("Connect")
                            if isConnecting { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isConnecting || pem.isEmpty || keyID.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle("TradeCheck")
            // Kalshi's file may end in .key, .pem or .txt, so accept anything and check the contents.
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.item]) { result in
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let text = try String(contentsOf: url, encoding: .utf8)
                    _ = try PrivateKeyMaterial(pem: text)
                    pem = text
                    problem = nil
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
    }

    private func connect() {
        isConnecting = true
        problem = nil
        Task {
            do {
                try await model.connect(keyID: keyID, pem: pem, environment: environment)
            } catch {
                problem = error.localizedDescription
            }
            isConnecting = false
        }
    }
}
