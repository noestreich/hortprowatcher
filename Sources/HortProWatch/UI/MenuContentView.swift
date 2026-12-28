import SwiftUI

struct MenuContentView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var watcher: Watcher
    @EnvironmentObject private var log: LogStore
    @Environment(\.openWindow) private var openWindow

    /// Treibt die Restzeit-Anzeige an, ohne dass der Watcher dafür publizieren muss.
    @State private var now = Date()
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if !settings.hasAnySource {
                notConfigured
            } else if settings.isConfigured, watcher.kidStatuses.isEmpty {
                Text("Noch keine Daten — einmal „Jetzt prüfen“ auslösen.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(watcher.kidStatuses) { status in
                    KidStatusRow(status: status)
                }
            }

            if settings.isIServConfigured, let unread = watcher.iservUnread {
                Label(unread == 0 ? "iServ: nichts Ungelesenes" : "iServ: \(unread) ungelesen",
                      systemImage: "graduationcap")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let error = watcher.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            recentActivity
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 340)
        .onReceive(ticker) { now = $0 }
    }

    // MARK: - Bausteine

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("HortPRO Watcher").font(.headline)
                Spacer()
                // Beschriftet, sonst ist nicht erkennbar, was der Schalter tut.
                Toggle(isOn: Binding(
                    get: { watcher.isRunning },
                    set: { $0 ? watcher.start() : watcher.stop() })) {
                    Text("Überwachung").font(.callout)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(watcher.isRunning
                      ? "Überwachung läuft — Portal und iServ werden regelmäßig abgefragt."
                      : "Überwachung pausiert — es wird nichts abgefragt.")
            }

            if !watcher.isRunning {
                Label("Pausiert — es wird nichts abgefragt und nichts gemeldet.",
                      systemImage: "pause.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var notConfigured: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Noch nicht eingerichtet", systemImage: "person.crop.circle.badge.questionmark")
                .font(.callout.weight(.medium))
            Text("Trage in den Einstellungen deinen Portal-Zugang ein.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var recentActivity: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Letzte Ereignisse").font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(pollDescription).font(.caption).foregroundStyle(.secondary)
            }
            if log.entries.isEmpty {
                Text("Noch nichts passiert.").font(.caption).foregroundStyle(.tertiary)
            } else {
                ForEach(log.entries.prefix(3)) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: entry.kind.symbol)
                            .foregroundStyle(entry.kind.tint)
                            .frame(width: 14)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.title).font(.caption).lineLimit(1)
                            if !entry.notified.isEmpty {
                                Text("gemeldet an \(entry.notified.joined(separator: ", "))")
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer()
                        Text(entry.date, format: .dateTime.hour().minute())
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    Task { await watcher.poll(force: true) }
                } label: {
                    Label(watcher.isPolling ? "Prüfe…" : "Jetzt prüfen",
                          systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .disabled(watcher.isPolling || !settings.hasAnySource)

                Button {
                    open("log")
                } label: {
                    Label("Verlauf", systemImage: "list.bullet.rectangle")
                        .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 8) {
                Button {
                    open("settings")
                } label: {
                    Label("Einstellungen", systemImage: "gearshape")
                        .frame(maxWidth: .infinity)
                }
                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Label("Beenden", systemImage: "power").frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - Hilfen

    private func open(_ id: String) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        openWindow(id: id)
    }

    private var pollDescription: String {
        if watcher.isPolling { return "läuft gerade…" }
        guard watcher.isRunning else { return "pausiert" }
        if settings.restrictToActiveHours, !settings.isWithinActiveWindow(now) {
            return "außerhalb des Fensters"
        }
        guard let next = watcher.nextPoll else { return "—" }
        let seconds = max(0, Int(next.timeIntervalSince(now)))
        return seconds >= 60 ? "nächste Prüfung in \(seconds / 60) min"
                             : "nächste Prüfung in \(seconds) s"
    }
}

private struct KidStatusRow: View {
    let status: KidStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle()
                    .fill(status.isPresent ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 8, height: 8)
                Text(status.name).font(.callout.weight(.semibold))
                if !status.group.isEmpty {
                    Text(status.group).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if status.inboxCount > 0 {
                    Text("\(status.inboxCount)")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor))
                        .foregroundStyle(.white)
                }
            }
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var detail: String {
        if let since = status.presentSince {
            return "Anwesend seit \(Watcher.time(since)) Uhr"
        }
        if let end = status.lastDeparture, let start = status.lastArrival {
            var text = "Zuletzt da am \(Watcher.day(start)), "
                     + "\(Watcher.time(start))–\(Watcher.time(end)) Uhr"
            if let minutes = status.lastDurationMinutes {
                text += " (\(Watcher.duration(minutes)))"
            }
            return text
        }
        return "Nicht angemeldet"
    }
}
