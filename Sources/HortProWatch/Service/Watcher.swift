import Foundation
import SwiftUI

/// Gemerkter Zustand zwischen zwei Läufen — nur so lässt sich "neu" von
/// "kennen wir schon" unterscheiden.
struct WatchState: Codable {
    struct PresenceMark: Codable { var end: Date? }

    var presences: [String: [String: PresenceMark]] = [:]
    var messages: [String: [String: Date]] = [:]
    var news: [String: [String]] = [:]
    var votings: [String: [String]] = [:]
    /// Kinder, deren Ausgangszustand bereits erfasst ist. Ohne das würde der
    /// erste Lauf die komplette Historie als "neu" melden.
    var seededKids: [String] = []
    var lastPoll: Date?
    /// Bekannte iServ-Benachrichtigungen; `nil` heisst: Ausgangszustand noch
    /// nicht erfasst. Optional, damit ältere state.json lesbar bleiben.
    var iservSeen: [Int]?
}

struct WatchEvent {
    var kind: LogEntry.Kind
    var title: String
    var detail: String
    var kidName: String
    /// Ziel beim Klick; ohne Angabe die Startseite des Eltern-Portals.
    var link: URL? = PortalClient.baseURL
    /// Nur in den Verlauf, keine Benachrichtigung.
    var muted = false
}

@MainActor
final class Watcher: ObservableObject {
    @Published private(set) var kidStatuses: [KidStatus] = []
    @Published private(set) var isPolling = false
    @Published private(set) var lastPoll: Date?
    @Published private(set) var nextPoll: Date?
    @Published private(set) var portalError: String?
    @Published private(set) var iservError: String?
    /// Ungelesene iServ-Benachrichtigungen; `nil` = noch nicht abgefragt.
    @Published private(set) var iservUnread: Int?
    @Published private(set) var isRunning = false

    /// Beide Quellen laufen unabhängig: fällt eine aus, meldet die andere weiter.
    var lastError: String? {
        let parts = [portalError, iservError.map { "iServ: \($0)" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    private let client = PortalClient()
    private let iserv = IServClient()
    /// Nach abgelehnter Anmeldung nicht alle paar Minuten weiterprobieren —
    /// das könnte das Konto sperren. Erst ein Klick des Nutzers löst das wieder.
    private var iservBlocked = false
    private let settings: AppSettings
    private let log: LogStore
    private var state = WatchState()
    private var loopTask: Task<Void, Never>?

    init(settings: AppSettings, log: LogStore) {
        self.settings = settings
        self.log = log
        loadState()
        lastPoll = state.lastPoll
    }

    // MARK: - Schleife

    func start() {
        guard loopTask == nil else { return }
        isRunning = true
        scheduleNext(from: Date())
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self else { return }
                await self.tick()
            }
        }
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
        isRunning = false
        nextPoll = nil
    }

    func restartInterval() {
        scheduleNext(from: lastPoll ?? Date())
    }

    private func scheduleNext(from date: Date) {
        let interval = TimeInterval(max(1, settings.intervalMinutes) * 60)
        nextPoll = date.addingTimeInterval(interval)
    }

    private func tick() async {
        guard isRunning, !isPolling, let due = nextPoll, Date() >= due else { return }
        if settings.restrictToActiveHours, !settings.isWithinActiveWindow() {
            scheduleNext(from: Date())      // Fenster zu — später nochmal schauen
            return
        }
        await poll()
    }

    // MARK: - Ein Durchlauf

    func poll(force: Bool = false) async {
        guard !isPolling else { return }
        guard settings.hasAnySource else {
            portalError = "Zugangsdaten fehlen."
            return
        }
        isPolling = true
        defer {
            isPolling = false
            lastPoll = Date()
            state.lastPoll = lastPoll
            scheduleNext(from: Date())
            saveState()
        }

        if settings.isConfigured { await pollPortal() } else { portalError = nil }
        if settings.isIServConfigured { await pollIServ(force: force) }
    }

    private func pollPortal() async {
        do {
            // Sitzung hält Wochen — das Passwort wird nur geholt, wenn sie
            // tatsächlich abgelaufen ist.
            if await !client.isSessionAlive() {
                let password = settings.readPassword()
                guard !password.isEmpty else { throw PortalError.noCredentials }
                try await client.login(email: settings.email, password: password)
            }
            let kids = try await client.kids()
            var events: [WatchEvent] = []
            var statuses: [KidStatus] = []

            for kid in kids {
                let seeded = state.seededKids.contains(kid.id)
                var status = KidStatus(id: kid.id,
                                       name: kid.displayName,
                                       group: kid.group ?? "",
                                       institution: kid.institution?.title ?? "")

                if settings.watchPresences {
                    events += await checkPresences(kid: kid, seeded: seeded, status: &status)
                }
                if settings.watchMessages {
                    events += await checkMessages(kid: kid, seeded: seeded, status: &status)
                }
                if settings.watchNews {
                    events += await checkNews(kid: kid, seeded: seeded)
                }
                if settings.watchVotings {
                    events += await checkVotings(kid: kid, seeded: seeded)
                }

                if !seeded {
                    state.seededKids.append(kid.id)
                    log.append(LogEntry(kind: .poll,
                                        title: "Ausgangszustand erfasst",
                                        detail: "Ab jetzt wird nur noch Neues gemeldet.",
                                        kidName: kid.displayName))
                }
                statuses.append(status)
            }

            kidStatuses = statuses
            portalError = nil
            for event in events { await record(event) }

        } catch {
            let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            portalError = text
            log.append(LogEntry(kind: .error, title: "Abfrage fehlgeschlagen", detail: text))
        }
    }

    // MARK: - iServ

    private func pollIServ(force: Bool) async {
        if force { iservBlocked = false }
        guard !iservBlocked else { return }
        do {
            guard let server = settings.iservURL else { throw IServError.invalidHost }
            let settings = self.settings
            let items = try await iserv.notifications(
                server: server, username: settings.iservUsername,
                password: { await settings.readIServPassword() })
            iservError = nil
            iservUnread = items.count
            settings.registerIServKinds(Dictionary(items.map { ($0.kindKey, $0.module) },
                                                   uniquingKeysWith: { first, _ in first }))

            let known = state.iservSeen
            let fresh = Self.unseen(items, known: known ?? [])
            // Die höchsten IDs genügen; ältere tauchen nicht wieder auf.
            state.iservSeen = Array(Set((known ?? []) + items.map(\.id)).sorted().suffix(1000))

            guard known != nil else {
                log.append(LogEntry(kind: .poll, title: "iServ: Ausgangszustand erfasst",
                                    detail: "\(items.count) ungelesen. "
                                          + "Ab jetzt wird nur noch Neues gemeldet."))
                return
            }
            for item in fresh {
                await record(.init(kind: .iserv, title: "iServ — \(item.module)",
                                   detail: item.text, kidName: "",
                                   link: item.link(on: server),
                                   muted: settings.iservMuted.contains(item.kindKey)))
            }
        } catch {
            let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            iservBlocked = (error as? IServError)?.needsUserAction ?? false
            iservError = text
            log.append(LogEntry(kind: .error, title: "iServ-Abfrage fehlgeschlagen", detail: text))
        }
    }

    /// Unbekannte Benachrichtigungen, älteste zuerst.
    nonisolated static func unseen(_ items: [IServNotification],
                                   known: [Int]) -> [IServNotification] {
        let seen = Set(known)
        return items.filter { !seen.contains($0.id) }.sorted { $0.id < $1.id }
    }

    /// Prüft neue Zugangsdaten sofort. Bei anderem Server oder Account beginnt
    /// der Vergleich von vorn, weil die IDs dort nichts bedeuten.
    func connectIServ(host: String, username: String, password: String?) async {
        while isPolling { try? await Task.sleep(nanoseconds: 200_000_000) }
        if host != settings.iservHost || username != settings.iservUsername {
            state.iservSeen = nil
            settings.resetIServKinds()
        }
        await iserv.signOut()       // sonst prüfte die alte Sitzung, nicht das Passwort
        settings.setIServ(host: host, username: username, password: password)
        await poll(force: true)
        if iservError == nil, !isRunning { start() }
    }

    func disconnectIServ() async {
        while isPolling { try? await Task.sleep(nanoseconds: 200_000_000) }
        await iserv.signOut()
        settings.setIServ(host: "", username: "", password: "")
        settings.resetIServKinds()
        state.iservSeen = nil
        saveState()
        iservError = nil
        iservUnread = nil
    }

    // MARK: - Prüfungen

    private func checkPresences(kid: Kid, seeded: Bool,
                                status: inout KidStatus) async -> [WatchEvent] {
        guard let rows = try? await client.presences(kidId: kid.id, limit: 10) else { return [] }
        var known = state.presences[kid.id] ?? [:]
        var events: [WatchEvent] = []

        for row in rows {
            let previous = known[row.id]
            // Unbekannt oder zuletzt ohne Ende gesehen -> ein Ende ist neu.
            let wasOpen = previous.map { $0.end == nil } ?? true

            if previous == nil, row.isOpen {
                if seeded {
                    events.append(.init(kind: .arrival,
                                        title: "\(kid.displayName) ist angekommen",
                                        detail: "Angemeldet um \(Self.time(row.dateStart)) Uhr.",
                                        kidName: kid.displayName))
                }
            } else if let end = row.dateEnd, wasOpen {
                // Deckt auch den Fall ab, dass An- und Abmeldung zwischen zwei
                // Läufen passiert sind — sonst fiele der Tag stumm durch.
                if seeded {
                    var detail = "Abgemeldet um \(Self.time(end)) Uhr "
                        + "(seit \(Self.time(row.dateStart)))."
                    if let minutes = row.duration {
                        detail += " Anwesend \(Self.duration(minutes))."
                    }
                    events.append(.init(kind: .departure,
                                        title: "\(kid.displayName) hat sich abgemeldet",
                                        detail: detail,
                                        kidName: kid.displayName))
                }
            }
            known[row.id] = WatchState.PresenceMark(end: row.dateEnd)
        }

        if let open = rows.first(where: { $0.isOpen }) {
            status.presentSince = open.dateStart
            status.lastArrival = open.dateStart
        } else if let recent = rows.first {
            status.lastArrival = recent.dateStart
            status.lastDeparture = recent.dateEnd
            status.lastDurationMinutes = recent.duration
        }

        if known.count > 200 {
            let keep = Set(rows.map(\.id))
            known = known.filter { keep.contains($0.key) }
        }
        state.presences[kid.id] = known
        return events
    }

    private func checkMessages(kid: Kid, seeded: Bool,
                               status: inout KidStatus) async -> [WatchEvent] {
        if let counts = try? await client.messageCount(kidId: kid.id) {
            status.inboxCount = counts.inbox ?? 0
        }
        guard let rows = try? await client.messages(kidId: kid.id) else { return [] }
        var known = state.messages[kid.id] ?? [:]
        var events: [WatchEvent] = []

        for row in rows {
            let latest = row.latestMessageDate ?? Date.distantPast
            if known[row.id] == nil {
                if seeded, row.isIncoming == true {
                    var notes: [String] = []
                    if row.needSignature == true, row.hasSignature != true {
                        notes.append("Unterschrift nötig")
                    }
                    if let files = row.filesCount, files > 0 {
                        notes.append("\(files) Anhang")
                    }
                    let suffix = notes.isEmpty ? "" : " [\(notes.joined(separator: ", "))]"
                    events.append(.init(
                        kind: .message,
                        title: "Neue Nachricht — \(kid.displayName)",
                        detail: "\(row.title ?? "Ohne Betreff") "
                              + "(von \(row.fromName ?? "Hort"))\(suffix)",
                        kidName: kid.displayName))
                }
            } else if known[row.id] != latest, seeded {
                events.append(.init(kind: .reply,
                                    title: "Antwort im Verlauf — \(kid.displayName)",
                                    detail: row.title ?? "Ohne Betreff",
                                    kidName: kid.displayName))
            }
            known[row.id] = latest
        }

        if known.count > 200 {
            let keep = Set(rows.map(\.id))
            known = known.filter { keep.contains($0.key) }
        }
        state.messages[kid.id] = known
        return events
    }

    private func checkNews(kid: Kid, seeded: Bool) async -> [WatchEvent] {
        guard let rows = try? await client.news(kidId: kid.id) else { return [] }
        var known = Set(state.news[kid.id] ?? [])
        var events: [WatchEvent] = []
        for row in rows where !known.contains(row.id) {
            if seeded {
                events.append(.init(kind: .news,
                                    title: "Neuer Aushang — \(kid.displayName)",
                                    detail: row.title ?? "Ohne Titel",
                                    kidName: kid.displayName))
            }
            known.insert(row.id)
        }
        state.news[kid.id] = Array(known.suffix(200))
        return events
    }

    private func checkVotings(kid: Kid, seeded: Bool) async -> [WatchEvent] {
        guard let rows = try? await client.votings(kidId: kid.id) else { return [] }
        var known = Set(state.votings[kid.id] ?? [])
        var events: [WatchEvent] = []
        for row in rows where !known.contains(row.id) {
            if seeded, row.closed != true, !row.isAnswered {
                var detail = row.title ?? "Ohne Titel"
                if let end = row.dateEnd { detail += " — bis \(Self.day(end))" }
                events.append(.init(kind: .voting,
                                    title: "Neue Abfrage — \(kid.displayName)",
                                    detail: detail,
                                    kidName: kid.displayName))
            }
            known.insert(row.id)
        }
        state.votings[kid.id] = Array(known.suffix(200))
        return events
    }

    // MARK: - Melden und protokollieren

    private func record(_ event: WatchEvent) async {
        let entry = LogEntry(kind: event.kind, title: event.title,
                             detail: event.detail, kidName: event.kidName,
                             link: event.link)
        log.append(entry)

        let config = notificationConfig()
        guard event.kind.isNotifiable, !event.muted, config.hasAnyChannel else { return }
        let report = await Notifier.send(title: event.title, body: event.detail,
                                         link: event.link,
                                         settings: config)
        log.markNotified(entry.id, ok: report.delivered, failed: report.failed)
    }

    func notificationConfig() -> NotificationConfig {
        NotificationConfig(iMessageRecipients: settings.activeRecipients,
                           emailRecipients: settings.emailEnabled ? settings.emailRecipients : [],
                           pushoverEnabled: settings.pushoverEnabled,
                           pushoverToken: settings.pushoverEnabled ? settings.readPushoverToken() : "",
                           pushoverUser: settings.pushoverUser,
                           localNotifications: settings.localNotificationsEnabled)
    }

    /// Setzt den gemerkten Zustand zurück — der nächste Lauf gilt wieder als
    /// erster und meldet nichts.
    func resetState() {
        state = WatchState()
        saveState()
        kidStatuses = []
    }

    func signOut() async {
        await client.signOut()
        portalError = "Abgemeldet."
    }

    // MARK: - Zustand sichern

    private func loadState() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: AppPaths.state),
              let decoded = try? decoder.decode(WatchState.self, from: data)
        else { return }
        state = decoded
    }

    private func saveState() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: AppPaths.state, options: .atomic)
    }

    // MARK: - Formatierung

    static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter.string(from: date)
    }

    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        if hours > 0 && rest > 0 { return "\(hours) h \(rest) min" }
        if hours > 0 { return "\(hours) h" }
        return "\(rest) min"
    }
}
