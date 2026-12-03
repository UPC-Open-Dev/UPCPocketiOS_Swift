import Foundation

actor ManualPowerStore: PowerStorage {
    private struct Record: Codable {
        let building: String
        let room: String
        let kwh: String
        let recordedAtEpochMillis: Int64

        var entry: PowerEntry {
            PowerEntry(building: building, room: room, kwh: kwh,
                       recordedAt: Date(timeIntervalSince1970: Double(recordedAtEpochMillis) / 1000))
        }

        var valid: Bool {
            [building, room].allSatisfy { value in
                value.contains { !$0.isWhitespace } && value.utf16.count <= 80 &&
                    !value.unicodeScalars.contains { $0.value <= 31 || (127...159).contains($0.value) }
            } && kwh.wholeMatch(of: /(?:0|[1-9][0-9]{0,6})(?:\.[0-9]{1,3})?/) != nil && recordedAtEpochMillis > 0
        }
    }

    private let directory: URL
    private var path: URL { directory.appending(path: "power.json") }

    init(directory: URL? = nil) {
        // KMP stores the most recent manual record here. Keep the same schema for downgrade.
        self.directory = directory ?? URL.applicationSupportDirectory.appending(path: "UPCPocketKit", directoryHint: .isDirectory)
    }

    func read() -> Result<PowerEntry, PocketIssue> {
        do {
            let handle = try FileHandle(forReadingFrom: path)
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: 16_385), data.count <= 16_384 else { return .failure(.storage) }
            let record = try JSONDecoder().decode(Record.self, from: data)
            return record.valid ? .success(record.entry) : .failure(.storage)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return .failure(.cacheMissing)
        } catch { return .failure(.storage) }
    }

    func save(building: String, room: String, kwh: String) -> Result<PowerEntry, PocketIssue> {
        let record = Record(building: building.powerTrimmed, room: room.powerTrimmed, kwh: kwh.powerTrimmed,
                            recordedAtEpochMillis: SchoolDocument.timestamp(Date()))
        guard record.valid else { return .failure(.invalidInput) }
        do {
            let data = try JSONEncoder().encode(record)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: path, options: [.atomic, .completeFileProtection])
            return .success(record.entry)
        } catch { return .failure(.storage) }
    }

    func clear() -> Result<Void, PocketIssue> {
        for item in [directory.appending(path: "power.pending"), path] {
            do { try FileManager.default.removeItem(at: item) }
            catch let error as CocoaError where error.code == .fileNoSuchFile {}
            catch { return .failure(.storage) }
        }
        return .success(())
    }
}

enum PowerEstimate {
    static func kwh(amount: String, unitPrice: String) -> String? {
        guard let cents = fixed(amount, scale: 2), let price = fixed(unitPrice, scale: 4), price > 0 else { return nil }
        let hundredths = (cents * 10_000 + price / 2) / price
        return "\(hundredths / 100)." + String(format: "%02d", Int(hundredths % 100))
    }

    private static func fixed(_ string: String, scale: Int) -> Int64? {
        let value = string.powerTrimmed
        let fields = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(fields.count), let whole = fields.first,
              whole.wholeMatch(of: /(?:0|[1-9][0-9]{0,6})/) != nil, let number = Int64(whole) else { return nil }
        let factor: Int64 = scale == 2 ? 100 : 10_000
        guard fields.count == 2 else { return number * factor }
        let decimal = fields[1]
        guard (1...scale).contains(decimal.count), decimal.allSatisfy({ $0.isASCII && $0.isNumber }),
              let fraction = Int64(decimal + String(repeating: "0", count: scale - decimal.count)) else { return nil }
        return number * factor + fraction
    }
}
