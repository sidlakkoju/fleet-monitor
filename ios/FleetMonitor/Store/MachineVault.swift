import Foundation
import Security

protocol MachineVault: Sendable {
    func load() throws -> [Machine]
    func save(_ machines: [Machine]) throws
}

struct VaultError: Error, Equatable {
    var status: OSStatus
    var isLocked: Bool { status == errSecInteractionNotAllowed }
}

struct KeychainVault: MachineVault {
    var service = "com.sidlakkoju.fleetmonitor.machines"
    var isDataProtected = true

    private var query: [CFString: Any] {
        // The data protection keychain is the only one on the iPhone. On the Mac it has to be asked for.
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "machines", kSecAttrSynchronizable: false,
         kSecUseDataProtectionKeychain: isDataProtected]
    }

    func load() throws -> [Machine] {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = result as? Data else { throw VaultError(status: status) }
        return try JSONDecoder().decode([Machine].self, from: data)
    }

    func save(_ machines: [Machine]) throws {
        if machines.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError(status: status) }
            return
        }
        let values: [CFString: Any] = [
            kSecValueData: try JSONEncoder().encode(machines),
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw VaultError(status: status) }
    }
}
