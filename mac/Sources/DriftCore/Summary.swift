import Foundation

public struct AppTotal: Identifiable, Equatable {
    public var id: String { name }
    public var name: String
    public var cat: String?
    public var millis: Millis
    public var drifting: Bool
}

/// One day of use, with sessions clipped at midnight.
public struct DaySummary {
    public var from: Millis
    public var to: Millis
    public var sessions: [Session]
    public var apps: [AppTotal]
    public var total: Millis { apps.reduce(0) { $0 + $1.millis } }
    public var drift: Millis { apps.reduce(0) { $0 + ($1.drifting ? $1.millis : 0) } }

    public init(from: Millis, to: Millis, sessions raw: [Session], overrides: [String: Bool]) {
        self.from = from; self.to = to
        sessions = raw.compactMap { s in
            var c = s; c.start = max(s.start, from); c.end = min(s.end, to)
            return c.end > c.start ? c : nil
        }
        var map: [String: AppTotal] = [:]
        for s in sessions {
            var a = map[s.name] ?? AppTotal(name: s.name, cat: nil, millis: 0, drifting: false)
            a.millis += s.end - s.start
            a.cat = a.cat ?? s.cat
            map[s.name] = a
        }
        apps = map.values.map { a in
            var a = a; a.drifting = isDrifting(name: a.name, cat: a.cat, overrides: overrides); return a
        }.sorted { ($0.millis, $1.name) > ($1.millis, $0.name) }
    }
}

public func isDrifting(name: String, cat: String?, overrides: [String: Bool]) -> Bool { overrides[name] ?? (cat != nil) }

public func duration(_ ms: Millis) -> String {
    let m = Int(ms / 60_000)
    if m < 1 { return ms > 0 ? "<1 min" : "0 min" }
    return m < 60 ? "\(m) min" : "\(m / 60) hr \(m % 60) min"
}
