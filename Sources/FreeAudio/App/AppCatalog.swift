import AppKit
import UniformTypeIdentifiers

/// Names and icons of apps by bundle identifier, running or not. Finding one asks Launch Services and reads its icon,
/// which is far too slow to do whenever a view redraws, so each is looked up once while Settings is open.
@MainActor
enum AppCatalog {
    private static var found: [String: (name: String?, icon: NSImage)] = [:]

    /// `name` is `nil` for an app that isn't installed any more; it gets the generic icon.
    static func app(_ id: String) -> (name: String?, icon: NSImage) {
        if let known = found[id] { return known }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        let app = (
            name: url.map { FileManager.default.displayName(atPath: $0.path) },
            icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .applicationBundle)
        )
        found[id] = app
        return app
    }

    /// Apps can be installed and removed in the meantime.
    static func forget() { found.removeAll() }
}
