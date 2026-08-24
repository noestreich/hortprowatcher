import Foundation
import SwiftUI

@MainActor
final class AppSettings: ObservableObject {
    private var loaded = false
    private let defaults = UserDefaults.standard

    // MARK: Zugang
    @Published var email: String = "" { didSet { persist() } }

    /// Liegt im Schlüsselbund, nicht in den UserDefaults.
    var password: String {
        get { Keychain.get("portal-password") ?? "" }
        set {
            newValue.isEmpty ? Keychain.remove("portal-password")
                             : Keychain.set(newValue, for: "portal-password")
            objectWillChange.send()
        }
    }
    var hasPassword: Bool { !(Keychain.get("portal-password") ?? "").isEmpty }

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
    @Published var pushoverEnabled = false { didSet { persist() } }
    @Published var pushoverUser: String = "" { didSet { persist() } }
    @Published var localNotificationsEnabled = false { didSet { persist() } }

    var pushoverToken: String {
        get { Keychain.get("pushover-token") ?? "" }
        set {
            newValue.isEmpty ? Keychain.remove("pushover-token")
                             : Keychain.set(newValue, for: "pushover-token")
            objectWillChange.send()
        }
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
        pushoverEnabled = defaults.object(forKey: "pushoverEnabled") as? Bool ?? false
        pushoverUser = defaults.string(forKey: "pushoverUser") ?? ""
        localNotificationsEnabled = defaults.object(forKey: "localNotificationsEnabled") as? Bool ?? false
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
        defaults.set(pushoverEnabled, forKey: "pushoverEnabled")
        defaults.set(pushoverUser, forKey: "pushoverUser")
        defaults.set(localNotificationsEnabled, forKey: "localNotificationsEnabled")
    }

    // MARK: - Abgeleitetes

    var isConfigured: Bool { !email.isEmpty && hasPassword }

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
