import Foundation
import Observation

/// 宿舍电量页面的状态机。
///
/// 安全约束：
/// - 查询结果只在校验“楼号 + 房间号 + 数值格式”后才进入快照；
/// - 歧义候选绝不替换上一次成功值；
/// - 本机没有加密组件时不保存任何用户输入或结果；
/// - 用户改动输入会立即作废旧请求，旧结果不会挂到新输入下面。
@MainActor
@Observable
final class PowerQueryModel {
    var campus: PowerCampus = .tangdaowan
    var buildings: [String] = []
    var building = ""
    var room = ""
    var loadingBuildings = false
    var buildingsError: String?
    var buildingWarning: String?
    var querying = false
    var error: String?
    var candidates: [PowerCandidate] = []
    var snapshot: PowerSnapshot?
    var persistenceNotice: String?

    private let service = ElectricityService()
    private let store = PowerLocalStore()
    private var requestID = UUID()
    private var started = false
    private var inputSave: Task<Void, Never>?
    private var queryTask: Task<Void, Never>?

    static var nativeQueryEnabled: Bool {
        #if DEBUG || CAMPUS_POWER_PILOT
        true
        #else
        false
        #endif
    }

    var persistenceAvailable: Bool { VaultProvider.isAvailable }

    var canQuery: Bool {
        !querying && PowerSnapshot.isValidTarget(building) && PowerSnapshot.isValidTarget(room)
    }

    /// 首页卡片用的一行摘要；没有记录时说明在线查询方式。
    var summary: String {
        guard let snapshot else { return "原生查询 · 加密保存" }
        return "\(snapshot.building) \(snapshot.room) · \(snapshot.kwh) 度"
    }

    func start() async {
        guard Self.nativeQueryEnabled else { return }
        guard !started else { return }
        started = true
        snapshot = await store.loadSnapshot()
        if let saved = await store.loadInput(), building.isEmpty, room.isEmpty {
            building = saved.building
            room = saved.room
        }
        if buildings.isEmpty { await loadBuildings() }
    }

    func loadBuildings() async {
        guard !loadingBuildings else { return }
        loadingBuildings = true
        buildingsError = nil
        defer { loadingBuildings = false }
        do {
            let list = try await service.buildings()
            buildings = list
            let target = building.powerTrimmed
            buildingWarning = !target.isEmpty && !list.contains(target)
                ? "上次保存的楼号不在学校当前列表里，请重新选择。"
                : nil
        } catch is CancellationError {
            return
        } catch {
            buildingsError = error.localizedDescription
        }
    }

    func invalidate() {
        queryTask?.cancel()
        queryTask = nil
        requestID = UUID()
        candidates = []
        error = nil
        querying = false
    }

    func query() {
        guard !querying else { return }
        let targetBuilding = building.powerTrimmed
        let targetRoom = room.powerTrimmed
        guard PowerSnapshot.isValidTarget(targetBuilding) else {
            error = "请先选择楼号。"
            return
        }
        guard PowerSnapshot.isValidTarget(targetRoom) else {
            error = "请填写有效的房间号。"
            return
        }

        let id = UUID()
        requestID = id
        querying = true
        error = nil
        candidates = []
        persistenceNotice = nil

        queryTask = Task {
            // 无论走哪个分支都要复位按钮状态；早退不能把界面卡在“正在查询…”。
            defer { if id == requestID { querying = false } }
            do {
                let outcome = try await service.query(building: targetBuilding, room: targetRoom)
                guard id == requestID else { return }
                switch outcome {
                case .reading(let reading):
                    let value = PowerSnapshot(
                        building: reading.building, room: reading.room, kwh: reading.kwh, fetchedAt: .now
                    )
                    guard value.isValid else {
                        self.error = "学校返回的剩余电量格式不可识别，未保存。"
                        return
                    }
                    guard id == requestID else { return }
                    snapshot = value
                    await persistIfPossible(value, id: id)
                case .ambiguous(let list):
                    candidates = list
                }
            } catch is CancellationError {
                return
            } catch {
                guard id == requestID else { return }
                self.error = error.localizedDescription
            }
        }
    }

    func selectCandidate(_ candidate: PowerCandidate) {
        guard PowerSnapshot.isValidTarget(candidate.room) else { return }
        room = candidate.room
        candidates = []
        error = nil
        scheduleInputSave()
    }

    func clear() {
        queryTask?.cancel()
        queryTask = nil
        inputSave?.cancel()
        requestID = UUID()
        building = ""
        room = ""
        candidates = []
        error = nil
        querying = false
        persistenceNotice = nil
        buildingWarning = nil
        snapshot = nil
        Task {
            await store.clearSnapshot()
            await store.clearInput()
        }
    }

    func scheduleInputSave() {
        inputSave?.cancel()
        guard persistenceAvailable else { return }
        inputSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            await self.persistInput()
        }
    }

    private func persistIfPossible(_ snapshot: PowerSnapshot, id: UUID) async {
        // 清除记录会取消 queryTask 并换掉 requestID；落盘前再确认一次，
        // 避免“刚清除，旧请求又把密文写回来”。
        guard id == requestID else { return }
        await persistInput(id: id)
        guard id == requestID else { return }
        do {
            try await store.save(snapshot)
        } catch {
            guard id == requestID else { return }
            persistenceNotice = "结果已显示，但本机加密记录不可用，未保存。"
        }
    }

    private func persistInput(id: UUID? = nil) async {
        if let id, id != requestID { return }
        let value = PowerInput(building: building.powerTrimmed, room: room.powerTrimmed)
        guard value.isValid else { return }
        do {
            try await store.save(value)
        } catch {
            // 输入保存失败不影响查询；加密组件缺失时保持静默，界面用固定提示说明。
        }
    }
}
