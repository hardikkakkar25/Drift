import Foundation
import SQLite3

/// SQLite storage. Every session change gets a new `seq`, so a phone can ask for what changed.
public final class Store {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    public struct Failure: Error { public let message: String }

    public init(path: String) throws {
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw Failure(message: "Can't open \(path)") }
        sqlite3_busy_timeout(db, 3000)
        try run("PRAGMA journal_mode=WAL")
        try run("CREATE TABLE IF NOT EXISTS sessions(id TEXT PRIMARY KEY, device TEXT NOT NULL, name TEXT NOT NULL, cat TEXT, start INTEGER NOT NULL, end INTEGER NOT NULL, seq INTEGER NOT NULL)")
        try run("CREATE INDEX IF NOT EXISTS by_end ON sessions(end)")
        try run("CREATE INDEX IF NOT EXISTS by_seq ON sessions(seq)")
        try run("CREATE TABLE IF NOT EXISTS devices(id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, seen INTEGER)")
        try run("CREATE TABLE IF NOT EXISTS overrides(name TEXT PRIMARY KEY, isOn INTEGER NOT NULL, at INTEGER NOT NULL)")
        try run("CREATE TABLE IF NOT EXISTS kv(k TEXT PRIMARY KEY, v TEXT NOT NULL)")
    }
    deinit { sqlite3_close(db) }

    @discardableResult
    private func run(_ sql: String, _ args: [Any?] = []) throws -> [[Any?]] {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Failure(message: String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(st) }
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case let v as String: sqlite3_bind_text(st, n, v, -1, Self.transient)
            case let v as Int64: sqlite3_bind_int64(st, n, v)
            case let v as Int: sqlite3_bind_int64(st, n, Int64(v))
            default: sqlite3_bind_null(st, n)
            }
        }
        var rows: [[Any?]] = []
        while true {
            let rc = sqlite3_step(st)
            if rc == SQLITE_DONE { return rows }
            guard rc == SQLITE_ROW else { throw Failure(message: String(cString: sqlite3_errmsg(db))) }
            rows.append((0..<sqlite3_column_count(st)).map { c in
                switch sqlite3_column_type(st, c) {
                case SQLITE_INTEGER: return sqlite3_column_int64(st, c)
                case SQLITE_TEXT: return String(cString: sqlite3_column_text(st, c))
                default: return nil
                }
            })
        }
    }

    public func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        try run("BEGIN IMMEDIATE")
        do { let r = try body(); try run("COMMIT"); return r } catch { _ = try? run("ROLLBACK"); throw error }
    }

    // MARK: Key-value

    public func value(_ k: String) -> String? { (try? run("SELECT v FROM kv WHERE k=?", [k]))?.first?[0] as? String }
    public func set(_ k: String, _ v: String) throws { try run("INSERT INTO kv VALUES(?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v", [k, v]) }
    public func value(_ k: String, orCreate make: () -> String) throws -> String {
        if let v = value(k) { return v }
        let v = make(); try set(k, v); return v
    }

    // MARK: Sessions

    /// Ignores a row that belongs to another device, so one phone can't rewrite another's history.
    public func upsert(_ s: Session, device: String) throws {
        try run("""
            INSERT INTO sessions VALUES(?,?,?,?,?,?,(SELECT COALESCE(MAX(seq),0)+1 FROM sessions))
            ON CONFLICT(id) DO UPDATE SET end=excluded.end, seq=excluded.seq
            WHERE device=excluded.device AND excluded.end > end
            """, [s.id, device, s.name, s.cat, s.start, s.end])
    }

    private func session(_ r: [Any?]) -> Session {
        Session(id: r[0] as! String, device: r[1] as? String, name: r[2] as! String, cat: r[3] as? String, start: r[4] as! Int64, end: r[5] as! Int64)
    }

    public func sessions(from: Millis, to: Millis) throws -> [Session] {
        try run("SELECT id,device,name,cat,start,end FROM sessions WHERE end>? AND start<? ORDER BY start", [from, to]).map(session)
    }

    public func changes(since: Int64, excluding device: String, limit: Int = 2000) throws -> (sessions: [Session], seq: Int64, more: Bool) {
        let rows = try run("SELECT id,device,name,cat,start,end,seq FROM sessions WHERE seq>? AND device<>? ORDER BY seq LIMIT ?", [since, device, limit])
        let more = rows.count == limit
        let top = try run("SELECT COALESCE(MAX(seq),0) FROM sessions")[0][0] as! Int64
        return (rows.map(session), more ? rows.last![6] as! Int64 : top, more)
    }

    public func prune(before: Millis) throws { try run("DELETE FROM sessions WHERE end<?", [before]) }

    // MARK: Devices, overrides, settings

    public func save(_ d: Device) throws {
        try run("INSERT INTO devices VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name, kind=excluded.kind, seen=excluded.seen", [d.id, d.name, d.kind, d.seen])
    }
    public func devices() throws -> [Device] {
        try run("SELECT id,name,kind,seen FROM devices ORDER BY kind='mac' DESC, name, id").map {
            Device(id: $0[0] as! String, name: $0[1] as! String, kind: $0[2] as! String, seen: $0[3] as? Int64)
        }
    }

    /// The most recent choice wins, whichever device it was made on.
    public func save(_ o: Override) throws {
        try run("INSERT INTO overrides VALUES(?,?,?) ON CONFLICT(name) DO UPDATE SET isOn=excluded.isOn, at=excluded.at WHERE excluded.at>at", [o.name, o.on ? 1 : 0, o.at])
    }
    public func overrides() throws -> [Override] {
        try run("SELECT name,isOn,at FROM overrides ORDER BY name").map { Override(name: $0[0] as! String, on: $0[1] as! Int64 == 1, at: $0[2] as! Int64) }
    }

    public func settings() -> ReminderSettings {
        guard let j = value("settings"), let s = try? JSONDecoder().decode(ReminderSettings.self, from: Data(j.utf8)) else { return .init() }
        return s
    }
    public func save(_ s: ReminderSettings) throws {
        guard s.isValid, s.at > settings().at else { return }
        try set("settings", String(decoding: JSONEncoder().encode(s), as: UTF8.self))
    }
}
