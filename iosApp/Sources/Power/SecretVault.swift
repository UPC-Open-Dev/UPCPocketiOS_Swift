import Foundation

/// 本机敏感数据的加解密边界。
///
/// 具体实现（多轮认证加密与密钥托管）属于非开源组件，不随本仓库分发：
/// 应用启动时只在运行时按 Objective-C 类名探测 `UPCPrivateVault`，探测不到就退回
/// “敏感数据不落盘”的安全默认。**没有明文或弱编码的降级实现**，因此公开仓库
/// 可以独立构建，但不会把用户输入写到磁盘。
///
/// 约定：
/// - `purpose` 由调用方提供，必须参与完整性校验（AAD），使一份密文不能在
///   业务之间被搬移复用；
/// - 每次封装都必须使用新的随机材料，不能复用随机数；
/// - 实现失败时抛错，调用方失败关闭，不返回明文。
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
    /// 私有实现按约定导出 `@objc(UPCPrivateVault)`，并实现 `SecretVault`。
    /// 这里刻意只做运行时查找：公开仓库不含该实现，编译期不能引用它。
    static let shared: (any SecretVault)? = {
        guard let type = NSClassFromString("UPCPrivateVault") as? NSObject.Type else { return nil }
        return type.init() as? any SecretVault
    }()

    static var isAvailable: Bool { shared != nil }
}
