import SwiftUI

struct CommandText: View {
    var body: some View {
        Text(PairingProblem.command)
            .font(.system(.callout, design: .monospaced))
            .foregroundStyle(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct PairConfirmView: View {
    let pairing: Pairing
    @Environment(FleetModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let existing = model.existing(at: pairing.link.address)
        NavigationStack {
            Form {
                if case .failed(let problem) = pairing.phase {
                    failure(problem)
                }
                Section {
                    LabeledContent("Name", value: existing?.name ?? pairing.link.displayName)
                    LabeledContent("Address") {
                        Text(pairing.link.address.fullText).font(.system(.body, design: .monospaced))
                    }
                } footer: {
                    if isOver {
                        EmptyView()
                    } else if let existing {
                        Text("This address is already saved as \(existing.name). Only its token will be replaced.")
                            .foregroundStyle(Theme.caution)
                    } else {
                        Text(pairing.isShared ? "Shared from another of your devices. Add this machine only if you shared it yourself."
                            : "Add this machine only if you asked for the setup code yourself.")
                    }
                }
                #if os(iOS)
                if !hasFailed {
                    Section {
                        Button { pairing.start() } label: {
                            HStack {
                                Text(startTitle(existing))
                                Spacer()
                                if pairing.phase == .working { ProgressView() }
                            }
                        }
                        .disabled(pairing.phase != .ready)
                    }
                }
                #endif
            }
            .screenTitle(isOver ? "Not paired" : existing == nil ? "Add this machine?" : "Update this machine?")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.sheet = nil } }
                #if os(macOS)
                if !hasFailed {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(startTitle(existing)) { pairing.start() }.disabled(pairing.phase != .ready)
                    }
                }
                #endif
            }
        }
        .dialog(height: hasFailed ? 340 : pairing.isShared ? 195 : 175, isLarge: typeSize.isAccessibilitySize)
        .interactiveDismissDisabled(pairing.phase == .working)
    }

    private func startTitle(_ existing: Machine?) -> String {
        pairing.phase == .working ? "Pairing" : existing == nil ? "Add machine" : "Update machine"
    }

    private var hasFailed: Bool {
        if case .failed = pairing.phase { true } else { false }
    }

    private var isOver: Bool {
        if case .failed(let problem) = pairing.phase { !problem.canTryAgain } else { false }
    }

    private func failure(_ problem: PairingProblem) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label(problem.title, systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.critical)
                Text(problem.text)
                if problem.needsNewCode, pairing.isShared {
                    Text("Share the machine again from your other device.")
                } else if problem.needsNewCode {
                    Text("For a new code, run this on the machine:")
                    CommandText()
                }
            }
            .font(.subheadline)
            .padding(.vertical, 4)
            if problem.canTryAgain { tryAgain }
            if problem.needsNewCode, !pairing.isShared {
                Button("Paste new setup code") { model.sheet = .settings(.paste) }
            }
        }
    }

    private var tryAgain: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = pairing.retryAt.map { Int($0.timeIntervalSince(context.date).rounded(.up)) } ?? 0
            Button(left > 0 ? "Try again in \(left) s" : "Try again") { pairing.start() }
                .monospacedDigit()
                .disabled(left > 0)
        }
    }
}
