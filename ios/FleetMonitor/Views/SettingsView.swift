import SwiftUI

struct SettingsView: View {
    @Environment(FleetModel.self) private var model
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
                PriceSection()
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .add: MachineForm(machine: nil)
                case .edit(let id): MachineForm(machine: model.state(id)?.machine)
                case .share(let id): if let machine = model.state(id)?.machine { ShareView(machine: machine) }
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
