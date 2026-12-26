import Foundation

extension FleetModel {
    private static var keychain: KeychainVault {
        #if DIRECT
        KeychainVault(service: "\(Bundle.main.bundleIdentifier ?? "com.sidlakkoju.fleetmonitor").machines", isDataProtected: false)
        #else
        KeychainVault()
        #endif
    }

    static func atLaunch(showsSidebar: Bool = false, localSource: LocalSource? = nil) -> FleetModel {
        #if DEBUG
        let debug = DebugLaunch.current
        let model = FleetModel(vault: debug.machines.map(MemoryVault.init) ?? keychain, showsSidebar: showsSidebar,
                               localSource: localSource)
        debug.apply(to: model)
        return model
        #else
        return FleetModel(vault: keychain, showsSidebar: showsSidebar, localSource: localSource)
        #endif
    }
}
