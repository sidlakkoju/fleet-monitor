import SwiftUI

struct MachineForm: View {
    let machine: Machine?

    @Environment(FleetModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var name: String
    @State private var address: String
    @State private var token: String
    @State private var revealsToken = false
    @State private var asksToDelete = false
    @State private var saveFailed = false
    @State private var test = TestState.idle
    @State private var testTask: Task<Void, Never>?

    private enum TestState: Equatable {
        case idle, running
        case passed(String)
        case failed(AgentProblem)
    }

    init(machine: Machine?) {
        self.machine = machine
        _name = State(initialValue: machine?.name ?? "")
        _address = State(initialValue: machine?.address.text ?? "")
        _token = State(initialValue: machine?.token ?? "")
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Name") {
                    TextField("Name", text: $name, prompt: Text("Optional"))
                        .labelsHidden()
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Address") {
                    TextField("Address", text: $address, prompt: Text("100.x.y.z"))
                        .font(.system(.body, design: .monospaced))
                        .labelsHidden()
                        .literalInput(isURL: true)
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                if let addressProblem, !address.isEmpty {
                    Text(addressProblem.text).foregroundStyle(Theme.critical)
                } else {
                    Text("Tailscale IP or MagicDNS name. Add :port if it is not \(String(MachineAddress.defaultPort)).")
                }
            }
            Section {
                HStack {
                    Group {
                        if revealsToken {
                            TextField("Token", text: $token)
                        } else {
                            SecureField("Token", text: $token)
                        }
                    }
                    .font(.system(.body, design: .monospaced))
                    .literalInput()
                    Button(revealsToken ? "Hide token" : "Show token", systemImage: revealsToken ? "eye.slash" : "eye") {
                        revealsToken.toggle()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .frame(width: Metrics.target, height: Metrics.target)
                }
                PasteButton(payloadType: String.self) { items in
                    let pasted = items.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    Task { @MainActor in token = pasted }
                }
            } footer: {
                if !token.isEmpty, !Machine.isValidToken(token) {
                    Text("A token has no spaces or special letters.").foregroundStyle(Theme.critical)
                }
            }
            Section {
                Button { runTest() } label: {
                    HStack {
                        Text("Test connection")
                        Spacer()
                        if test == .running { ProgressView() }
                    }
                }
                .disabled(draft == nil || test == .running)
            } footer: {
                switch test {
                case .idle, .running: EmptyView()
                case .passed(let text): Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.good)
                case .failed(let problem):
                    Label("\(problem.title). \(problem.text)", systemImage: "xmark.circle.fill").foregroundStyle(Theme.critical)
                }
            }
            #if os(iOS)
            if let machine {
                Section {
                    NavigationLink(value: SettingsRoute.share(machine.id)) {
                        Label("Share with another device", systemImage: "square.and.arrow.up")
                    }
                }
            }
            #endif
            if machine != nil {
                Section { Button("Delete machine", role: .destructive) { asksToDelete = true } }
            }
        }
        .screenTitle(machine == nil ? "Add machine" : "Edit machine")
        .toolbar {
            #if os(macOS)
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            #endif
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    if let draft, model.put(draft) { dismiss() } else { saveFailed = true }
                }
                .disabled(draft == nil)
            }
        }
        .confirmationDialog("Delete \(machine?.name ?? "")?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                dismiss()
                if let machine { model.delete([machine.id]) }
            }
        } message: {
            Text("Its address and token are removed from this \(Device.name).")
        }
        .alert("Not saved", isPresented: $saveFailed) {
            Button("OK") {}
        } message: {
            Text("The change could not be saved to the Keychain.")
        }
        .onChange(of: [address, token]) { stopTest() }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            revealsToken = false
            if test == .running { stopTest() }
        }
        .onDisappear { stopTest() }
    }

    private var parsed: Result<MachineAddress, MachineAddress.Problem> {
        do { return .success(try MachineAddress(parsing: address)) } catch { return .failure(error) }
    }

    private var addressProblem: MachineAddress.Problem? {
        if case .failure(let problem) = parsed { problem } else { nil }
    }

    private var draft: Machine? {
        guard case .success(let address) = parsed, Machine.isValidToken(token) else { return nil }
        let clean = String(Machine.cleanName(name).prefix(Machine.maxNameLength))
        return Machine(id: machine?.id ?? UUID(), name: clean.isEmpty ? address.host : clean, address: address, token: token)
    }

    private func runTest() {
        guard let draft else { return }
        test = .running
        testTask = Task {
            let client = AgentClient()
            defer { client.close() }
            do throws(AgentProblem) {
                let host = try await client.snapshot(of: draft).host
                guard !Task.isCancelled else { return }
                test = .passed("Connected to \(host.name), \(host.osName).")
            } catch {
                guard !Task.isCancelled else { return }
                test = .failed(error)
            }
        }
    }

    private func stopTest() {
        testTask?.cancel()
        testTask = nil
        test = .idle
    }
}
