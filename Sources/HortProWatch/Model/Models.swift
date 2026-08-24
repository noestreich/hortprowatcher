import Foundation

// MARK: - API-Hüllen

/// Alle Antworten des Portals sehen so aus: {"success":true,"data":…}
struct Envelope<T: Decodable>: Decodable {
    let success: Bool
    let data: T?
}

/// Sammel-Endpunkte liefern {"count":N,"rows":[…]} — aber nur, wenn
/// Paging-Parameter mitgeschickt wurden. Ohne sie kommt ein nacktes Array.
/// Deshalb dekodieren wir beides.
struct Page<T: Decodable>: Decodable {
    let count: Int
    let rows: [T]

    init(from decoder: Decoder) throws {
        if let single = try? decoder.container(keyedBy: CodingKeys.self),
           let rows = try? single.decode([T].self, forKey: .rows) {
            self.rows = rows
            self.count = (try? single.decode(Int.self, forKey: .count)) ?? rows.count
        } else {
            let list = try decoder.singleValueContainer().decode([T].self)
            self.rows = list
            self.count = list.count
        }
    }

    private enum CodingKeys: String, CodingKey { case count, rows }
}

// MARK: - Fachliche Objekte

struct PortalUser: Decodable {
    let id: String
    let firstname: String?
    let lastname: String?
    let email: String?
}

struct Kid: Decodable, Identifiable {
    let id: String
    let firstName: String?
    let lastName: String?
    let group: String?
    let institution: Institution?

    var displayName: String { firstName ?? "Kind" }

    private enum CodingKeys: String, CodingKey {
        case id
        case firstName = "first_name"
        case lastName = "last_name"
        case group = "kid_group"
        case institution
    }

    struct Institution: Decodable {
        let title: String?
    }
}

struct Presence: Decodable, Identifiable {
    let id: String
    let dateStart: Date
    let dateEnd: Date?
    let duration: Int?

    /// Kein Ende gesetzt heißt: das Kind ist gerade in der Einrichtung.
    var isOpen: Bool { dateEnd == nil }

    private enum CodingKeys: String, CodingKey {
        case id
        case dateStart = "date_start"
        case dateEnd = "date_end"
        case duration
    }
}

struct PortalMessage: Decodable, Identifiable {
    let id: String
    let title: String?
    let body: String?
    let fromName: String?
    let isIncoming: Bool?
    let isRead: Bool?
    let latestMessageDate: Date?
    let needSignature: Bool?
    let hasSignature: Bool?
    let filesCount: Int?

    private enum CodingKeys: String, CodingKey {
        case id, title, body
        case fromName = "from_name"
        case isIncoming = "is_incoming"
        case isRead = "is_read"
        case latestMessageDate = "latest_message_date"
        case needSignature = "need_signature"
        case hasSignature = "has_signature"
        case filesCount = "filesCount"
    }
}

struct NewsItem: Decodable, Identifiable {
    let id: String
    let title: String?
    let showFrom: Date?

    private enum CodingKeys: String, CodingKey {
        case id, title
        case showFrom = "show_from"
    }
}

struct Voting: Decodable, Identifiable {
    let id: String
    let title: String?
    let closed: Bool?
    let dateEnd: Date?
    let answer: AnswerStub?

    var isAnswered: Bool { answer != nil }

    private enum CodingKeys: String, CodingKey {
        case id, title, closed
        case dateEnd = "date_end"
        case answer = "Answer"
    }

    struct AnswerStub: Decodable { let id: String? }
}

struct MessageCount: Decodable {
    let inbox: Int?
    let outbox: Int?
}

// MARK: - Anzeige-Status je Kind

struct KidStatus: Identifiable, Equatable {
    let id: String
    var name: String
    var group: String
    var institution: String
    var presentSince: Date?
    var lastArrival: Date?
    var lastDeparture: Date?
    var lastDurationMinutes: Int?
    var inboxCount: Int = 0

    var isPresent: Bool { presentSince != nil }
}
