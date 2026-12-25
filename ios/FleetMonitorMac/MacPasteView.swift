import SwiftUI

struct MacPasteView: View {
    @Environment(FleetModel.self) private var model
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Paste setup code").font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                Text("Run this on the machine, then copy the line it prints:")
                CommandText().textSelection(.enabled)
            }
            TextField("Setup code", text: $text, prompt: Text(verbatim: "fleety://pair?…"), axis: .vertical)
                .labelsHidden()
                .font(.system(.body, design: .monospaced))
                .lineLimit(3...5)
                .literalInput(isURL: true)
                .onSubmit { read(text) }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.critical)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("A setup code works once, for 10 minutes.").font(.callout).foregroundStyle(.secondary)
            HStack {
                PasteButton(payloadType: String.self) { items in
                    let pasted = items.first ?? ""
                    Task { @MainActor in
                        text = pasted
                        read(pasted)
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { model.sheet = nil }.keyboardShortcut(.cancelAction)
                Button("Continue") { read(text) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onChange(of: text) { problem = nil }
    }

    private func read(_ text: String) {
        do {
            try model.open(text: text)
        } catch {
            let found = error.text
            Task { @MainActor in problem = found } // after the change of text has cleared the last one
        }
    }
}
