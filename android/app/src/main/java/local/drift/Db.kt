package local.drift

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.os.Build
import android.provider.Settings
import java.util.UUID

class Db(context: Context) : SQLiteOpenHelper(context, "drift.sqlite", null, 1) {
    init { setWriteAheadLoggingEnabled(true) }

    override fun onCreate(d: SQLiteDatabase) {
        d.execSQL("CREATE TABLE sessions(id TEXT PRIMARY KEY, device TEXT NOT NULL, name TEXT NOT NULL, cat TEXT, start INTEGER NOT NULL, end INTEGER NOT NULL, dirty INTEGER NOT NULL)")
        d.execSQL("CREATE INDEX by_end ON sessions(end)")
        d.execSQL("CREATE TABLE devices(id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, seen INTEGER)")
        d.execSQL("CREATE TABLE overrides(name TEXT PRIMARY KEY, isOn INTEGER NOT NULL, at INTEGER NOT NULL)")
        d.execSQL("CREATE TABLE kv(k TEXT PRIMARY KEY, v TEXT NOT NULL)")
    }
    override fun onUpgrade(d: SQLiteDatabase, a: Int, b: Int) {}

    private fun <T> query(sql: String, vararg args: Any, row: (Cursor) -> T): List<T> =
        readableDatabase.rawQuery(sql, args.map { it.toString() }.toTypedArray()).use { c -> buildList { while (c.moveToNext()) add(row(c)) } }
    private fun run(sql: String, vararg args: Any?) = writableDatabase.execSQL(sql, args)

    operator fun get(k: String): String? = query("SELECT v FROM kv WHERE k=?", k) { it.getString(0) }.firstOrNull()
    operator fun set(k: String, v: String?) {
        if (v == null) run("DELETE FROM kv WHERE k=?", k) else run("INSERT OR REPLACE INTO kv VALUES(?,?)", k, v)
    }

    val deviceId: String by lazy { this["deviceId"] ?: UUID.randomUUID().toString().also { this["deviceId"] = it } }

    private fun session(c: Cursor) = Session(c.getString(0), c.getString(1), c.getString(2), c.getString(3), c.getLong(4), c.getLong(5))
    private val cols = "id,device,name,cat,start,end"

    fun saveOwn(s: Session) {
        val d = writableDatabase
        val v = ContentValues().apply { put("end", s.end); put("dirty", 1) }
        if (d.update("sessions", v, "id=? AND end<?", arrayOf(s.id, s.end.toString())) == 0)
            run("INSERT OR IGNORE INTO sessions VALUES(?,?,?,?,?,?,1)", s.id, s.device, s.name, s.cat, s.start, s.end)
    }
    fun saveRemote(s: Session) {
        if (s.device != deviceId) run("INSERT OR REPLACE INTO sessions VALUES(?,?,?,?,?,?,0)", s.id, s.device, s.name, s.cat, s.start, s.end)
    }
    fun sessions(from: Long, to: Long) = query("SELECT $cols FROM sessions WHERE end>? AND start<? ORDER BY start", from, to, row = ::session)
    fun dirty(limit: Int) = query("SELECT $cols FROM sessions WHERE dirty=1 ORDER BY start LIMIT ?", limit, row = ::session)
    /** Leaves a session marked if it grew while it was being sent. */
    fun sent(list: List<Session>) = list.forEach { run("UPDATE sessions SET dirty=0 WHERE id=? AND end=?", it.id, it.end) }
    fun resendAll() = run("UPDATE sessions SET dirty=1 WHERE device=?", deviceId)
    fun prune(before: Long) = run("DELETE FROM sessions WHERE end<?", before)

    fun devices(): List<Device> {
        val me = Device(deviceId, deviceName, "android", System.currentTimeMillis())
        return listOf(me) + query("SELECT id,name,kind,seen FROM devices WHERE id<>? ORDER BY kind DESC, name", deviceId) {
            Device(it.getString(0), it.getString(1), it.getString(2), if (it.isNull(3)) null else it.getLong(3))
        }
    }
    fun setDevices(list: List<Device>) { run("DELETE FROM devices"); list.forEach { run("INSERT OR REPLACE INTO devices VALUES(?,?,?,?)", it.id, it.name, it.kind, it.seen) } }

    fun overrides() = query("SELECT name,isOn,at FROM overrides") { Override(it.getString(0), it.getInt(1) == 1, it.getLong(2)) }
    fun overrideMap() = overrides().associate { it.name to it.on }
    fun save(o: Override) {
        val old = query("SELECT at FROM overrides WHERE name=?", o.name) { it.getLong(0) }.firstOrNull()
        if (old == null || o.at > old) run("INSERT OR REPLACE INTO overrides VALUES(?,?,?)", o.name, if (o.on) 1 else 0, o.at)
    }

    var settings: ReminderSettings
        get() = this["settings"]?.split(",")?.let { ReminderSettings(it[0].toInt(), it[1].toInt(), it[2].toInt(), it[3].toLong()) } ?: ReminderSettings()
        set(s) { if (s.at > settings.at) this["settings"] = "${s.first},${s.repeat},${s.pauseAfter},${s.at}" }

    private val resolver = context.contentResolver
    val deviceName: String get() = Settings.Global.getString(resolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL
}
