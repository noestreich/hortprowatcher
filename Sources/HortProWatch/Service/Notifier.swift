import AppKit
import Foundation
import UserNotifications

struct DeliveryReport {
    var delivered: [String] = []
    var failed: [String] = []
}

/// Verschickt Meldungen per iMessage, E-Mail, Pushover und/oder lokaler Mitteilung.
enum Notifier {

    /// Der Text kommt über argv ins AppleScript, nicht per String-Einbau.
    /// Sonst zerlegen Anführungszeichen oder Umlaute im Nachrichtentitel
    /// das Skript.
    private static let iMessageScript = """
    on run argv
        set targetHandle to item 1 of argv
        set messageText to item 2 of argv
        tell application "Messages"
            set targetAccount to 1st account whose service type = iMessage
            send messageText to participant targetHandle of targetAccount
        end tell
    end run
    """

    static func send(title: String,
                     body: String,
                     link: URL? = nil,
                     settings: NotificationConfig) async -> DeliveryReport {
        var report = DeliveryReport()
        let text = title + "\n" + body

        if !settings.iMessageRecipients.isEmpty {
            // Erst prüfen, dann senden: ohne laufende Nachrichten-App mit
            // verbundenem Account geht der Versand sonst wortlos schief.
            if let problem = await ensureMessagesReady() {
                for handle in settings.iMessageRecipients {
                    report.failed.append("\(handle) (\(problem))")
                }
            } else {
                for handle in settings.iMessageRecipients {
                    if let problem = await sendIMessage(to: handle, text: text) {
                        report.failed.append("\(handle) (\(problem))")
                    } else {
                        report.delivered.append(handle)
                    }
                }
            }
        }

        for address in settings.emailRecipients {
            if let problem = await sendEmail(to: address, subject: title, body: body) {
                report.failed.append("\(address) (E-Mail: \(problem))")
            } else {
                report.delivered.append("\(address) (E-Mail)")
            }
        }

        if settings.pushoverEnabled,
           !settings.pushoverToken.isEmpty, !settings.pushoverUser.isEmpty {
            if await sendPushover(title: title, body: body, settings: settings) {
                report.delivered.append("Pushover")
            } else {
                report.failed.append("Pushover")
            }
        }

        if settings.localNotifications {
            if await postLocalNotification(title: title, body: body, link: link) {
                report.delivered.append("Mac-Mitteilung")
            } else {
                report.failed.append("Mac-Mitteilung (in den Systemeinstellungen nicht erlaubt)")
            }
        }

        return report
    }

    // MARK: - iMessage

    private static let messagesBundleID = "com.apple.MobileSMS"

    /// Prüft die Nachrichten-App. Rückgabe `nil` heisst startklar, sonst
    /// steht dort der Grund — der landet dann im Verlauf.
    static func ensureMessagesReady() async -> String? {
        let running = NSRunningApplication
            .runningApplications(withBundleIdentifier: messagesBundleID)

        if running.isEmpty {
            guard let url = NSWorkspace.shared
                .urlForApplication(withBundleIdentifier: messagesBundleID) else {
                return "Nachrichten-App nicht gefunden"
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false      // nicht in den Vordergrund drängen
            config.addsToRecentItems = false
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url,
                                                                 configuration: config)
            } catch {
                return "Nachrichten-App liess sich nicht starten"
            }
        }

        // Nach dem Start braucht der iMessage-Account einen Moment.
        for attempt in 0..<12 {
            switch await runScript(accountStateScript, arguments: []) {
            case .success(let output) where output == "ok":
                return nil
            case .success(let output) where output == "no-account":
                return "kein iMessage-Account in der Nachrichten-App"
            default:
                break
            }
            if attempt < 11 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        return "iMessage-Account nicht verbunden"
    }

    private static let accountStateScript = """
    on run argv
        tell application "Messages"
            set matches to every account whose service type = iMessage
            if (count of matches) is 0 then return "no-account"
            if connection status of (item 1 of matches) is connected then
                return "ok"
            end if
            return "not-connected"
        end tell
    end run
    """

    /// Rückgabe `nil` heisst zugestellt, sonst der Fehlergrund.
    static func sendIMessage(to handle: String, text: String) async -> String? {
        switch await runScript(iMessageScript, arguments: [handle, text]) {
        case .success:
            return nil
        case .failure(let message):
            return message
        }
    }

    // MARK: - E-Mail

    /// Über Apple Mail statt eigenem SMTP: so braucht die App keine
    /// Mailserver-Zugangsdaten. Mail startet bei Bedarf von selbst.
    private static let mailScript = """
    on run argv
        tell application "Mail"
            if (count of accounts) is 0 then return "no-account"
            set newMessage to make new outgoing message with properties ¬
                {subject:(item 2 of argv), content:(item 3 of argv), visible:false}
            tell newMessage
                make new to recipient at end of to recipients with properties {address:(item 1 of argv)}
            end tell
            if (send newMessage) then return "ok"
            return "not-sent"
        end tell
    end run
    """

    /// Rückgabe `nil` heisst an Mail übergeben, sonst der Fehlergrund.
    private static func sendEmail(to address: String, subject: String,
                                  body: String) async -> String? {
        switch await runScript(mailScript, arguments: [address, subject, body], app: "Mail") {
        case .success("ok"): return nil
        case .success("no-account"): return "in Mail ist kein Account eingerichtet"
        case .success: return "Mail hat den Versand abgelehnt"
        case .failure(let message): return message
        }
    }

    // MARK: - AppleScript

    private enum ScriptResult {
        case success(String)
        case failure(String)
    }

    private static func runScript(_ source: String,
                                  arguments: [String],
                                  app: String = "Nachrichten-App") async -> ScriptResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-"] + arguments

                let input = Pipe(), output = Pipe(), errors = Pipe()
                process.standardInput = input
                process.standardOutput = output
                process.standardError = errors

                do {
                    try process.run()
                    input.fileHandleForWriting.write(Data(source.utf8))
                    input.fileHandleForWriting.closeFile()
                    let outData = output.fileHandleForReading.readDataToEndOfFile()
                    let errData = errors.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()

                    let text = String(decoding: outData, as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if process.terminationStatus == 0 {
                        continuation.resume(returning: .success(text))
                    } else {
                        continuation.resume(returning: .failure(
                            Self.readableError(String(decoding: errData, as: UTF8.self), app: app)))
                    }
                } catch {
                    continuation.resume(returning: .failure("osascript nicht ausführbar"))
                }
            }
        }
    }

    /// AppleScript-Fehler sind lang und technisch; die häufigen übersetzen wir.
    private static func readableError(_ raw: String, app: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("-1743") || text.lowercased().contains("not authorized") {
            return "keine Berechtigung, \(app) zu steuern"
        }
        if text.contains("-1728") {
            return "Empfänger nicht auflösbar (\(app))"
        }
        if text.isEmpty { return "unbekannter Fehler" }
        return text.split(separator: "\n").last.map(String.init) ?? "unbekannter Fehler"
    }

    // MARK: - Pushover

    private static func sendPushover(title: String, body: String,
                                     settings: NotificationConfig) async -> Bool {
        guard let url = URL(string: "https://api.pushover.net/1/messages.json")
        else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded",
                         forHTTPHeaderField: "Content-Type")

        var components = URLComponents()
        components.queryItems = [
            .init(name: "token", value: settings.pushoverToken),
            .init(name: "user", value: settings.pushoverUser),
            .init(name: "title", value: title),
            .init(name: "message", value: body),
        ]
        request.httpBody = components.percentEncodedQuery.map { Data($0.utf8) }

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
        } catch {
            return false
        }
    }

    // MARK: - Lokale Mitteilung

    static func requestLocalAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])) ?? false
    }

    private static func postLocalNotification(title: String, body: String,
                                              link: URL?) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized
        else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let link { content.userInfo = [NotificationClickHandler.linkKey: link.absoluteString] }
        let request = UNNotificationRequest(identifier: UUID().uuidString,
                                            content: content, trigger: nil)
        do {
            try await center.add(request)
            return true
        } catch {
            return false
        }
    }
}

/// Öffnet beim Klick auf eine Mac-Mitteilung den passenden Inhalt im Browser.
final class NotificationClickHandler: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationClickHandler()
    static let linkKey = "link"

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let text = response.notification.request.content.userInfo[Self.linkKey] as? String,
              let url = URL(string: text), url.scheme == "https" else { return }
        _ = await MainActor.run { NSWorkspace.shared.open(url) }
    }

    /// Auch zeigen, wenn gerade ein Fenster der App vorne ist.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
}

/// Momentaufnahme der Zustellwege — damit der Watcher nicht auf dem MainActor
/// nach Einstellungen fragen muss, während er im Hintergrund läuft.
struct NotificationConfig: Sendable {
    var iMessageRecipients: [String] = []
    var emailRecipients: [String] = []
    var pushoverEnabled = false
    var pushoverToken = ""
    var pushoverUser = ""
    var localNotifications = false

    var hasAnyChannel: Bool {
        !iMessageRecipients.isEmpty || !emailRecipients.isEmpty
            || (pushoverEnabled && !pushoverToken.isEmpty && !pushoverUser.isEmpty)
            || localNotifications
    }
}
