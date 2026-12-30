// Checks that run without Xcode: swift run DriftChecks <shared dir>
// `swift run DriftChecks seed <data dir>` fills a scratch database with sample days instead.
import DriftCore
import Foundation

let args = CommandLine.arguments
var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok    \(what)" : "FAIL  \(what)"); if !ok { failures += 1 } }

if args.count == 3, args[1] == "seed" {
    try FileManager.default.createDirectory(atPath: args[2], withIntermediateDirectories: true)
    let s = try Store(path: args[2] + "/drift.sqlite")
    let me = try s.value("deviceId") { UUID().uuidString }
    let ids = [(me, "MacBook", "mac"), ("p1", "Pixel", "android"), ("p2", "Galaxy Tab", "android")]
    for d in ids { try s.save(Device(id: d.0, name: d.1, kind: d.2, seen: nowMillis())) }
    let mac: [(String, String?)] = [("Visual Studio Code", nil), ("github.com", nil), ("YouTube", "video"), ("Preview", nil), ("Reddit", "social")]
    let phone: [(String, String?)] = [("Instagram", "social"), ("WhatsApp", "messaging"), ("Maps", nil), ("YouTube", "video"), ("Clash Royale", "game")]
    var rng = SystemRandomNumberGenerator()
    for day in 0..<7 {
        let base = Calendar.current.date(byAdding: .day, value: -day, to: Calendar.current.startOfDay(for: Date()))!
        for (i, d) in ids.enumerated() {
            var t = Millis(base.timeIntervalSince1970 * 1000) + Millis(8 + i) * 3_600_000
            while t < min(nowMillis(), Millis(base.timeIntervalSince1970 * 1000) + 82_800_000) {
                let a = (i == 0 ? mac : phone).randomElement(using: &rng)!
                let len = Millis.random(in: 2...(a.1 == nil ? 40 : 22)) * 60_000
                let end = min(t + len, nowMillis())
                try s.upsert(Session(id: UUID().uuidString, device: nil, name: a.0, cat: a.1, start: t, end: end), device: d.0)
                t += len + Millis.random(in: 1...(i == 0 ? 30 : 110)) * 60_000
            }
        }
    }
    print("seeded \(args[2])"); exit(0)
}

let shared = URL(fileURLWithPath: args.count > 1 ? args[1] : "../shared")

// Reminder rules
struct Span: Codable { var drift: Bool; var seconds: Int }
struct Case: Decodable {
    var why: String, first: Int, rep: Int, pauseAfter: Int, spans: [Span], expect: [(Int, String)]
    enum K: String, CodingKey { case why, first, `repeat`, pauseAfter, spans, expect }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        why = try c.decode(String.self, forKey: .why); first = try c.decode(Int.self, forKey: .first)
        rep = try c.decode(Int.self, forKey: .repeat); pauseAfter = try c.decode(Int.self, forKey: .pauseAfter)
        spans = try c.decode([Span].self, forKey: .spans)
        var list = try c.nestedUnkeyedContainer(forKey: .expect); expect = []
        while !list.isAtEnd { var p = try list.nestedUnkeyedContainer(); expect.append((try p.decode(Int.self), try p.decode(String.self))) }
    }
}
for c in try JSONDecoder().decode([Case].self, from: Data(contentsOf: shared.appendingPathComponent("reminder-cases.json"))) {
    var e = ReminderEngine(), t = 0, got: [String] = []
    let s = ReminderSettings(first: c.first, repeat: c.rep, pauseAfter: c.pauseAfter)
    _ = e.tick(now: 0, drifting: c.spans[0].drift, settings: s)
    for span in c.spans { for _ in 0..<(span.seconds / 5) {
        t += 5
        let r = e.tick(now: Double(t), drifting: span.drift, settings: s)
        if r != .none { got.append("\(t) \(r.rawValue)") }
    } }
    check(got == c.expect.map { "\($0.0) \($0.1)" }, "reminders: \(c.why) \(got)")
}

// Catalog
let cat = try Catalog(json: Data(contentsOf: shared.appendingPathComponent("catalog.json")))
check(cat.site(host: "m.youtube.com")?.name == "YouTube", "subdomain matches")
check(cat.site(host: "notyoutube.com") == nil && cat.site(host: "netflix.com.evil.org") == nil, "lookalike hosts don't match")
check(Catalog.host(of: "https://www.reddit.com/r/secret?q=1") == "reddit.com", "only the host is kept")
check(Catalog.host(of: "chrome://settings") == nil && Catalog.host(of: "file:///a") == nil, "non-web pages are ignored")

// Storage, day clipping
let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let store = try Store(path: dir.appendingPathComponent("t.sqlite").path)
let now = nowMillis()
try store.upsert(Session(id: "a", device: nil, name: "Xcode", cat: nil, start: now - 9000, end: now - 5000), device: "mac")
try store.upsert(Session(id: "a", device: nil, name: "Xcode", cat: nil, start: now - 9000, end: now), device: "mac")
try store.upsert(Session(id: "a", device: nil, name: "Xcode", cat: nil, start: now - 9000, end: now + 5), device: "intruder")
check(try store.sessions(from: 0, to: now + 9).map(\.end) == [now], "a session grows, and only its own device can change it")
let day = DaySummary(from: 1000, to: 2000, sessions: [Session(id: "x", device: "d", name: "YouTube", cat: "video", start: 500, end: 1400), Session(id: "y", device: "d", name: "Maps", cat: nil, start: 1900, end: 2600)], overrides: [:])
check(day.total == 500 && day.drift == 400, "sessions are clipped at midnight")
check(!isDrifting(name: "YouTube", cat: "video", overrides: ["YouTube": false]) && isDrifting(name: "Maps", cat: nil, overrides: ["Maps": true]), "the user's choice beats the category")

// Sync
let hub = try Hub(store: store)
func ask(_ id: String, since: Int64 = 0, hubId: String? = nil, sessions: [Session] = [], overrides: [Override] = [], settings: ReminderSettings = .init(), ts: Millis = nowMillis(), code: String? = nil) throws -> SyncResponse {
    let r = SyncRequest(nonce: "n", ts: ts, device: Device(id: id, name: id, kind: "android", seen: nil), hub: hubId, since: since, sessions: sessions, overrides: overrides, settings: settings)
    let c = code ?? hub.code
    return try JSONDecoder().decode(SyncResponse.self, from: Pairing.open(hub.handle(Pairing.seal(JSONEncoder().encode(r), code: c, role: "req")), code: c, role: "res"))
}
let r1 = try ask("phone", sessions: [Session(id: "p", device: "mac", name: "Instagram", cat: "social", start: now - 5000, end: now)], overrides: [Override(name: "WhatsApp", on: false, at: now)], settings: .init(first: 7, repeat: 2, pauseAfter: 0, at: now))
check(r1.sessions.map(\.id) == ["a"], "a phone gets the Mac's sessions, not its own")
check(r1.settings.first == 7 && r1.overrides.first?.name == "WhatsApp", "settings and choices are merged")
let r2 = try ask("tablet")
check(Set(r2.sessions.map(\.id)) == ["a", "p"] && r2.sessions.first { $0.id == "p" }?.device == "phone", "the second phone gets both, credited to the sending device")
check(try ask("phone", since: r1.seq, hubId: hub.id).sessions.isEmpty, "nothing is sent twice")
check(try ask("phone", since: 999, hubId: "old hub").sessions.count == 1, "a new hub sends everything again")
_ = try ask("tablet", overrides: [Override(name: "WhatsApp", on: true, at: now - 50)])
check(try store.overrides().first?.on == false, "an older choice doesn't overwrite a newer one")
check((try? ask("phone", code: Pairing.newCode())) == nil, "a wrong code is refused")
check((try? ask("phone", ts: now - 700_000)) == nil, "an old request is refused")
check(Pairing.pretty("ABCDEFGHJKLMNPQR") == "ABCD-EFGH-JKLM-NPQR", "the code is grouped in fours")
for i in 0..<2100 { try store.upsert(Session(id: "m\(i)", device: nil, name: "n", cat: nil, start: now - 9, end: now), device: "mac") }
let p1 = try ask("tablet"), p2 = try ask("tablet", since: p1.seq, hubId: hub.id)
check(p1.more && !p2.more && p1.sessions.count + p2.sessions.count == 2102, "long histories arrive in pages")

try? FileManager.default.removeItem(at: dir)
print(failures == 0 ? "All checks passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
