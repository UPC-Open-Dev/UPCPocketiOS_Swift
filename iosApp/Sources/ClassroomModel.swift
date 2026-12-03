import Foundation
import Observation

enum ClassroomPeriodGroup: String, CaseIterable {
    case morning = "上午"
    case afternoon = "下午"
    case evening = "晚上"

    var periods: Set<Int> {
        switch self {
        case .morning: Set(1...5)
        case .afternoon: Set(6...9)
        case .evening: Set(10...13)
        }
    }
}

@MainActor
@Observable
final class ClassroomModel {
    private(set) var preferredCampus: CampusChoice
    private(set) var filters: ClassroomFilters
    private(set) var buildings = [ClassroomFilters.allBuildings]
    private(set) var availability: LoadPhase<ClassroomAvailability> = .idle

    private(set) var usesPresets = true
    private(set) var automaticQuery = UUID()

    let campusEnabled: Bool

    @ObservationIgnored private let service: any ClassroomService
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var queryID = UUID()

    private static let campusKey = "preferredCampus"

    init(service: any ClassroomService, campusEnabled: Bool = CampusAccess.build.classrooms, defaults: UserDefaults = .standard, now: Date = .now) {
        let preferred = defaults.string(forKey: Self.campusKey).flatMap(CampusChoice.init(rawValue:)) ?? .tangdaowan
        self.service = service
        self.campusEnabled = campusEnabled
        self.defaults = defaults
        self.preferredCampus = preferred
        self.filters = ClassroomFilters(campus: preferred, day: CampusClock.day(now))
    }

    func open(on date: Date = .now) async {
        guard campusEnabled else { return }
        filters = ClassroomFilters(campus: preferredCampus, day: CampusClock.day(date))
        buildings = [ClassroomFilters.allBuildings]
        usesPresets = true
        resetResult()
        await query()
    }

    func selectPreset(_ group: ClassroomPeriodGroup) {
        if !usesPresets {
            filters.periods = group.periods
        } else if group.periods.isSubset(of: filters.periods) {
            filters.periods.subtract(group.periods)
        } else {
            filters.periods.formUnion(group.periods)
        }
        usesPresets = true
        resetResult()
        automaticQuery = UUID()
    }

    func setPreferredCampus(_ campus: CampusChoice) {
        preferredCampus = campus
        defaults.set(campus.rawValue, forKey: Self.campusKey)
        selectCampus(campus)
    }

    func selectCampus(_ campus: CampusChoice) {
        guard campus != filters.campus else { return }
        filters.campus = campus
        filters.building = ClassroomFilters.allBuildings
        buildings = [ClassroomFilters.allBuildings]
        resetResult()
        if usesPresets { automaticQuery = UUID() }
    }

    func selectDate(_ date: Date) {
        let day = CampusClock.day(date)
        guard day != filters.day else { return }
        filters.day = day
        resetResult()
        if usesPresets { automaticQuery = UUID() }
    }

    func selectBuilding(_ building: String) {
        guard building != filters.building, buildings.contains(building) else { return }
        filters.building = building
        resetResult()
    }

    func togglePeriod(_ period: Int) {
        guard (1...13).contains(period) else { return }
        usesPresets = false
        if filters.periods.remove(period) == nil { filters.periods.insert(period) }
        resetResult()
    }

    func query() async {
        guard campusEnabled, !filters.periods.isEmpty, !availability.isLoading else { return }
        let request = filters
        let id = UUID()
        queryID = id
        availability = .loading
        let result = await service.query(request)
        guard id == queryID else { return }
        if case .success(let result) = result {
            buildings = result.buildings
            if !buildings.contains(request.building) { buildings.append(request.building) }
        }
        availability = LoadPhase(result)
    }

    private func resetResult() {
        queryID = UUID()
        availability = .idle
    }
}
