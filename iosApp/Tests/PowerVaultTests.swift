import Security
import XCTest
@testable import UPCPocket

final class PowerVaultTests: XCTestCase {
    func testDeviceKeyReopensVersionTwoAndRejectsWrongPurposeAndTampering() async throws {
        let service = "test.upcpocket.power.\(UUID().uuidString)"
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer {
            try? FileManager.default.removeItem(at: folder)
            let lookup = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service
            ] as CFDictionary
            SecItemDelete(lookup)
        }
        let vault = PowerAuthenticatedVault(service: service)
        let value = Data("synthetic-room".utf8)
        let sealed = try vault.seal(value, purpose: "test.snapshot")
        let second = try vault.seal(value, purpose: "test.snapshot")
        XCTAssertNotEqual(sealed, second)
        XCTAssertEqual(try vault.open(sealed, purpose: "test.snapshot"), value)
        XCTAssertThrowsError(try vault.open(sealed, purpose: "test.input"))
        var tampered = sealed
        tampered[tampered.index(before: tampered.endIndex)] ^= 1
        XCTAssertThrowsError(try vault.open(tampered, purpose: "test.snapshot"))

        let store = PowerLocalStore(directory: folder, vault: vault, version: 2)
        let original = PowerInput(building: "synthetic-building", room: "synthetic-room")
        try await store.save(original)
        let stored = try Data(contentsOf: folder.appending(path: "power-input.v2.sealed"))
        XCTAssertFalse(String(decoding: stored, as: UTF8.self).contains(original.room))
        let reopened = PowerLocalStore(directory: folder, vault: PowerAuthenticatedVault(service: service), version: 2)
        let restored = await reopened.loadInput()
        XCTAssertEqual(restored, original)
        await reopened.clearInput()
        let removed = await reopened.loadInput()
        XCTAssertNil(removed)
    }

    func testUnavailableVaultCreatesNoPlaintext() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let store = PowerLocalStore(directory: folder, vault: nil, version: 2)
        do {
            try await store.save(PowerInput(building: "sample", room: "101"))
            XCTFail("Expected fail-closed storage")
        } catch VaultError.unavailable {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }
}
