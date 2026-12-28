import Foundation
import SwiftUI

@MainActor
final class AppSettings: ObservableObject {
    private var loaded = false
    private let defaults = UserDefaults.standard

    // MARK: Zugang
    @Published var email: String = "" { didSet { persist() } }

    /// Ob ein Passwort hinterlegt ist, wird als Flag gemerkt — sonst würde
    /// jeder Blick auf `isConfigured` den Schlüsselbund anfassen, und das
    /// passiert im Menüpanel im Sekundentakt. Das eigentliche Passwort wird
    /// nur beim tatsächlichen Login gelesen.
    @Published private(set) var hasPassword: Bool = false

    func setPassword(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Keychain.remove("portal-password")
        } else {
            Keychain.set(trimmed, for: "portal-password")
        }
        hasPassword = !trimmed.isEmpty
        defaults.set(hasPassword, forKey: "hasPassword")
    }

    /// Greift auf den Schlüsselbund zu — nur aufrufen, wenn wirklich angemeldet
    /// werden muss.
    func readPassword() -> String {
        let value = Keychain.get("portal-password") ?? ""
        if value.isEmpty, hasPassword {
            // Eintrag wurde ausserhalb der App entfernt: Flag nachziehen.
            hasPassword = false
            defaults.set(false, forKey: "hasPassword")
        }
        return value
    }

    // MARK: iServ (optional)
    @Published private(set) var iservHost: String = ""
    @Published private(set) var iservUsername: String = ""
    @Published private(set) var hasIServPassword: Bool = false

    /// Übernimmt alle drei Angaben auf einmal — erst auf Knopfdruck. Würde schon
    /// beim Tippen gespeichert, könnte eine Abfrage das Passwort an eine halb
    /// eingegebene Adresse schicken. `password == nil` lässt das alte stehen.
    func setIServ(host: String, username: String, password: String?) {
        iservHost = host
        iservUsername = username
        if let password {
            if password.isEmpty {
                Keychain.remove("iserv-password")
            } else {
                Keychain.set(password, for: "iserv-password")
            }
            hasIServPassword = !password.isEmpty
        }
        defaults.set(iservHost, forKey: "iservHost")
        defaults.set(iservUsername, forKey: "iservUsername")
        defaults.set(hasIServPassword, forKey: "hasIServPassword")
    }

    /// Arten von iServ-Benachrichtigungen, die schon vorkamen (Schlüssel -> Name).
    /// Füllt sich selbst, weil IServ keine Liste aller Arten anbietet.
    @Published private(set) var iservKinds = AppSettings.knownIServKinds
    /// Die einzige Art, deren Schlüssel gesichert bekannt ist.
    private static let knownIServKinds = ["parentletter": "Elternbriefe"]
    @Published private(set) var iservMuted: Set<String> = []

    func registerIServKinds(_ found: [String: String]) {
        let merged = iservKinds.merging(found) { known, _ in known }
        guard merged != iservKinds else { return }
        iservKinds = merged
        defaults.set(merged, forKey: "iservKinds")
    }

    func setIServKind(_ key: String, muted: Bool) {
        if muted { iservMuted.insert(key) } else { iservMuted.remove(key) }
        defaults.set(Array(iservMuted), forKey: "iservMuted")
    }

    func resetIServKinds() {
        iservKinds = Self.knownIServKinds
        iservMuted = []
        defaults.removeObject(forKey: "iservKinds")
        defaults.removeObject(forKey: "iservMuted")
    }

    /// Greift auf den Schlüsselbund zu — nur bei abgelaufener Sitzung aufrufen.
    func readIServPassword() -> String { Keychain.get("iserv-password") ?? "" }

    // MARK: Abfrage
    @Published var intervalMinutes: Int = 5 { didSet { persist() } }
    @Published var restrictToActiveHours: Bool = true { didSet { persist() } }
    @Published var activeStartHour: Int = 6 { didSet { persist() } }
    @Published var activeStartMinute: Int = 30 { didSet { persist() } }
    @Published var activeEndHour: Int = 19 { didSet { persist() } }
    @Published var activeEndMinute: Int = 0 { didSet { persist() } }
    @Published var weekdaysOnly: Bool = true { didSet { persist() } }

    // MARK: Ereignisse
    @Published var watchPresences = true { didSet { persist() } }
    @Published var watchMessages = true { didSet { persist() } }
    @Published var watchNews = true { didSet { persist() } }
    @Published var watchVotings = true { didSet { persist() } }

    // MARK: Benachrichtigung
    @Published var iMessageEnabled = true { didSet { persist() } }
    @Published var recipients: [String] = [] { didSet { persist() } }
    @Published var emailEnabled = false { didSet { persist() } }
    @Published var emailRecipients: [String] = [] { didSet { persist() } }
    @Published var pushoverEnabled = false { didSet { persist() } }
    @Published var pushoverUser: String = "" { didSet { persist() } }
    @Published var localNotificationsEnabled = false { didSet { persist() } }

    /// Ebenfalls gecacht: `notificationConfig()` wird pro Ereignis gebaut.
    @Published private(set) var hasPushoverToken: Bool = false
    private var pushoverTokenCache: String?

    func setPushoverToken(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Keychain.remove("pushover-token")
        } else {
            Keychain.set(trimmed, for: "pushover-token")
        }
        pushoverTokenCache = trimmed
        hasPushoverToken = !trimmed.isEmpty
        defaults.set(hasPushoverToken, forKey: "hasPushoverToken")
    }

    func readPushoverToken() -> String {
        if let cached = pushoverTokenCache { return cached }
        let value = Keychain.get("pushover-token") ?? ""
        pushoverTokenCache = value
        return value
    }

    // MARK: - Laden / Sichern

    init() {
        email = defaults.string(forKey: "email") ?? ""
        intervalMinutes = defaults.object(forKey: "intervalMinutes") as? Int ?? 5
        restrictToActiveHours = defaults.object(forKey: "restrictToActiveHours") as? Bool ?? true
        activeStartHour = defaults.object(forKey: "activeStartHour") as? Int ?? 6
        activeStartMinute = defaults.object(forKey: "activeStartMinute") as? Int ?? 30
        activeEndHour = defaults.object(forKey: "activeEndHour") as? Int ?? 19
        activeEndMinute = defaults.object(forKey: "activeEndMinute") as? Int ?? 0
        weekdaysOnly = defaults.object(forKey: "weekdaysOnly") as? Bool ?? true
        watchPresences = defaults.object(forKey: "watchPresences") as? Bool ?? true
        watchMessages = defaults.object(forKey: "watchMessages") as? Bool ?? true
        watchNews = defaults.object(forKey: "watchNews") as? Bool ?? true
        watchVotings = defaults.object(forKey: "watchVotings") as? Bool ?? true
        iMessageEnabled = defaults.object(forKey: "iMessageEnabled") as? Bool ?? true
        recipients = defaults.stringArray(forKey: "recipients") ?? []
        emailEnabled = defaults.bool(forKey: "emailEnabled")
        emailRecipients = defaults.stringArray(forKey: "emailRecipients") ?? []
        iservHost = defaults.string(forKey: "iservHost") ?? ""
        iservUsername = defaults.string(forKey: "iservUsername") ?? ""
        iservKinds = defaults.dictionary(forKey: "iservKinds") as? [String: String]
            ?? Self.knownIServKinds
        iservMuted = Set(defaults.stringArray(forKey: "iservMuted") ?? [])
        hasIServPassword = defaults.bool(forKey: "hasIServPassword")
        pushoverEnabled = defaults.object(forKey: "pushoverEnabled") as? Bool ?? false
        pushoverUser = defaults.string(forKey: "pushoverUser") ?? ""
        localNotificationsEnabled = defaults.object(forKey: "localNotificationsEnabled") as? Bool ?? false
        // Einmalige Übernahme: vor Einführung der Flags war der Schlüsselbund
        // die einzige Quelle. Ohne das stünde nach dem Update "nicht
        // eingerichtet" da, obwohl alles hinterlegt ist.
        if defaults.object(forKey: "hasPassword") == nil {
            hasPassword = !(Keychain.get("portal-password") ?? "").isEmpty
            defaults.set(hasPassword, forKey: "hasPassword")
        } else {
            hasPassword = defaults.bool(forKey: "hasPassword")
        }

        if defaults.object(forKey: "hasPushoverToken") == nil {
            hasPushoverToken = !(Keychain.get("pushover-token") ?? "").isEmpty
            defaults.set(hasPushoverToken, forKey: "hasPushoverToken")
        } else {
            hasPushoverToken = defaults.bool(forKey: "hasPushoverToken")
        }
        loaded = true
    }

    private func persist() {
        guard loaded else { return }
        defaults.set(email, forKey: "email")
        defaults.set(intervalMinutes, forKey: "intervalMinutes")
        defaults.set(restrictToActiveHours, forKey: "restrictToActiveHours")
        defaults.set(activeStartHour, forKey: "activeStartHour")
        defaults.set(activeStartMinute, forKey: "activeStartMinute")
        defaults.set(activeEndHour, forKey: "activeEndHour")
        defaults.set(activeEndMinute, forKey: "activeEndMinute")
        defaults.set(weekdaysOnly, forKey: "weekdaysOnly")
        defaults.set(watchPresences, forKey: "watchPresences")
        defaults.set(watchMessages, forKey: "watchMessages")
        defaults.set(watchNews, forKey: "watchNews")
        defaults.set(watchVotings, forKey: "watchVotings")
        defaults.set(iMessageEnabled, forKey: "iMessageEnabled")
        defaults.set(recipients, forKey: "recipients")
        defaults.set(emailEnabled, forKey: "emailEnabled")
        defaults.set(emailRecipients, forKey: "emailRecipients")
        defaults.set(pushoverEnabled, forKey: "pushoverEnabled")
        defaults.set(pushoverUser, forKey: "pushoverUser")
        defaults.set(localNotificationsEnabled, forKey: "localNotificationsEnabled")
    }

    // MARK: - Abgeleitetes

    var isConfigured: Bool { !email.isEmpty && hasPassword }
    var isIServConfigured: Bool {
        !iservHost.isEmpty && !iservUsername.isEmpty && hasIServPassword
    }
    var iservURL: URL? {
        guard isIServConfigured, let url = URL(string: "https://" + iservHost),
              url.host != nil else { return nil }
        return url
    }
    var hasAnySource: Bool { isConfigured || isIServConfigured }

    /// Liegt "jetzt" im konfigurierten Abfragefenster?
    func isWithinActiveWindow(_ date: Date = Date()) -> Bool {
        guard restrictToActiveHours else { return true }
        let cal = Calendar.current
        if weekdaysOnly {
            let weekday = cal.component(.weekday, from: date)   // 1 = Sonntag
            if weekday == 1 || weekday == 7 { return false }
        }
        let minutes = cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
        let start = activeStartHour * 60 + activeStartMinute
        let end = activeEndHour * 60 + activeEndMinute
        return start <= end ? (minutes >= start && minutes <= end)
                            : (minutes >= start || minutes <= end)   // über Mitternacht
    }

    /// Empfänger, an die tatsächlich verschickt wird.
    var activeRecipients: [String] {
        guard iMessageEnabled else { return [] }
        return recipients.map { $0.trimmingCharacters(in: .whitespaces) }
                         .filter { !$0.isEmpty }
    }
}
