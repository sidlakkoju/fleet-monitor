import SwiftUI

enum SettingsTab: String {
    case general, devices
    static let key = "settingsTab"
}

struct MacSettingsView: View {
    @AppStorage(SettingsTab.key) private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsTab.general)
            DeviceSettings().tabItem { Label("Devices", systemImage: "desktopcomputer") }.tag(SettingsTab.devices)
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 290)
    }
}

private struct GeneralSettings: View {
    @AppStorage(MenuBar.key) private var showsMenuBarItem = true

    var body: some View {
        Form {
            Section {
                Toggle("Show Fleety in the menu bar", isOn: $showsMenuBarItem)
            } footer: {
                Text("Fleety then stays in the menu bar after you close its window. It reads from your machines only while the window or the menu is open.")
            }
            PriceSection()
        }
    }
}

private struct DeviceSettings: View {
    @Environment(FleetModel.self) private var model
    @Environment(ComputerSetup.self) private var setup: ComputerSetup?
    @Environment(\.openWindow) private var openWindow
    @State private var editing: Machine?

    var body: some View {
        Form {
            if let notice = model.vaultNotice {
                Section { Label(notice, systemImage: "lock") }
            }
            if let setup {
                Section("This computer") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Background monitoring is \(setup.monitoringIsOn ? "on" : "off")")
                            Text("AI usage is \(setup.aiIsOn ? "on" : "off")").font(.small).foregroundStyle(Theme.dim)
                        }
                        Spacer()
                        Button("Set Up…") { show(.setup) }
                    }
                }
                .task { await setup.refresh() }
            }
            Section {
                ForEach(model.machines) { state in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(state.machine.name)
                            Text(state.machine.address.text).font(.small).foregroundStyle(Theme.dim)
                        }
                        Spacer()
                        Button("Edit…") { editing = state.machine }
                    }
                }
                HStack {
                    Button("Paste Setup Code…") { add(.paste) }
                    Button("Add by Hand…") { add(.add) }
                }
            } footer: {
                Text(setup == nil ? "This Mac needs no setup. Addresses and tokens of other machines stay in its Keychain."
                    : "Addresses and tokens of your machines stay in the Keychain of this Mac.")
            }
        }
        .sheet(item: $editing) { MachineForm(machine: $0).dialog(height: 395) }
    }

    private func add(_ route: SettingsRoute) { show(.settings(route)) }

    private func show(_ sheet: FleetSheet) {
        openWindow(id: MainWindow.id)
        model.sheet = sheet
    }
}
