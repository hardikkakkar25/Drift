import AppKit
import DriftCore
import ServiceManagement
import SwiftUI
import SystemConfiguration
import UserNotifications

@MainActor
final class Model: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Model()

    let store: Store
    let hub: Hub
    let deviceId: String
    private let tracker: Tracker
    private let server: HubServer
    private var engine = ReminderEngine()
    private var timer: Timer?
    private var live: Session?
    private var liveSeen: Millis = 0
    private lazy var pause = PauseWindow()

    @Published var day = Calendar.current.startOfDay(for: Date()) { didSet { reload() } }
    @Published private(set) var summary = DaySummary(from: 0, to: 1, sessions: [], overrides: [:])
    @Published private(set) var today = DaySummary(from: 0, to: 1, sessions: [], overrides: [:])
    @Published private(set) var week: [(day: Date, drift: Millis, total: Millis)] = []
    @Published private(set) var recentApps: [AppTotal] = []
    @Published private(set) var devices: [Device] = []
    @Published private(set) var code = ""
    @Published private(set) var serverError: String?
    @Published private(set) var snoozedUntil: Date?
    @Published private(set) var notificationsAllowed: Bool?
    @Published var settings = ReminderSettings()

    private override init() {
        let env = ProcessInfo.processInfo.environment
        let dir = env["DRIFT_DATA_DIR"].map { URL(fileURLWithPath: $0) }
            ?? URL.applicationSupportDirectory.appendingPathComponent("Drift")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            store = try Store(path: dir.appendingPathComponent("drift.sqlite").path)
            hub = try Hub(store: store)
            deviceId = try store.value("deviceId") { UUID().uuidString }
            tracker = Tracker(catalog: try Catalog(json: Data(contentsOf: Bundle.main.url(forResource: "catalog", withExtension: "json")!)))
        } catch { fatalError("Drift can't open its data: \(error)") }
        server = HubServer(hub: hub)
        super.init()
        let name = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac"
        try? store.save(Device(id: deviceId, name: name, kind: "mac", seen: nowMillis()))
        try? store.prune(before: nowMillis() - 90 * 86_400_000)
        code = hub.code
        reload()
        server.onSync = { [weak self] in DispatchQueue.main.async { self?.reload() } }
        server.onState = { [weak self] e in DispatchQueue.main.async { self?.serverError = e } }
        server.start(port: env["DRIFT_PORT"].flatMap(UInt16.init) ?? HubServer.defaultPort, name: name)
    }

    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(identifier: "drift", actions: [
            UNNotificationAction(identifier: "snooze", title: "Pause for 1 Hour"),
        ], intentIdentifiers: [])])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in Task { @MainActor in self.refreshPermission() } }
        let t = Timer(timeInterval: 5, repeats: true) { _ in MainActor.assumeIsolated { Model.shared.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    // MARK: Tracking

    private func tick() {
        let now = nowMillis()
        if let s = snoozedUntil, s <= Date() { snoozedUntil = nil }
        let cur = pause.isShowing ? nil : tracker.current()
        record(cur, now)
        if !Calendar.current.isDate(Date(timeIntervalSince1970: Double(today.from) / 1000), inSameDayAs: Date()) {
            day = Calendar.current.startOfDay(for: Date())
        } else { reload() }
        guard !pause.isShowing else { return }
        let drifting = cur.map { isDrifting(name: $0.name, cat: $0.cat, overrides: overrides) } ?? false
        let event = engine.tick(now: ProcessInfo.processInfo.systemUptime, drifting: drifting && snoozedUntil == nil, settings: settings)
        guard let cur, event != .none else { return }
        let span = duration(Millis(engine.driftSeconds * 1000))
        event == .pause ? showPause(cur, span) : nudge(cur, span)
    }

    private func record(_ cur: Current?, _ now: Millis) {
        // A gap means the Mac slept, so that time isn't counted.
        if var s = live, now - liveSeen < 30_000 {
            s.end = now
            try? store.upsert(s, device: deviceId)
            live = s
        } else { live = nil }
        liveSeen = now
        guard let cur else { live = nil; return }
        if live?.name != cur.name {
            live = Session(id: UUID().uuidString, device: deviceId, name: cur.name, cat: cur.cat, start: now, end: now)
        }
    }

    // MARK: Reminders

    private func nudge(_ cur: Current, _ span: String) {
        let c = UNMutableNotificationContent()
        c.title = "\(span) on \(cur.name)"
        c.body = "You've drifted for \(duration(today.drift)) today across your devices."
        c.sound = .default
        c.categoryIdentifier = "drift"
        // One identifier, so each reminder replaces the last instead of piling up.
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "drift", content: c, trigger: nil))
    }

    private func showPause(_ cur: Current, _ span: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["drift"])
        pause.show(PauseContent(title: "\(span) on \(cur.name)",
                                detail: "That makes \(duration(today.drift)) of drifting today across your devices.",
                                leave: "Hide \(cur.app.localizedName ?? cur.name)")) { cur.app.hide() }
    }

    func snooze(_ on: Bool) { snoozedUntil = on ? Date().addingTimeInterval(3600) : nil }

    func refreshPermission() {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            Task { @MainActor in self.notificationsAllowed = s.authorizationStatus != .denied }
        }
    }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        if r.actionIdentifier == "snooze" { await MainActor.run { snooze(true) } }
    }

    // MARK: Data for the views

    private(set) var overrides: [String: Bool] = [:]

    func reload() {
        overrides = Dictionary(uniqueKeysWithValues: ((try? store.overrides()) ?? []).map { ($0.name, $0.on) })
        settings = store.settings()
        devices = (try? store.devices()) ?? []
        let start = Calendar.current.startOfDay(for: Date())
        today = summarize(start)
        summary = day == start ? today : summarize(day)
        week = (0..<7).reversed().map { back in
            let d = Calendar.current.date(byAdding: .day, value: -back, to: day)!
            let s = back == 0 ? summary : summarize(d)
            return (d, s.drift, s.total)
        }
        let monthAgo = millis(Calendar.current.date(byAdding: .day, value: -30, to: start)!)
        let to = nowMillis() + 1
        recentApps = DaySummary(from: monthAgo, to: to, sessions: (try? store.sessions(from: monthAgo, to: to)) ?? [], overrides: overrides).apps
    }

    private func millis(_ d: Date) -> Millis { Millis(d.timeIntervalSince1970 * 1000) }

    private func summarize(_ d: Date) -> DaySummary {
        let a = millis(d), b = millis(Calendar.current.date(byAdding: .day, value: 1, to: d)!)
        return DaySummary(from: a, to: b, sessions: (try? store.sessions(from: a, to: b)) ?? [], overrides: overrides)
    }

    func setDistracting(_ name: String, _ on: Bool) {
        try? store.save(Override(name: name, on: on, at: nowMillis()))
        reload()
    }

    func change(_ edit: (inout ReminderSettings) -> Void) {
        var s = settings; edit(&s); s.at = nowMillis()
        try? store.save(s); settings = store.settings()
    }

    func newCode() { try? hub.resetCode(); code = hub.code }

    var isToday: Bool { Calendar.current.isDateInToday(day) }
    func move(_ days: Int) {
        let d = Calendar.current.date(byAdding: .day, value: days, to: day)!
        if d <= Date() { day = d }
    }
    func goToday() { day = Calendar.current.startOfDay(for: Date()) }

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        }
    }
}
