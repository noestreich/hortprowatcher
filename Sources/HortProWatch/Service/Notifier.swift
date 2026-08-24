import Foundation
import UserNotifications

struct DeliveryReport {
    var delivered: [String] = []
    var failed: [String] = []
}

/// Verschickt Meldungen per iMessage, Pushover und/oder lokaler Mitteilung.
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
                     settings: NotificationConfig) async -> DeliveryReport {
        var report = DeliveryReport()
        let text = title + "\n" + body

        for handle in settings.iMessageRecipients {
            if await sendIMessage(to: handle, text: text) {
                report.delivered.append(handle)
            } else {
                report.failed.append(handle)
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
            await postLocalNotification(title: title, body: body)
            report.delivered.append("Mac-Mitteilung")
        }

        return report
    }

    // MARK: - iMessage

    static func sendIMessage(to handle: String, text: String) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-", handle, text]

                let input = Pipe(), errorPipe = Pipe()
                process.standardInput = input
                process.standardError = errorPipe
                process.standardOutput = Pipe()

                do {
                    try process.run()
                    input.fileHandleForWriting.write(Data(iMessageScript.utf8))
                    input.fileHandleForWriting.closeFile()
                    process.waitUntilExit()
                    continuation.resume(returning: process.terminationStatus == 0)
                } catch {
                    continuation.resume(returning: false)
                }
            }
        }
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

    private static func postLocalNotification(title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString,
                                            content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}

/// Momentaufnahme der Zustellwege — damit der Watcher nicht auf dem MainActor
/// nach Einstellungen fragen muss, während er im Hintergrund läuft.
struct NotificationConfig: Sendable {
    var iMessageRecipients: [String] = []
    var pushoverEnabled = false
    var pushoverToken = ""
    var pushoverUser = ""
    var localNotifications = false

    var hasAnyChannel: Bool {
        !iMessageRecipients.isEmpty
            || (pushoverEnabled && !pushoverToken.isEmpty && !pushoverUser.isEmpty)
            || localNotifications
    }
}
