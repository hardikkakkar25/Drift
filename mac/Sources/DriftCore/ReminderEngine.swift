import Foundation

/// Decides when to remind. The Android ReminderEngine.kt follows the same rules, and both are
/// checked against shared/reminder-cases.json.
public struct ReminderEngine {
    public enum Event: String { case none, nudge, pause }
    static let breakSeconds = 300.0
    static let maxStep = 30.0

    public private(set) var driftSeconds = 0.0
    private var away = 0.0
    private var count = 0
    private var lastRemind = 0.0
    private var last: Double?

    public init() {}

    public mutating func tick(now: Double, drifting: Bool, settings: ReminderSettings) -> Event {
        let gap = last.map { max(0, now - $0) } ?? 0
        last = now
        if gap >= Self.breakSeconds { reset() }
        let step = min(gap, Self.maxStep)
        guard drifting else {
            away += step
            if away >= Self.breakSeconds { reset() }
            return .none
        }
        away = 0
        driftSeconds += step
        let due = count == 0 ? Double(settings.first * 60) : lastRemind + Double(settings.repeat * 60)
        guard driftSeconds >= due else { return .none }
        count += 1
        lastRemind = driftSeconds
        return settings.pauseAfter > 0 && count >= settings.pauseAfter ? .pause : .nudge
    }

    private mutating func reset() { driftSeconds = 0; away = 0; count = 0; lastRemind = 0 }
}
