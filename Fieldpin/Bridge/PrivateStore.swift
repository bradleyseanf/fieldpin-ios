import Foundation
import Security

/// Never synchronized to iCloud or restored onto another phone.
enum PrivateStore {
    enum Slot: String { case watch, home, handoff, camera, areaSync, workoutSync }
    enum Failure: Error { case unavailable }

    private static func query(_ slot: Slot) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Bundle.main.bundleIdentifier ?? "com.bradleyseanf.fieldpin",
            kSecAttrAccount as String: slot.rawValue,
            kSecAttrSynchronizable as String: false
        ]
    }

    static func load(_ slot: Slot) throws -> Data? {
        var request = query(slot)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var output: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &output)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = output as? Data else { throw Failure.unavailable }
        return bytes
    }

    static func save(_ bytes: Data, in slot: Slot) throws {
        let selector = query(slot) as CFDictionary
        let changes: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: bytes
        ]
        let result = SecItemUpdate(selector, changes as CFDictionary)
        if result == errSecItemNotFound {
            let item = query(slot).merging(changes, uniquingKeysWith: { _, new in new })
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw Failure.unavailable }
        } else if result != errSecSuccess {
            throw Failure.unavailable
        }
    }

    static func delete(_ slot: Slot) throws {
        let status = SecItemDelete(query(slot) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.unavailable }
    }
}
