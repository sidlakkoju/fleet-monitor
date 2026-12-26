import SwiftUI

struct ShareView: View {
    let machine: Machine

    @Environment(FleetModel.self) private var model
    @State private var sending: Machine.ID?
    @State private var sent: Set<Machine.ID> = []
    @State private var isMakingLink = false
    @State private var link: String?
    @State private var problem: String?

    var body: some View {
        Form {
            if let problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.critical)
                }
            }
            if !targets.isEmpty {
                Section {
                    ForEach(targets) { target in
                        HStack {
                            Text(target.name)
                            Spacer()
                            if sending == target.id {
                                ProgressView().controlSize(.small)
                            } else if sent.contains(target.id) {
                                Label("Sent", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.good)
                            } else {
                                Button("Send") { send(to: target) }.disabled(isBusy).accessibilityLabel("Send to \(target.name)")
                            }
                        }
                    }
                } header: {
                    Text("Send to")
                } footer: {
                    Text(sent.isEmpty ? "Fleety on that device asks before it adds \(machine.name)."
                        : "Now open Fleety there and confirm, within 10 minutes.")
                }
            }
            Section {
                if let link {
                    ShareLink(item: link) { Label("Share link", systemImage: "square.and.arrow.up") }
                    Text(link).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                } else {
                    Button { makeLink() } label: {
                        HStack {
                            Label("Make a link", systemImage: "link")
                            Spacer()
                            if isMakingLink { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(isBusy)
                }
            } footer: {
                Text("For any other device on your tailnet. Open or paste it in Fleety there. It works once, for 10 minutes.")
            }
        }
        .screenTitle("Share \(machine.name)")
        #if os(macOS)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { model.sheet = nil } } }
        #endif
    }

    private var targets: [Machine] { model.shareTargets(for: machine) }
    private var isBusy: Bool { sending != nil || isMakingLink }

    private func send(to target: Machine) {
        sending = target.id
        run { client throws(ShareProblem) in
            try await client.offer(try await client.shareLink(for: machine), to: target)
            sent.insert(target.id)
        }
    }

    private func makeLink() {
        isMakingLink = true
        run { client throws(ShareProblem) in link = try await client.shareLink(for: machine).text }
    }

    private func run(_ work: @escaping @MainActor (AgentClient) async throws(ShareProblem) -> Void) {
        problem = nil
        Task {
            let client = AgentClient()
            defer { client.close() }
            do throws(ShareProblem) { try await work(client) } catch { problem = error.text }
            sending = nil
            isMakingLink = false
        }
    }
}
