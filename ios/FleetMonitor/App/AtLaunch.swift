extension FleetModel {
    static func atLaunch(showsSidebar: Bool = false) -> FleetModel {
        #if DEBUG
        let debug = DebugLaunch.current
        let model = FleetModel(vault: debug.machines.map(MemoryVault.init) ?? KeychainVault(), showsSidebar: showsSidebar)
        debug.apply(to: model)
        return model
        #else
        return FleetModel(vault: KeychainVault(), showsSidebar: showsSidebar)
        #endif
    }
}
