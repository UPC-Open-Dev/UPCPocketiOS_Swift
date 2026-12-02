import Foundation

extension String {
    /// 房间号、楼号来自用户输入和学校页面，统一裁掉首尾空白后再比较和保存。
    var powerTrimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// 最后一次成功查询的最小快照。
///
/// 只保存楼号、房间号、剩余电量（度）与成功时间，不保存原始页面、表单隐藏字段、
/// 会话或任何账号信息。单位固定为“度”，由界面渲染，不写进数值。
struct PowerSnapshot: Codable, Equatable, Sendable {
    let building: String
    let room: String
    let kwh: String
    let fetchedAt: Date

    static let maximumTargetLength = 64
    static let maximumKwhLength = 32

    func matches(building: String, room: String) -> Bool {
        self.building == building.powerTrimmed && self.room == room.powerTrimmed
    }

    var isValid: Bool {
        Self.isValidTarget(building) && Self.isValidTarget(room)
            && Self.isValidKwh(kwh) && fetchedAt.timeIntervalSince1970 > 0
    }

    /// 楼号/房间号只接受可打印文本，避免控制字符进入本机文件或日志。
    static func isValidTarget(_ value: String) -> Bool {
        let trimmed = value.powerTrimmed
        guard !trimmed.isEmpty, trimmed.count <= maximumTargetLength else { return false }
        return !trimmed.unicodeScalars.contains { scalar in
            // 控制字符以及 Cf 类格式字符（RTL 覆盖、零宽连接符等）都可能伪装房间号。
            CharacterSet.controlCharacters.contains(scalar) || scalar.properties.generalCategory == .format
        }
    }

    /// 学校页面固定返回“度”，这里只接受十进制数值字符串，拒绝 NaN、指数和超长数字。
    static func isValidKwh(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= maximumKwhLength,
              value.first != ".", value.last != "."
        else { return false }
        var digits = 0
        var dot = false
        for (offset, character) in value.enumerated() {
            switch character {
            case "-":
                if offset != 0 { return false }
            case ".":
                if dot || digits == 0 { return false }
                dot = true
            default:
                guard character.isASCII, character.isNumber else { return false }
                digits += 1
                if digits > 16 { return false }
            }
        }
        return digits > 0
    }
}

/// 上次查询条件，用于进入页面时回填。与快照分开保存：查询失败也不该丢输入。
struct PowerInput: Codable, Equatable, Sendable {
    let building: String
    let room: String

    var isValid: Bool {
        PowerSnapshot.isValidTarget(building) && PowerSnapshot.isValidTarget(room)
    }
}

/// 本机电费记录的加密存储。
///
/// 磁盘上只有版本化信封与密文；没有可用的加密组件时 `save` 直接失败，
/// 由调用方退化为“仅本次显示”，不会写明文。
actor PowerLocalStore {
    private struct Envelope: Codable {
        let format: String
        let version: Int
        let purpose: String
        let sealed: Data
    }

    static let format = "upcpocket.power"
    static let snapshotPurpose = "power.snapshot.v1"
    static let inputPurpose = "power.input.v1"

    private let directory: URL
    private let vault: (any SecretVault)?
    private let version: Int

    init(directory: URL? = nil, vault: (any SecretVault)? = VaultProvider.shared, version: Int = VaultProvider.version) {
        self.directory = directory ?? Self.defaultDirectory()
        self.vault = vault
        self.version = version
    }

    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appending(path: "UPCPocket", directoryHint: .isDirectory)
    }

    // MARK: - Snapshot

    func loadSnapshot() -> PowerSnapshot? {
        guard let value: PowerSnapshot = load(
            PowerSnapshot.self, purpose: Self.snapshotPurpose, file: "power-snapshot"
        ), value.isValid
        else { return nil }
        return value
    }

    func save(_ snapshot: PowerSnapshot) throws {
        guard snapshot.isValid else { throw VaultError.corrupted }
        try save(snapshot, purpose: Self.snapshotPurpose, file: "power-snapshot")
    }

    func clearSnapshot() {
        removeSealed(prefix: "power-snapshot")
    }

    // MARK: - Input

    func loadInput() -> PowerInput? {
        guard let value: PowerInput = load(
            PowerInput.self, purpose: Self.inputPurpose, file: "power-input"
        ), value.isValid
        else { return nil }
        return value
    }

    func save(_ input: PowerInput) throws {
        guard input.isValid else { throw VaultError.corrupted }
        try save(input, purpose: Self.inputPurpose, file: "power-input")
    }

    func clearInput() {
        removeSealed(prefix: "power-input")
    }

    /// 删除该记录的所有版本文件；只删当前版本会让旧版本的密文永远留在磁盘上。
    private func removeSealed(prefix: String) {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else { return }
        for entry in entries
        where entry.lastPathComponent.hasPrefix(prefix) && entry.pathExtension == "sealed" {
            try? FileManager.default.removeItem(at: entry)
        }
    }

    // MARK: - Envelope

    private func file(named name: String) -> URL {
        directory.appending(path: "\(name).v\(version).sealed", directoryHint: .notDirectory)
    }

    private func load<T: Decodable>(_ type: T.Type, purpose: String, file name: String) -> T? {
        guard let vault else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: file(named: name)) else { return nil }
        defer { try? handle.close() }
        guard let raw = try? handle.read(upToCount: 64 * 1024 + 1), raw.count <= 64 * 1024,
              let envelope = try? JSONDecoder().decode(Envelope.self, from: raw),
              envelope.format == Self.format,
              envelope.version == version,
              envelope.purpose == purpose,
              let plain = try? vault.open(envelope.sealed, purpose: purpose),
              plain.count <= 32 * 1024
        else { return nil }
        return try? JSONDecoder().decode(type, from: plain)
    }

    private func save<T: Encodable>(_ value: T, purpose: String, file name: String) throws {
        try Task.checkCancellation()
        guard let vault else { throw VaultError.unavailable }
        let plain: Data
        do {
            plain = try JSONEncoder().encode(value)
        } catch {
            throw VaultError.failed
        }
        guard plain.count <= 32 * 1024 else { throw VaultError.failed }
        let sealed: Data
        do {
            sealed = try vault.seal(plain, purpose: purpose)
        } catch let error as VaultError {
            throw error
        } catch {
            throw VaultError.failed
        }
        let envelope = Envelope(format: Self.format, version: version, purpose: purpose, sealed: sealed)
        let data: Data
        do {
            data = try JSONEncoder().encode(envelope)
        } catch {
            throw VaultError.failed
        }
        do {
            try prepareDirectory()
            try data.write(to: file(named: name), options: [.atomic, .completeFileProtection])
        } catch {
            throw VaultError.failed
        }
    }

    private func prepareDirectory() throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = directory
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try target.setResourceValues(values)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path
        )
    }
}
