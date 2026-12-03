import Foundation

enum SchoolClassrooms {
    static func query(_ filters: ClassroomFilters, using transport: SchoolHTTP) async throws -> ClassroomAvailability {
        let building = filters.building.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let date = SchoolDocument.date(filters.day), !building.isEmpty, building.utf16.count <= 100,
              !building.unicodeScalars.contains(where: { $0.value <= 31 || (127...159).contains($0.value) }),
              !filters.periods.isEmpty, filters.periods.allSatisfy({ (1...13).contains($0) }) else {
            throw PocketIssue.invalidInput
        }
        let schoolCampus = filters.campus.name + "校区"
        let form = [("xq", schoolCampus), ("date", CampusClock.day(date)), ("lh", building)]
            + filters.periods.sorted().map { ("jc[]", String($0)) }
        let response = try await transport.request(.classrooms, form: form)
        let payload = try SchoolDocument.decode(Payload.self, from: response.body, authenticated: false)
        let known = try locations(payload.all)
        let free = try locations(payload.js)
        guard payload.js.groups.keys.allSatisfy({ payload.all.groups[$0] != nil }),
              free.allSatisfy({ known[$0.key] == $0.value }) else { throw PocketIssue.invalidResponse }
        var rooms: [AvailableClassroom] = []
        for (site, entries) in payload.all.groups.sorted(by: { $0.key < $1.key }) {
            for room in entries {
                guard let code = room.code.text, let name = room.name?.text,
                      room.campus?.text == schoolCampus, room.building?.text == site,
                      building == ClassroomFilters.allBuildings || building == site else { throw PocketIssue.invalidResponse }
                if free[code] != nil {
                    let capacity = room.capacity?.integer.flatMap { $0 > 0 ? $0 : nil }
                    rooms.append(AvailableClassroom(id: code, name: name, building: site, capacity: capacity))
                }
            }
        }
        var seen: Set<String> = [ClassroomFilters.allBuildings]
        var buildings = [ClassroomFilters.allBuildings]
        for row in payload.listLh {
            guard let id = row.id.text else { throw PocketIssue.invalidResponse }
            if seen.insert(id).inserted { buildings.append(id) }
        }
        return ClassroomAvailability(buildings: buildings, rooms: rooms)
    }

    private static func locations(_ rows: RoomGroups) throws -> [String: String] {
        var result: [String: String] = [:]
        for (building, rooms) in rows.groups {
            for room in rooms {
                guard let code = room.code.text, result[code] == nil,
                      !room.hasBuilding || room.building?.text == building else { throw PocketIssue.invalidResponse }
                result[code] = building
            }
        }
        return result
    }

    private struct Payload: Decodable {
        let all: RoomGroups
        let js: RoomGroups
        let listLh: [Building]
    }

    private struct Building: Decodable { let id: SchoolField }

    private struct RoomGroups: Decodable {
        let groups: [String: [Room]]

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let groups = try? container.decode([String: [Room]].self) {
                self.groups = groups
            } else if let array = try? decoder.unkeyedContainer(), array.isAtEnd {
                groups = [:]
            } else {
                throw PocketIssue.invalidResponse
            }
        }
    }

    private struct Room: Decodable {
        let code: SchoolField
        let name: SchoolField?
        let campus: SchoolField?
        let building: SchoolField?
        let capacity: SchoolField?
        let hasBuilding: Bool

        enum CodingKeys: String, CodingKey { case code, name, campus = "xqm", building = "jxlm", capacity = "num" }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            code = try container.decode(SchoolField.self, forKey: .code)
            name = try container.decodeIfPresent(SchoolField.self, forKey: .name)
            campus = try container.decodeIfPresent(SchoolField.self, forKey: .campus)
            building = try container.decodeIfPresent(SchoolField.self, forKey: .building)
            capacity = try container.decodeIfPresent(SchoolField.self, forKey: .capacity)
            hasBuilding = container.contains(.building)
        }
    }
}
