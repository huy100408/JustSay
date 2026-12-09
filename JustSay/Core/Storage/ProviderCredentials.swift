import Foundation
import Security

struct ProviderCredentials {
    let service: String
    static func account(_ endpoint: String) -> String? {
        guard let parts = URLComponents(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(),
              ["https", "http"].contains(scheme), !host.isEmpty,
              parts.user == nil, parts.password == nil else { return nil }
        return "\(scheme)://\(host):\(parts.port ?? (scheme == "https" ? 443 : 80))"
    }
    private func query(_ endpoint: String) throws -> [String: Any] {
        guard let account = Self.account(endpoint) else { throw CredentialError(status: errSecParam) }
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                kSecAttrAccount as String: account, kSecAttrSynchronizable as String: false]
    }
    func read(_ endpoint: String) throws -> String {
        var q = try query(endpoint)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let result = SecItemCopyMatching(q as CFDictionary, &item)
        if result == errSecItemNotFound { return "" }
        guard result == errSecSuccess, let data = item as? Data, let key = String(data: data, encoding: .utf8) else {
            throw CredentialError(status: result == errSecSuccess ? errSecDecode : result)
        }
        return key
    }
    func save(_ key: String, endpoint: String) throws {
        let q = try query(endpoint)
        let data = Data(key.utf8)
        var result = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if result == errSecItemNotFound {
            var fields = q
            fields[kSecValueData as String] = data
            result = SecItemAdd(fields as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw CredentialError(status: result) }
    }
    func remove(_ endpoint: String) throws {
        let result = SecItemDelete(try query(endpoint) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw CredentialError(status: result) }
    }
    struct CredentialError: LocalizedError {
        var status: OSStatus
        var errorDescription: String? { "Keychain operation failed (\(status))." }
    }
}

struct Edition {
    static let credit = "Built by Nguyen Thai Huy"
    static let repo = URL(string: "https://github.com/huy100408/JustSay")!
    static var company: Bool {
        #if COMPANY_EDITION
        return true
        #else
        return false
        #endif
    }
    static var name: String { company ? "Company" : "Public" }
    static func companyValue(_ key: String) -> String {
        guard company else { return "" }
        let value = Bundle.main.object(forInfoDictionaryKey: "JustSayCompany" + key) as? String ?? ""
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static var policyLocked: Bool { ["YES", "TRUE", "1"].contains(companyValue("PolicyLock").uppercased()) }
    static var allowedEndpoint: String? { policyLocked ? companyValue("Endpoint") : nil }
    static let credentials = ProviderCredentials(service: "\(Bundle.main.bundleIdentifier ?? "dev.justsay.local").provider")
}
