import SwiftUI
import UserNotifications

@MainActor
final class AppState: ObservableObject {
    let settings: AppSettings
    let log: LogStore
    let watcher: Watcher

    init() {
        let settings = AppSettings()
        let log = LogStore()
        self.settings = settings
        self.log = log
        self.watcher = Watcher(settings: settings, log: log)

        // Vor allem anderen: ein Klick auf eine Mitteilung kann die App erst starten.
        UNUserNotificationCenter.current().delegate = NotificationClickHandler.shared

        // Nach jedem Start läuft die Überwachung von selbst. Ohne Zugangsdaten
        // nicht: dann startet sie, sobald der Zugang eingerichtet ist.
        if settings.hasAnySource { watcher.start() }
    }
}

@main
struct HortProWatchApp: App {
    @StateObject private var app = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environmentObject(app)
                .environmentObject(app.settings)
                .environmentObject(app.log)
                .environmentObject(app.watcher)
        } label: {
            Image(systemName: menuBarSymbol)
        }
        .menuBarExtraStyle(.window)

        Window("Einstellungen", id: "settings") {
            SettingsView()
                .environmentObject(app)
                .environmentObject(app.settings)
                .environmentObject(app.watcher)
        }
        // Kein .windowResizability(.contentSize): damit kommt das Fenster mit
        // diesem Layout gar nicht erst zustande.
        .defaultSize(width: 540, height: 512)
        .defaultPosition(.center)

        Window("Verlauf", id: "log") {
            LogView()
                .environmentObject(app)
                .environmentObject(app.log)
        }
        .defaultSize(width: 760, height: 480)
        .defaultPosition(.center)
    }

    /// Das Symbol zeigt auf einen Blick, ob das Kind gerade da ist.
    /// Bewusst der Schulranzen: "figure.child.circle" ist vom System-Symbol
    /// der Bedienungshilfen praktisch nicht zu unterscheiden.
    private var menuBarSymbol: String {
        if !app.watcher.isRunning { return "backpack" }
        if app.watcher.lastError != nil { return "exclamationmark.triangle" }
        return app.watcher.kidStatuses.contains(where: \.isPresent)
            ? "backpack.fill" : "backpack"
    }
}
