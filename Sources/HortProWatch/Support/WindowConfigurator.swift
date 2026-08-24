import AppKit
import SwiftUI

/// Greift auf das umgebende NSWindow zu.
///
/// SwiftUI bietet dafür `.windowResizability(.contentSize)` — das verträgt sich
/// aber mit dem Layout des Einstellungsfensters nicht: damit kommt das Fenster
/// gar nicht erst zustande. Also über AppKit.
struct WindowConfigurator: NSViewRepresentable {
    let configure: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            configure(window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
