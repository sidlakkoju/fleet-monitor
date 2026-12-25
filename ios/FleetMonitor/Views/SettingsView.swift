import SwiftUI

struct SettingsView: View {
    @Environment(FleetModel.self) private var model
    @AppStorage(Electricity.key) private var price = Electricity.usual
    @State private var priceText = ""
    @State private var path: [SettingsRoute]

    init(start: SettingsRoute?) {
        _path = State(initialValue: start.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let notice = model.vaultNotice {
                    Section { Label(notice, systemImage: "lock") }
                }
                if !model.machines.isEmpty {
                    Section {
                        ForEach(model.machines) { state in
                            NavigationLink(value: SettingsRoute.edit(state.id)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(state.machine.name)
                                    Text(state.machine.address.text)
                                        .font(.system(.footnote, design: .monospaced))
                                        .foregroundStyle(Theme.dim)
                                }
                            }
                        }
                        .onDelete { model.delete(at: $0) }
                        .onMove { model.move(from: $0, to: $1) }
                    } header: {
                        Text("Machines")
                    } footer: {
                        Text("Addresses and tokens stay in this iPhone's Keychain.")
                    }
                }
                Section {
                    NavigationLink(value: SettingsRoute.paste) { Label("Paste setup code", systemImage: "doc.on.clipboard") }
                    NavigationLink(value: SettingsRoute.scan) { Label("Scan setup code", systemImage: "qrcode.viewfinder") }
                    NavigationLink(value: SettingsRoute.add) { Label("Add by hand", systemImage: "plus") }
                }
                Section {
                    LabeledContent("Price per kWh, $") {
                        TextField("Price per kWh in dollars", text: $priceText, prompt: Text(Units.fixed(Electricity.usual, 2)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text("Electricity")
                } footer: {
                    if !priceText.isEmpty, Electricity.parse(priceText) == nil {
                        Text("Enter a number from 0 to 100.").foregroundStyle(Theme.critical)
                    } else {
                        Text("Used for the costs in the history. Empty means $\(Units.fixed(Electricity.usual, 2)).")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear { priceText = price.formatted(.number.precision(.fractionLength(2...4)).grouping(.never)) }
            .onChange(of: priceText) { _, text in
                if let value = text.isEmpty ? Electricity.usual : Electricity.parse(text) { price = value }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .add: MachineForm(machine: nil)
                case .edit(let id): MachineForm(machine: model.state(id)?.machine)
                case .scan: ScanView()
                case .paste: PasteView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { model.sheet = nil } }
                if !model.machines.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { EditButton() }
                }
            }
        }
    }
}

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
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Address") {
                    TextField("Address", text: $address, prompt: Text("100.x.y.z"))
                        .font(.system(.body, design: .monospaced))
                        .keyboardType(.URL)
                        .textContentType(.none)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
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
                    .textContentType(.none)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    Button(revealsToken ? "Hide token" : "Show token", systemImage: revealsToken ? "eye.slash" : "eye") {
                        revealsToken.toggle()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .frame(width: 44, height: 44)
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
            if machine != nil {
                Section { Button("Delete machine", role: .destructive) { asksToDelete = true } }
            }
        }
        .navigationTitle(machine == nil ? "Add machine" : "Edit machine")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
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
            Text("Its address and token are removed from this iPhone.")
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

struct LinkConfirmView: View {
    let link: MachineLink
    @Environment(FleetModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Name", value: link.name)
                    LabeledContent("Address") {
                        Text(link.address.fullText).font(.system(.body, design: .monospaced))
                    }
                    LabeledContent("Token", value: "included")
                } footer: {
                    if let existing = model.existing(at: link.address) {
                        Text("This address is already saved as \(existing.name). Its name and token will be replaced.")
                            .foregroundStyle(Theme.caution)
                    } else {
                        Text("Add this machine only if you made the setup code yourself.")
                    }
                }
                Section {
                    Button(model.existing(at: link.address) == nil ? "Add machine" : "Replace machine") { model.accept(link) }
                }
            }
            .navigationTitle(model.existing(at: link.address) == nil ? "Add this machine?" : "Replace this machine?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.sheet = nil } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct BadLinkView: View {
    let text: String
    @Environment(FleetModel.self) private var model

    var body: some View {
        NavigationStack {
            ContentUnavailableView("Link not used", systemImage: "exclamationmark.triangle", description: Text(text + " Nothing was changed."))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { model.sheet = nil } }
                }
        }
        .presentationDetents([.medium, .large])
    }
}
