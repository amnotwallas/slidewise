import AppKit
import SlidewiseCore

/// How an item of the radial menu looks, in the menu and in its editor.
@MainActor
extension RadialItem {
    var title: String { name.isEmpty ? action.title : name }

    /// The application's own icon, unless a symbol was chosen.
    var applicationIcon: NSImage? {
        guard symbol == nil, action.kind == .openApplication else { return nil }
        return action.application.flatMap(InstalledApplication.icon)
    }

    var symbolName: String {
        symbol ?? (action.kind == .none ? "plus" : action.kind.symbol)
    }

    /// Symbols offered besides the one of the action.
    static let symbols = [
        "star.fill", "heart.fill", "bolt.fill", "house.fill", "folder.fill", "doc.fill",
        "globe", "terminal.fill", "keyboard", "camera.fill", "mic.fill", "music.note",
        "video.fill", "message.fill", "envelope.fill", "calendar", "magnifyingglass",
        "lock.fill", "moon.fill", "gearshape.fill", "trash.fill", "scissors",
        "arrow.uturn.backward", "arrow.clockwise",
    ]
}
