import Foundation

/// Times are milliseconds since 1970 on every device.
public typealias Millis = Int64

public func nowMillis() -> Millis { Millis(Date().timeIntervalSince1970 * 1000) }

public struct Session: Codable, Equatable, Identifiable {
    public var id: String
    public var device: String?
    public var name: String
    public var cat: String?
    public var start: Millis
    public var end: Millis
    public init(id: String, device: String?, name: String, cat: String?, start: Millis, end: Millis) {
        self.id = id; self.device = device; self.name = name; self.cat = cat; self.start = start; self.end = end
    }
}

public struct Device: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var kind: String
    public var seen: Millis?
    public init(id: String, name: String, kind: String, seen: Millis?) {
        self.id = id; self.name = name; self.kind = kind; self.seen = seen
    }
}

/// The user's own choice for one app. It wins over the category default on every device.
public struct Override: Codable, Equatable {
    public var name: String
    public var on: Bool
    public var at: Millis
    public init(name: String, on: Bool, at: Millis) { self.name = name; self.on = on; self.at = at }
}

public struct ReminderSettings: Codable, Equatable {
    public var first: Int = 5
    public var `repeat`: Int = 5
    /// Which reminder becomes a full-screen pause. 0 means never.
    public var pauseAfter: Int = 3
    public var at: Millis = 0
    public init(first: Int = 5, repeat: Int = 5, pauseAfter: Int = 3, at: Millis = 0) {
        self.first = first; self.repeat = `repeat`; self.pauseAfter = pauseAfter; self.at = at
    }
    public var isValid: Bool { (1...240).contains(first) && (1...240).contains(`repeat`) && (0...20).contains(pauseAfter) }
}

public struct SyncRequest: Codable {
    public var v: Int
    public var nonce: String
    public var ts: Millis
    public var device: Device
    public var hub: String?
    public var since: Int64
    public var sessions: [Session]
    public var overrides: [Override]
    public var settings: ReminderSettings
    public init(v: Int = 1, nonce: String, ts: Millis, device: Device, hub: String?, since: Int64,
                sessions: [Session], overrides: [Override], settings: ReminderSettings) {
        self.v = v; self.nonce = nonce; self.ts = ts; self.device = device; self.hub = hub; self.since = since
        self.sessions = sessions; self.overrides = overrides; self.settings = settings
    }
}

public struct SyncResponse: Codable {
    public var nonce: String
    public var hub: String
    public var seq: Int64
    public var more: Bool
    public var devices: [Device]
    public var sessions: [Session]
    public var overrides: [Override]
    public var settings: ReminderSettings
}
