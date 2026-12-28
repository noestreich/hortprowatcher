import SwiftUI

struct LogView: View {
    @EnvironmentObject private var log: LogStore

    @State private var search = ""
    @State private var filter: LogEntry.Kind?
    @State private var showClearConfirm = false

    private var filtered: [LogEntry] {
        log.entries.filter { entry in
            let matchesKind = filter == nil || entry.kind == filter
            guard matchesKind else { return false }
            guard !search.isEmpty else { return true }
            let haystack = [entry.title, entry.detail, entry.kidName,
                            entry.notified.joined(separator: " ")].joined(separator: " ")
            return haystack.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            Divider()

            if filtered.isEmpty {
                ContentUnavailableView(
                    log.entries.isEmpty ? "Noch nichts passiert" : "Nichts gefunden",
                    systemImage: log.entries.isEmpty ? "clock" : "magnifyingglass",
                    description: Text(log.entries.isEmpty
                        ? "Sobald sich im Portal etwas tut, steht es hier."
                        : "Andere Suche oder anderen Filter probieren."))
            } else {
                List(filtered) { entry in
                    LogRow(entry: entry)
                        .listRowSeparator(.visible)
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 620, minHeight: 380)
        .searchable(text: $search, prompt: "Verlauf durchsuchen")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showClearConfirm = true
                } label: {
                    Label("Leeren", systemImage: "trash")
                }
                .disabled(log.entries.isEmpty)
                .confirmationDialog("Verlauf leeren?", isPresented: $showClearConfirm) {
                    Button("Leeren", role: .destructive) { log.clear() }
                } message: {
                    Text("Betrifft nur die Anzeige — der gemerkte Zustand "
                       + "bleibt erhalten, es wird also nichts doppelt gemeldet.")
                }
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                FilterChip(title: "Alle", symbol: "tray.full",
                           active: filter == nil, tint: .accentColor) { filter = nil }
                ForEach(LogEntry.Kind.allCases, id: \.self) { kind in
                    let count = log.entries.filter { $0.kind == kind }.count
                    if count > 0 {
                        FilterChip(title: "\(kind.label) (\(count))", symbol: kind.symbol,
                                   active: filter == kind, tint: kind.tint) {
                            filter = filter == kind ? nil : kind
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }
}

private struct FilterChip: View {
    let title: String
    let symbol: String
    let active: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.caption)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(active ? tint.opacity(0.18) : Color.secondary.opacity(0.09)))
                .foregroundStyle(active ? tint : .secondary)
        }
        .buttonStyle(.plain)
    }
}

private struct LogRow: View {
    let entry: LogEntry

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: entry.kind.symbol)
                .foregroundStyle(entry.kind.tint)
                .font(.system(size: 14))
                .frame(width: 20)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.title).fontWeight(.medium)
                    if !entry.kidName.isEmpty {
                        Text(entry.kidName)
                            .font(.caption2)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.14)))
                            .foregroundStyle(.secondary)
                    }
                }
                if !entry.detail.isEmpty {
                    Text(entry.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                deliveryLine
                if let link = entry.link {
                    Link(destination: link) {
                        Label("Im Browser öffnen", systemImage: "arrow.up.right.square")
                    }
                    .font(.caption)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(entry.date, format: .dateTime.hour().minute())
                    .font(.callout).monospacedDigit()
                Text(entry.date, format: .dateTime.day().month().year())
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }

    /// Wer erreicht wurde — und wer nicht. Stille Zustellfehler sind
    /// bei einem Watcher das Schlimmste, also stehen sie hier explizit.
    @ViewBuilder
    private var deliveryLine: some View {
        if !entry.notified.isEmpty || !entry.deliveryFailures.isEmpty {
            HStack(spacing: 10) {
                if !entry.notified.isEmpty {
                    Label(entry.notified.joined(separator: ", "),
                          systemImage: "paperplane.fill")
                        .font(.caption2).foregroundStyle(.green)
                }
                if !entry.deliveryFailures.isEmpty {
                    Label("nicht zugestellt: \(entry.deliveryFailures.joined(separator: ", "))",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2).foregroundStyle(.red)
                }
            }
        } else if entry.kind.isNotifiable {
            Label("nicht gemeldet", systemImage: "bell.slash")
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }
}
