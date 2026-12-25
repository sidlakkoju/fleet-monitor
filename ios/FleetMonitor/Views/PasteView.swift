import SwiftUI

struct PasteView: View {
    @Environment(FleetModel.self) private var model
    @State private var text = ""
    @State private var problem: String?
    @FocusState private var isTyping: Bool
    @ScaledMetric(relativeTo: .body) private var buttonHeight = 50.0

    var body: some View {
        Form {
            Section {
                VStack(spacing: 16) {
                    Text("Copy the message with the setup code, then tap Paste.")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    PasteControl { read($0) }
                        .frame(height: buttonHeight)
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(Theme.critical)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            Section {
                TextField("Setup code", text: $text, prompt: Text(verbatim: "fleety://pair?…"), axis: .vertical)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(2...6)
                    .literalInput(isURL: true)
                    .focused($isTyping)
                Button("Continue") { read(text) }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
                Text("Or enter it here")
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("To get a setup code, run this on the machine:")
                    CommandText()
                }
                .font(.footnote)
                .foregroundStyle(Theme.dim)
            } footer: {
                Text("It works once, for 10 minutes.")
            }
        }
        .screenTitle("Paste setup code")
        .onChange(of: text) { problem = nil }
    }

    private func read(_ text: String) {
        isTyping = false
        do {
            try model.open(text: text)
        } catch {
            problem = error.text
        }
    }
}
