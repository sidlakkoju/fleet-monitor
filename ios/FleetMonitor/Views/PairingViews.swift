import SwiftUI

struct CommandText: View {
    var body: some View {
        Text(PairingProblem.command)
            .font(.system(.callout, design: .monospaced))
            .foregroundStyle(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct PasteView: View {
    @Environment(FleetModel.self) private var model
    @State private var text = ""
    @State private var problem: String?
    @FocusState private var isTyping: Bool

    var body: some View {
        Form {
            Section {
                VStack(spacing: 16) {
                    Text("Copy the message with the setup code, then tap Paste.")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    PasteButton(payloadType: String.self) { items in
                        let pasted = items.joined(separator: "\n")
                        Task { @MainActor in read(pasted) }
                    }
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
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
                    .keyboardType(.URL)
                    .textContentType(.none)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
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
        .navigationTitle("Paste setup code")
        .navigationBarTitleDisplayMode(.inline)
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

struct PairConfirmView: View {
    let pairing: Pairing
    @Environment(FleetModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let existing = model.existing(at: pairing.link.address)
        NavigationStack {
            List {
                if case .failed(let problem) = pairing.phase {
                    failure(problem)
                }
                Section {
                    LabeledContent("Name", value: existing?.name ?? pairing.link.displayName)
                    LabeledContent("Address") {
                        Text(pairing.link.address.fullText).font(.system(.body, design: .monospaced))
                    }
                } footer: {
                    if let existing {
                        Text("This address is already saved as \(existing.name). Only its token will be replaced.")
                            .foregroundStyle(Theme.caution)
                    } else {
                        Text("Add this machine only if you asked for the setup code yourself.")
                    }
                }
                switch pairing.phase {
                case .failed(let problem):
                    if problem.canTryAgain { tryAgain }
                    if problem.needsNewCode {
                        Section {
                            Button("Paste new setup code") { model.sheet = .settings(.paste) }
                        }
                    }
                default:
                    Section {
                        Button { pairing.start() } label: {
                            HStack {
                                Text(pairing.phase == .working ? "Pairing" : existing == nil ? "Add machine" : "Update machine")
                                Spacer()
                                if pairing.phase == .working { ProgressView() }
                            }
                        }
                        .disabled(pairing.phase != .ready)
                    }
                }
            }
            .navigationTitle(existing == nil ? "Add this machine?" : "Update this machine?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.sheet = nil } }
            }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .interactiveDismissDisabled(pairing.phase == .working)
    }

    private func failure(_ problem: PairingProblem) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label(problem.title, systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.critical)
                Text(problem.text)
                if problem.needsNewCode {
                    Text("For a new code, run this on the machine:")
                    CommandText()
                }
            }
            .font(.subheadline)
            .padding(.vertical, 4)
        }
    }

    private var tryAgain: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = pairing.retryAt.map { Int($0.timeIntervalSince(context.date).rounded(.up)) } ?? 0
                Button(left > 0 ? "Try again in \(left) s" : "Try again") { pairing.start() }
                    .monospacedDigit()
                    .disabled(left > 0)
            }
        }
    }
}
