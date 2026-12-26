extension FleetModel {
    static func atLaunch(showsSidebar: Bool = false, localSource: LocalSource? = nil) -> FleetModel {
        #if DEBUG
        let debug = DebugLaunch.current
        let model = FleetModel(vault: debug.machines.map(MemoryVault.init) ?? KeychainVault(), showsSidebar: showsSidebar,
                               localSource: localSource)
        debug.apply(to: model)
        return model
        #else
        return FleetModel(vault: KeychainVault(), showsSidebar: showsSidebar, localSource: localSource)
        #endif
    }
}
