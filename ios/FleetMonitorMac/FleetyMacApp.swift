import SwiftUI

@main
struct FleetyMacApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = FleetModel.atLaunch(showsSidebar: true, localSource: LocalMac())
    @AppStorage(MenuBar.key) private var showsMenuBarItem = true

    var body: some Scene {
        Window("Fleety", id: MainWindow.id) {
            MacRootView()
                .environment(model)
                .frame(minWidth: 660, minHeight: 420)
        }
        .defaultSize(width: 1120, height: 780)
        .commands { FleetCommands(model: model) }

        Settings {
            MacSettingsView()
                .environment(model)
        }

        MenuBarExtra(isInserted: $showsMenuBarItem) {
            MenuPanel()
                .environment(model)
        } label: {
            Image(systemName: "chart.bar.xaxis").accessibilityLabel("Fleety")
        }
        .menuBarExtraStyle(.window)
    }
}

enum MainWindow {
    static let id = "main"
}

enum MenuBar {
    static let key = "showsMenuBarItem"
    static var isShown: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) { NSApp.appearance = NSAppearance(named: .darkAqua) }

    /// With the menu bar item on, Fleety stays there. It asks the machines nothing until the item is opened.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !MenuBar.isShown }
}

private struct FleetCommands: Commands {
    let model: FleetModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Paste Setup Code…") { add(.paste) }.keyboardShortcut("n")
            Button("Add Machine by Hand…") { add(.add) }.keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(before: .toolbar) {
            Button("Performance") { model.showsEnergy = false }.keyboardShortcut("1")
            Button("Energy") { model.showsEnergy = true }.keyboardShortcut("2")
            Button("AI Usage") { model.path = [.ai] }.keyboardShortcut("3")
            Divider()
        }
        SidebarCommands()
    }

    private func add(_ route: SettingsRoute) {
        openWindow(id: MainWindow.id)
        model.sheet = .settings(route)
    }
}
