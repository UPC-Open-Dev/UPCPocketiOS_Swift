import CryptoKit
import Security
import Foundation

/// 本机敏感数据的加解密边界。
///
/// 每种用途绑定独立的附加认证数据。落盘只接受经认证的密文。
protocol SecretVault: Sendable {
    func seal(_ plaintext: Data, purpose: String) throws -> Data
    func open(_ envelope: Data, purpose: String) throws -> Data
}

enum VaultError: LocalizedError, Equatable {
    case unavailable
    case corrupted
    case failed

    var errorDescription: String? {
        switch self {
        case .unavailable: "本机加密组件不可用，敏感记录不会保存。"
        case .corrupted: "本机加密记录已损坏，无法校验。"
        case .failed: "本机加密操作失败。"
        }
    }
}

enum VaultProvider {
    /// 旧签名构建可在本机加载原有实现，继续读写原格式。
    private static let legacy: (any SecretVault)? = {
        guard let type = NSClassFromString("UPCPrivateVault") as? NSObject.Type else { return nil }
        return type.init() as? any SecretVault
    }()

    static let shared: any SecretVault = legacy ?? PowerAuthenticatedVault()
    static let version = legacy == nil ? 2 : 1
}

struct PowerAuthenticatedVault: SecretVault {
    private let service: String
    private let account = "aes-gcm"

    init(service: String = "org.upcopendev.upcpocket.power-vault-v2") { self.service = service }

    func seal(_ plaintext: Data, purpose: String) throws -> Data {
        let key = try readKey(create: true)
        guard let sealed = try AES.GCM.seal(plaintext, using: key, authenticating: aad(purpose)).combined else {
            throw VaultError.failed
        }
        return sealed
    }

    func open(_ envelope: Data, purpose: String) throws -> Data {
        let key = try readKey(create: false)
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: envelope), using: key, authenticating: aad(purpose))
        } catch {
            throw VaultError.corrupted
        }
    }

    private func aad(_ purpose: String) -> Data { Data(("upcpocket.power.v2/" + purpose).utf8) }

    private var item: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
    }

    private func readKey(create: Bool) throws -> SymmetricKey {
        var lookup = item
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var raw: CFTypeRef?
        switch SecItemCopyMatching(lookup as CFDictionary, &raw) {
        case errSecSuccess:
            guard let bytes = raw as? Data, bytes.count == 32 else { throw VaultError.corrupted }
            return SymmetricKey(data: bytes)
        case errSecItemNotFound where create:
            let key = SymmetricKey(size: .bits256)
            var entry = item
            entry[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            switch SecItemAdd(entry as CFDictionary, nil) {
            case errSecSuccess: return key
            case errSecDuplicateItem: return try readKey(create: false)
            default: throw VaultError.unavailable
            }
        default:
            throw VaultError.unavailable
        }
    }
}
