import Foundation
import SwiftUI

struct LogEntry: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case arrival, departure, message, reply, news, voting, iserv, poll, error

        var label: String {
            switch self {
            case .arrival: return "Angekommen"
            case .departure: return "Abgemeldet"
            case .message: return "Nachricht"
            case .reply: return "Antwort"
            case .news: return "Aushang"
            case .voting: return "Abfrage"
            case .iserv: return "iServ"
            case .poll: return "Abfragelauf"
            case .error: return "Fehler"
            }
        }

        var symbol: String {
            switch self {
            case .arrival: return "figure.walk.arrival"
            case .departure: return "figure.walk.departure"
            case .message: return "envelope.fill"
            case .reply: return "arrowshape.turn.up.left.fill"
            case .news: return "newspaper.fill"
            case .voting: return "checklist"
            case .iserv: return "graduationcap.fill"
            case .poll: return "arrow.clockwise"
            case .error: return "exclamationmark.triangle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .arrival: return .green
            case .departure: return .orange
            case .message, .reply: return .blue
            case .news: return .purple
            case .voting: return .pink
            case .iserv: return .indigo
            case .poll: return .secondary
            case .error: return .red
            }
        }

        /// Ereignisse, die eine Benachrichtigung auslösen.
        var isNotifiable: Bool {
            switch self {
            case .poll, .error: return false
            default: return true
            }
        }
    }

    var id = UUID()
    var date = Date()
    var kind: Kind
    var title: String
    var detail: String = ""
    var kidName: String = ""
    /// Wer tatsächlich benachrichtigt wurde — leer heißt: niemand.
    var notified: [String] = []
    /// Fehlgeschlagene Zustellungen, damit stille Ausfälle sichtbar werden.
    var deliveryFailures: [String] = []
    /// Adresse zum Öffnen im Browser. Optional, damit ältere log.json lesbar bleiben.
    var link: URL?
}

@MainActor
final class LogStore: ObservableObject {
    @Published private(set) var entries: [LogEntry] = []

    private let limit = 800
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init() {
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        load()
    }

    func append(_ entry: LogEntry) {
        entries.insert(entry, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        save()
    }

    /// Nachträglich vermerken, wen wir erreicht haben.
    func markNotified(_ id: UUID, ok: [String], failed: [String]) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].notified = ok
        entries[index].deliveryFailures = failed
        save()
    }

    func clear() {
        entries = []
        save()
    }

    var lastPoll: Date? {
        entries.first(where: { $0.kind == .poll })?.date
    }

    private func load() {
        guard let data = try? Data(contentsOf: AppPaths.log),
              let decoded = try? decoder.decode([LogEntry].self, from: data)
        else { return }
        entries = decoded
    }

    private func save() {
        guard let data = try? encoder.encode(entries) else { return }
        try? data.write(to: AppPaths.log, options: .atomic)
    }
}
