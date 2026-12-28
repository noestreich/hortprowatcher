import ServiceManagement
import SwiftUI

struct SettingsView: View {
    /// Bewusst keine TabView: macOS 26 rendert deren Leiste in die Titelleiste
    /// und klappt sie bei schmalen Fenstern in ein "»"-Überlaufmenü. Eine
    /// segmentierte Auswahl bleibt bei jeder Breite sichtbar und berechenbar.
    enum Tab: String, CaseIterable, Identifiable {
        case access = "HortPRO"
        case iserv = "iServ"
        case notification = "Benachrichtigung"
        case schedule = "Abfrage"

        var id: Self { self }

        var symbol: String {
            switch self {
            case .access: return "person.badge.key"
            case .iserv: return "graduationcap"
            case .notification: return "bell"
            case .schedule: return "clock"
            }
        }
    }

    @State private var tab: Tab

    init(initial: Tab = .access) {
        _tab = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { item in
                    Label(item.rawValue, systemImage: item.symbol).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 508)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Divider()

            // Feste Höhe, sonst springt das Fenster bei jedem Tabwechsel.
            Group {
                switch tab {
                case .access: AccessTab()
                case .iserv: IServTab()
                case .notification: NotificationTab()
                case .schedule: ScheduleTab()
                }
            }
            .frame(height: 460)
        }
        // Kein .frame(maxHeight: .infinity) und kein
        // .windowResizability(.contentSize): beides macht die Höhe
        // unbestimmt, und dann entsteht das Fenster gar nicht erst.
        // Stattdessen feste Grösse über AppKit — dann gibt es auch keinen
        // Leerraum, in dem die Leiste herumrutschen könnte.
        .frame(width: 540)
        .background(WindowConfigurator { window in
            // Einstellungsfenster fester Grösse — so ist es auf dem Mac üblich.
            window.styleMask.remove(.resizable)
            // macOS stellt die zuletzt gespeicherte Fenstergrösse wieder her,
            // und die hängt an der Szenen-ID. Ohne das Zurücksetzen bliebe ein
            // einmal aufgezogenes Fenster für immer zu gross.
            window.setContentSize(NSSize(width: 540, height: 512))
        })
    }
}

// MARK: - Zugang

private struct AccessTab: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var watcher: Watcher

    @State private var password = ""
    @State private var status: String?
    @State private var statusIsError = false
    @State private var busy = false
    @State private var showResetConfirm = false

    var body: some View {
        Form {
            Section {
                TextField("E-Mail", text: $settings.email)
                    .textContentType(.username)
                SecureField("Passwort", text: $password)
                    .textContentType(.password)
                    .onSubmit(save)
            } header: {
                Text("HortPRO Eltern-Portal")
            } footer: {
                Text("Das Passwort liegt im Schlüsselbund, nicht in den Einstellungen. "
                   + "Die Sitzung hält bis zu acht Wochen und verlängert sich bei jeder Abfrage.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Button(busy ? "Melde an…" : "Anmelden und prüfen", action: save)
                        .disabled(busy || settings.email.isEmpty
                                  || (password.isEmpty && !settings.hasPassword))
                    Spacer()
                    if settings.hasPassword {
                        Label("Passwort gesichert", systemImage: "checkmark.seal.fill")
                            .font(.caption).foregroundStyle(.green)
                    }
                }
                if let status {
                    Label(status, systemImage: statusIsError
                          ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(statusIsError ? .red : .green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section {
                Button("Abmelden und Sitzung verwerfen") {
                    Task { await watcher.signOut() }
                    status = "Sitzung verworfen."
                    statusIsError = false
                }
                Button("Gemerkten Zustand zurücksetzen", role: .destructive) {
                    showResetConfirm = true
                }
                .confirmationDialog("Zustand zurücksetzen?",
                                    isPresented: $showResetConfirm) {
                    Button("Zurücksetzen", role: .destructive) {
                        watcher.resetState()
                        status = "Zustand geleert — die nächste Abfrage meldet nichts."
                        statusIsError = false
                    }
                } message: {
                    Text("Die nächste Abfrage gilt dann wieder als erste und "
                       + "benachrichtigt nicht. Nützlich, wenn der Verlauf durcheinander ist.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { if settings.hasPassword { password = "••••••••••••" } }
    }

    private func save() {
        if !password.isEmpty, !password.hasPrefix("••") {
            settings.setPassword(password)
        }
        busy = true
        status = nil
        Task {
            await watcher.poll(force: true)
            busy = false
            if let error = watcher.portalError {
                status = error
                statusIsError = true
            } else {
                let names = watcher.kidStatuses.map(\.name).joined(separator: ", ")
                status = names.isEmpty ? "Angemeldet." : "Angemeldet — gefunden: \(names)"
                statusIsError = false
                if !watcher.isRunning { watcher.start() }
            }
        }
    }
}

// MARK: - iServ

private struct IServTab: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var watcher: Watcher

    private static let mask = "••••••••••••"

    // Entwurf: übernommen wird erst mit "Anmelden und prüfen".
    @State private var host = ""
    @State private var username = ""
    @State private var password = ""
    @State private var status: String?
    @State private var statusIsError = false
    @State private var busy = false

    private var canSave: Bool {
        !busy && !IServClient.normalizeHost(host).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
    }

    var body: some View {
        Form {
            Section {
                TextField("Server", text: $host, prompt: Text("meine-schule.de"))
                TextField("Account", text: $username, prompt: Text("vorname.nachname"))
                    .textContentType(.username)
                SecureField("Passwort", text: $password)
                    .textContentType(.password)
                    .onSubmit { if canSave { save() } }
            } header: {
                Text("iServ-Schulserver (optional)")
            } footer: {
                Text("Meldet alles, was in iServ an der Glocke auftaucht, zum Beispiel neue "
                   + "Elternbriefe. Es wird nur gelesen: In iServ bleibt alles ungelesen, "
                   + "bis du es dort öffnest. Das Passwort liegt im Schlüsselbund.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Button(busy ? "Melde an…" : "Anmelden und prüfen", action: save)
                        .disabled(!canSave)
                    Spacer()
                    if settings.hasIServPassword {
                        Label("Passwort gesichert", systemImage: "checkmark.seal.fill")
                            .font(.caption).foregroundStyle(.green)
                    }
                }
                if let status {
                    Label(status, systemImage: statusIsError
                          ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(statusIsError ? .red : .green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if settings.isIServConfigured {
                Section {
                    Button("iServ-Zugang entfernen", role: .destructive) {
                        Task {
                            await watcher.disconnectIServ()
                            (host, username, password) = ("", "", "")
                            status = "Zugang entfernt."
                            statusIsError = false
                        }
                    }
                    .disabled(busy)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            host = settings.iservHost
            username = settings.iservUsername
            password = settings.hasIServPassword ? Self.mask : ""
        }
    }

    private func save() {
        host = IServClient.normalizeHost(host)
        username = username.trimmingCharacters(in: .whitespaces)
        busy = true
        status = nil
        Task {
            await watcher.connectIServ(host: host, username: username,
                                       password: password == Self.mask ? nil : password)
            busy = false
            statusIsError = watcher.iservError != nil
            status = watcher.iservError
                ?? "Angemeldet — \(watcher.iservUnread ?? 0) ungelesene Benachrichtigungen."
        }
    }
}

// MARK: - Benachrichtigung

private struct NotificationTab: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var watcher: Watcher

    @State private var newRecipient = ""
    @State private var newEmail = ""
    @State private var pushoverToken = ""
    @State private var testResult: String?

    var body: some View {
        Form {
            Section {
                Toggle("Per iMessage benachrichtigen", isOn: $settings.iMessageEnabled)

                if settings.iMessageEnabled {
                    ForEach(settings.recipients, id: \.self) { recipient in
                        HStack {
                            Image(systemName: recipient.contains("@")
                                  ? "envelope" : "iphone")
                                .foregroundStyle(.secondary)
                            Text(recipient)
                            Spacer()
                            Button {
                                settings.recipients.removeAll { $0 == recipient }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                        }
                    }

                    HStack {
                        TextField("Rufnummer oder Apple-ID", text: $newRecipient)
                            .onSubmit(addRecipient)
                        Button("Hinzufügen", action: addRecipient)
                            .disabled(newRecipient.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            } header: {
                Text("iMessage")
            } footer: {
                Text("Deutsche Rufnummern werden automatisch nach +49 umgeschrieben — "
                   + "iMessage braucht die internationale Form. Läuft die "
                   + "Nachrichten-App nicht, startet sie die App vor dem Versand "
                   + "im Hintergrund und wartet, bis der iMessage-Account "
                   + "verbunden ist.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Per E-Mail benachrichtigen", isOn: $settings.emailEnabled)
                if settings.emailEnabled {
                    ForEach(settings.emailRecipients, id: \.self) { address in
                        HStack {
                            Image(systemName: "envelope").foregroundStyle(.secondary)
                            Text(address)
                            Spacer()
                            Button {
                                settings.emailRecipients.removeAll { $0 == address }
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    HStack {
                        TextField("E-Mail-Adresse", text: $newEmail).onSubmit(addEmail)
                        Button("Hinzufügen", action: addEmail)
                            .disabled(!newEmail.contains("@"))
                    }
                }
            } header: {
                Text("E-Mail (optional)")
            } footer: {
                Text("Verschickt über Apple Mail auf diesem Mac, mit dem dort "
                   + "eingerichteten Account. Beim ersten Mal fragt macOS nach der Erlaubnis.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Zusätzlich über Pushover", isOn: $settings.pushoverEnabled)
                if settings.pushoverEnabled {
                    TextField("User Key", text: $settings.pushoverUser)
                    SecureField("API Token", text: $pushoverToken)
                        .onChange(of: pushoverToken) { _, value in
                            if !value.hasPrefix("••") { settings.setPushoverToken(value) }
                        }
                }
            } header: {
                Text("Pushover (optional)")
            } footer: {
                Text("Eigener Benachrichtigungskanal mit echten Prioritäten — "
                   + "unabhängig von Messages.app.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Mitteilung auf diesem Mac anzeigen",
                       isOn: $settings.localNotificationsEnabled)
                    .onChange(of: settings.localNotificationsEnabled) { _, on in
                        if on { Task { _ = await Notifier.requestLocalAuthorization() } }
                    }
            } footer: {
                Text("Ein Klick auf die Mitteilung öffnet den Inhalt im Browser: bei iServ "
                   + "direkt den Elternbrief, bei HortPRO das Eltern-Portal.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Button("Testnachricht an alle Empfänger senden") {
                    Task { await sendTest() }
                }
                .disabled(!watcher.notificationConfig().hasAnyChannel)
                if let testResult {
                    Text(testResult).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { if settings.hasPushoverToken { pushoverToken = "••••••••" } }
    }

    private func addEmail() {
        let address = newEmail.trimmingCharacters(in: .whitespaces)
        guard address.contains("@"), !settings.emailRecipients.contains(address) else { return }
        settings.emailRecipients.append(address)
        newEmail = ""
    }

    private func addRecipient() {
        let normalized = Self.normalize(newRecipient)
        guard !normalized.isEmpty, !settings.recipients.contains(normalized) else { return }
        settings.recipients.append(normalized)
        newRecipient = ""
    }

    /// 0151 12345678 -> +4915112345678. iMessage findet die Nationalform
    /// sonst nicht zuverlässig.
    static func normalize(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.contains("@") || trimmed.hasPrefix("+") {
            return trimmed
        }
        let digits = trimmed.filter { $0.isNumber }
        if digits.hasPrefix("00") { return "+" + digits.dropFirst(2) }
        if digits.hasPrefix("0") { return "+49" + digits.dropFirst() }
        return trimmed
    }

    private func sendTest() async {
        testResult = "Sende…"
        let report = await Notifier.send(
            title: "HortPRO Watcher — Test",
            body: "Beispielmeldung: Dein Kind hat sich abgemeldet um 14:31 Uhr "
                + "(seit 07:52).",
            link: settings.iservURL?.appendingPathComponent("iserv/") ?? PortalClient.baseURL,
            settings: watcher.notificationConfig())
        var lines: [String] = []
        if !report.delivered.isEmpty {
            lines.append("Zugestellt an \(report.delivered.joined(separator: ", "))")
        }
        if !report.failed.isEmpty {
            lines.append("Fehlgeschlagen: \(report.failed.joined(separator: ", "))")
        }
        testResult = lines.isEmpty ? "Kein Kanal aktiv." : lines.joined(separator: " · ")
    }
}

// MARK: - Abfrage

private struct ScheduleTab: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var watcher: Watcher

    @State private var launchAtLogin = false
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Stepper(value: $settings.intervalMinutes, in: 1...120) {
                    HStack {
                        Text("Alle")
                        Text("\(settings.intervalMinutes) Minuten")
                            .monospacedDigit().fontWeight(.medium)
                    }
                }
                .onChange(of: settings.intervalMinutes) { _, _ in
                    watcher.restartInterval()
                }
            } header: {
                Text("Abfrageintervall")
            } footer: {
                Text("Wirkt sofort. Zum Vergleich: die Weboberfläche fragt selbst "
                   + "alle 30 Sekunden ab — fünf Minuten sind sehr zurückhaltend.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Nur in einem Zeitfenster abfragen",
                       isOn: $settings.restrictToActiveHours)
                if settings.restrictToActiveHours {
                    HStack {
                        Text("Von")
                        Picker("", selection: $settings.activeStartHour) {
                            ForEach(0..<24, id: \.self) { Text(String(format: "%02d", $0)) }
                        }.labelsHidden().frame(width: 64)
                        Picker("", selection: $settings.activeStartMinute) {
                            ForEach([0, 15, 30, 45], id: \.self) {
                                Text(String(format: "%02d", $0))
                            }
                        }.labelsHidden().frame(width: 64)
                        Text("bis")
                        Picker("", selection: $settings.activeEndHour) {
                            ForEach(0..<24, id: \.self) { Text(String(format: "%02d", $0)) }
                        }.labelsHidden().frame(width: 64)
                        Picker("", selection: $settings.activeEndMinute) {
                            ForEach([0, 15, 30, 45], id: \.self) {
                                Text(String(format: "%02d", $0))
                            }
                        }.labelsHidden().frame(width: 64)
                    }
                    Toggle("Nur an Werktagen", isOn: $settings.weekdaysOnly)
                }
            } header: {
                Text("Zeitfenster")
            }

            Section("Worauf achten (HortPRO)") {
                Toggle("An- und Abmeldung", isOn: $settings.watchPresences)
                Toggle("Nachrichten und Antworten", isOn: $settings.watchMessages)
                Toggle("Aushänge", isOn: $settings.watchNews)
                Toggle("Abfragen", isOn: $settings.watchVotings)
            }

            if settings.isIServConfigured {
                Section {
                    ForEach(settings.iservKinds.sorted { $0.value < $1.value }, id: \.key) { kind in
                        Toggle(kind.value, isOn: Binding(
                            get: { !settings.iservMuted.contains(kind.key) },
                            set: { settings.setIServKind(kind.key, muted: !$0) }))
                    }
                } header: {
                    Text("Worauf achten (iServ)")
                } footer: {
                    Text("Neue Arten erscheinen hier von selbst, sobald die erste Meldung "
                       + "eintrifft, und sind zunächst an. Abgeschaltetes steht weiter im "
                       + "Verlauf, wird aber nicht gemeldet.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle("Beim Anmelden starten", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, wanted in
                        setLaunchAtLogin(wanted)
                    }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } footer: {
                Text("Ein Watcher, der nach dem Neustart nicht von selbst läuft, "
                   + "meldet auch nichts.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private func setLaunchAtLogin(_ wanted: Bool) {
        do {
            if wanted {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            // Klappt nur mit gültiger Signatur; ohne Rückmeldung würde der
            // Schalter still zurückspringen.
            loginError = "Konnte nicht gesetzt werden: \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
