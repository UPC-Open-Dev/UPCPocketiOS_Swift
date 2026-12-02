import Foundation
import Observation

struct PowerEntry: Equatable, Sendable {
    let building: String
    let room: String
    let kwh: String
    let recordedAt: Date
}

protocol PowerStorage: Sendable {
    func read() async -> Result<PowerEntry, PocketIssue>
    func save(building: String, room: String, kwh: String) async -> Result<PowerEntry, PocketIssue>
    func clear() async -> Result<Void, PocketIssue>
}

@MainActor
@Observable
final class PowerModel {
    private(set) var entry: PowerEntry?
    private(set) var issue: String?
    private(set) var busy = false
    private(set) var estimate: String?
    private(set) var estimateIssue: String?
    @ObservationIgnored private let storage: any PowerStorage
    @ObservationIgnored private var generation = UUID()

    private static let sharedStorage = ManualPowerStore()

    init() { storage = Self.sharedStorage }
    init(storage: any PowerStorage) { self.storage = storage }
    var summary: String { entry.map { "\($0.building) \($0.room) · \($0.kwh) 度（手工记录）" } ?? "尚无电量记录" }

    func restore() async {
        guard !busy else { return }
        let id = generation
        let result = await storage.read()
        guard id == generation, !busy else { return }
        switch result {
        case .success(let value):
            entry = value
            issue = nil
        case .failure(.cacheMissing):
            entry = nil
            issue = nil
        case .failure(let error): issue = error.detail
        }
    }
    func save(building: String, room: String, kwh: String) async {
        guard !busy else { return }
        generation = UUID()
        busy = true
        let result = await storage.save(building: building, room: room, kwh: kwh)
        busy = false
        switch result {
        case .success(let value): entry = value; issue = nil
        case .failure(let error): issue = error == .invalidInput ? "请填写楼号、房间号和有效电量（最多三位小数）。" : error.detail
        }
    }
    func calculate(amount: String, price: String) {
        if let value = PowerEstimate.kwh(amount: amount, unitPrice: price) {
            estimate = value
            estimateIssue = nil
        } else {
            estimate = nil
            estimateIssue = "请填写有效金额和大于零的单价；金额最多两位、单价最多四位小数。"
        }
    }
    func clearEstimate() { estimate = nil; estimateIssue = nil }
    func clear() async {
        guard !busy else { return }
        generation = UUID()
        busy = true
        let result = await storage.clear()
        busy = false
        switch result {
        case .success: entry = nil; issue = nil
        case .failure(let error): issue = error.detail
        }
    }
}
