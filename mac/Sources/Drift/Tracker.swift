import AppKit
import DriftCore
import IOKit.pwr_mgt

/// What the person is looking at right now.
struct Current: Equatable {
    var name: String
    var cat: String?
    var app: NSRunningApplication
}

/// Finds the frontmost app, or the site when the app is a browser we may ask.
@MainActor
final class Tracker {
    private let catalog: Catalog
    private var scripts: [String: NSAppleScript] = [:]
    private var games: [String: Bool] = [:]
    static let idleSeconds = 120.0

    static let browsers: [String: String] = [
        "com.google.Chrome": "chromium", "com.brave.Browser": "chromium",
        "com.microsoft.edgemac": "chromium", "com.apple.Safari": "safari",
    ]

    init(catalog: Catalog) { self.catalog = catalog }

    func current() -> Current? {
        guard !locked, !idle, let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
              id != "com.apple.loginwindow", id != "com.apple.ScreenSaver.Engine" else { return nil }
        let name = app.localizedName ?? id
        if let kind = Self.browsers[id], Self.permission(for: id, ask: false) == noErr, let host = host(id, kind) {
            let m = catalog.site(host: host)
            return Current(name: m?.name ?? host, cat: m?.cat, app: app)
        }
        if let m = catalog.app(bundle: id) { return Current(name: m.name, cat: m.cat, app: app) }
        return Current(name: name, cat: isGame(id, app) ? "game" : nil, app: app)
    }

    private var locked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// No input for two minutes counts as away, unless something is keeping the display awake (a video).
    private var idle: Bool {
        let any = CGEventType(rawValue: ~0)!
        guard CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any) > Self.idleSeconds else { return false }
        var status: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsStatus(&status) == kIOReturnSuccess, let d = status?.takeRetainedValue() as? [String: Int] else { return true }
        return (d["PreventUserIdleDisplaySleep"] ?? 0) == 0
    }

    private func isGame(_ id: String, _ app: NSRunningApplication) -> Bool {
        if let g = games[id] { return g }
        let type = app.bundleURL.flatMap(Bundle.init(url:))?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
        let g = type?.contains("games") ?? false
        games[id] = g
        return g
    }

    /// Private windows report nothing, so they are recorded only as the browser.
    private func host(_ id: String, _ kind: String) -> String? {
        let body = kind == "safari"
            ? "return URL of current tab of front window"
            : "if mode of front window is \"incognito\" then return \"\"\nreturn URL of active tab of front window"
        let script = scripts[id] ?? NSAppleScript(source: "with timeout of 1 seconds\ntell application id \"\(id)\"\n\(body)\nend tell\nend timeout")!
        scripts[id] = script
        var error: NSDictionary?
        guard let url = script.executeAndReturnError(&error).stringValue, error == nil else { return nil }
        return Catalog.host(of: url)
    }

    /// With `ask` true this blocks until the person answers, so call it off the main thread.
    nonisolated static func permission(for id: String, ask: Bool) -> OSStatus {
        var target = NSAppleEventDescriptor(bundleIdentifier: id).aeDesc!.pointee
        return AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, ask)
    }
}
