struct CampusMapPlaceGroup: Identifiable {
    enum Category: String, CaseIterable, Identifiable {
        case teaching, library, food, gate, residence, sport, service, landmark, medical, entrance, other

        var id: Self { self }

        var title: String {
            switch self {
            case .teaching: "教学楼"
            case .library: "图书馆"
            case .food: "食堂"
            case .gate: "校门"
            case .residence: "宿舍"
            case .sport: "体育场地"
            case .service: "生活服务"
            case .landmark: "校园地标"
            case .medical: "医疗"
            case .entrance: "楼门入口"
            case .other: "其他地点"
            }
        }
    }

    let category: Category
    let places: [MapPlace]
    var id: Category { category }

    static func make(from places: [MapPlace]) -> [Self] {
        let grouped = Dictionary(grouping: places.filter { $0.point != nil }) {
            Category(rawValue: $0.kind) ?? .other
        }
        return Category.allCases.compactMap { category in
            grouped[category].map { Self(category: category, places: $0) }
        }
    }
}
