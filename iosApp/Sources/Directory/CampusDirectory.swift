import Foundation

struct DirectoryPhone: Decodable {
    let number: String
    private let labelValue: String?
    var label: String { labelValue ?? "" }

    private enum CodingKeys: String, CodingKey { case number, labelValue = "label" }
}

struct DirectoryOffice: Decodable {
    let id: String
    let unit: String
    let name: String
    let campus: String
    let phones: [DirectoryPhone]
    let sources: [String]
    private let aliasValues: [String]?
    private let addressValue: String?
    private let checkedOnValue: String?

    var aliases: [String] { aliasValues ?? [] }
    var address: String { addressValue ?? "" }
    var checkedOn: String { checkedOnValue ?? "" }

    private enum CodingKeys: String, CodingKey {
        case id, unit, name, campus, phones, sources
        case aliasValues = "aliases", addressValue = "address", checkedOnValue = "checkedOn"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        unit = try values.decode(String.self, forKey: .unit)
        name = try values.decode(String.self, forKey: .name)
        campus = try values.decode(String.self, forKey: .campus)
        phones = try values.decode([DirectoryPhone].self, forKey: .phones)
        sources = try values.decode([String].self, forKey: .sources)
        aliasValues = try values.overridable([String].self, forKey: .aliasValues)
        addressValue = try values.overridable(String.self, forKey: .addressValue)
        checkedOnValue = try values.overridable(String.self, forKey: .checkedOnValue)
    }
}

extension DirectoryPhone {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        number = try values.decode(String.self, forKey: .number)
        labelValue = try values.overridable(String.self, forKey: .labelValue)
    }
}

private extension KeyedDecodingContainer {
    /// A missing field uses the bundled catalog's default. Explicit null is invalid.
    func overridable<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        contains(key) ? try decode(type, forKey: key) : nil
    }
}

struct CampusDirectory {
    private struct Catalog: Decodable { let offices: [DirectoryOffice] }

    private struct IndexedOffice {
        let office: DirectoryOffice
        let terms: [String]

        init(_ office: DirectoryOffice) {
            self.office = office
            terms = ([office.unit, office.name, office.address] + office.aliases
                + office.phones.flatMap { [$0.number, $0.label] }).map { $0.lowercased() }
        }
    }

    private let byCampus: [String: [IndexedOffice]]

    init?(data: Data) {
        guard let offices = try? JSONDecoder().decode(Catalog.self, from: data).offices, !offices.isEmpty,
              Set(offices.map(\.id)).count == offices.count,
              offices.allSatisfy(Self.isValid) else { return nil }
        byCampus = Dictionary(grouping: offices.map(IndexedOffice.init), by: { $0.office.campus })
    }

    func search(campus: String, keyword: String) -> [DirectoryOffice] {
        let terms = keyword.lowercased().split(whereSeparator: \.isWhitespace)
        return byCampus[campus, default: []].compactMap { entry in
            terms.allSatisfy { term in entry.terms.contains { $0.contains(term) } } ? entry.office : nil
        }
    }

    private static func isValid(_ office: DirectoryOffice) -> Bool {
        let phone = /(?:0532[- ]?)?8[0-9]{7}/
        let source = /https:\/\/[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*\.upc\.edu\.cn(?:\/[^\s]*)?/
        return [office.id, office.unit, office.name].allSatisfy { $0.contains { !$0.isWhitespace } }
            && ["tdw", "gzk"].contains(office.campus)
            && !office.phones.isEmpty && office.phones.allSatisfy { $0.number.wholeMatch(of: phone) != nil }
            && !office.sources.isEmpty && office.sources.allSatisfy { $0.wholeMatch(of: source) != nil }
    }
}
