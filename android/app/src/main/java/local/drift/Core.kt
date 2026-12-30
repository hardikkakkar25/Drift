package local.drift

import org.json.JSONArray
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

data class Session(val id: String, val device: String, val name: String, val cat: String?, val start: Long, val end: Long)
data class Device(val id: String, val name: String, val kind: String, val seen: Long?)
data class Override(val name: String, val on: Boolean, val at: Long)
data class ReminderSettings(val first: Int = 5, val repeat: Int = 5, val pauseAfter: Int = 3, val at: Long = 0)
data class AppTotal(val name: String, val cat: String?, val millis: Long, val drifting: Boolean)

fun isDrifting(name: String, cat: String?, overrides: Map<String, Boolean>) = overrides[name] ?: (cat != null)

/** One day of use, with sessions clipped at midnight. */
class DaySummary(val from: Long, val to: Long, raw: List<Session>, overrides: Map<String, Boolean>) {
    val sessions = raw.map { it.copy(start = maxOf(it.start, from), end = minOf(it.end, to)) }.filter { it.end > it.start }
    val apps = sessions.groupBy { it.name }.map { (name, list) ->
        val cat = list.firstNotNullOfOrNull { it.cat }
        AppTotal(name, cat, list.sumOf { it.end - it.start }, isDrifting(name, cat, overrides))
    }.sortedWith(compareByDescending<AppTotal> { it.millis }.thenBy { it.name })
    val total = apps.sumOf { it.millis }
    val drift = apps.filter { it.drifting }.sumOf { it.millis }
}

fun duration(ms: Long): String {
    val m = ms / 60_000
    return when {
        m < 1 -> if (ms > 0) "<1 min" else "0 min"
        m < 60 -> "$m min"
        else -> "${m / 60} hr ${m % 60} min"
    }
}

/** Known distracting services, shared with the Mac app through shared/catalog.json. */
class Catalog(json: String) {
    private val byPackage = HashMap<String, Pair<String, String>>()
    init {
        val a = JSONArray(json)
        for (i in 0 until a.length()) a.getJSONObject(i).let { e ->
            val p = e.getJSONArray("android")
            for (j in 0 until p.length()) byPackage[p.getString(j)] = e.getString("name") to e.getString("cat")
        }
    }
    fun app(pkg: String) = byPackage[pkg]
}

/** Decides when to remind. Same rules as ReminderEngine.swift; both are checked against shared/reminder-cases.json. */
class ReminderEngine {
    enum class Event { NONE, NUDGE, PAUSE }
    var driftSeconds = 0.0; private set
    private var away = 0.0
    private var count = 0
    private var lastRemind = 0.0
    private var last: Double? = null

    fun tick(now: Double, drifting: Boolean, s: ReminderSettings): Event {
        val gap = last?.let { maxOf(0.0, now - it) } ?: 0.0
        last = now
        if (gap >= BREAK) reset()
        val step = minOf(gap, MAX_STEP)
        if (!drifting) {
            away += step
            if (away >= BREAK) reset()
            return Event.NONE
        }
        away = 0.0
        driftSeconds += step
        val due = if (count == 0) s.first * 60.0 else lastRemind + s.repeat * 60.0
        if (driftSeconds < due) return Event.NONE
        count++
        lastRemind = driftSeconds
        return if (s.pauseAfter > 0 && count >= s.pauseAfter) Event.PAUSE else Event.NUDGE
    }
    private fun reset() { driftSeconds = 0.0; away = 0.0; count = 0; lastRemind = 0.0 }
    private companion object { const val BREAK = 300.0; const val MAX_STEP = 30.0 }
}

/** AES-256-GCM with a key derived from the pairing code. Matches Pairing in Crypto.swift. */
object Pairing {
    fun clean(code: String) = code.uppercase().filter { it in 'A'..'Z' || it in '0'..'9' }
    private fun key(code: String) = SecretKeySpec(MessageDigest.getInstance("SHA-256").digest("drift-v1:${clean(code)}".toByteArray()), "AES")
    fun seal(data: ByteArray, code: String, role: String): ByteArray {
        val iv = ByteArray(12).also { SecureRandom().nextBytes(it) }
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, key(code), GCMParameterSpec(128, iv))
        c.updateAAD(role.toByteArray())
        return iv + c.doFinal(data)
    }
    fun open(data: ByteArray, code: String, role: String): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, key(code), GCMParameterSpec(128, data, 0, 12))
        c.updateAAD(role.toByteArray())
        return c.doFinal(data, 12, data.size - 12)
    }
}

/** A foreground event from the system usage log, reduced to what tracking needs. */
data class UsageEvent(val type: Int, val pkg: String, val time: Long)

/** Turns usage events into sessions. Pure, so it can be tested without a device. */
class SessionBuilder(var cur: String? = null, var start: Long = 0, var lastEvent: Long = 0, private val emit: (String, Long, Long) -> Unit) {
    private var pausedAt: Long? = null

    fun feed(e: UsageEvent) {
        when (e.type) {
            RESUMED -> if (e.pkg != cur) { close(pausedAt ?: e.time); cur = e.pkg; start = e.time; pausedAt = null } else pausedAt = null
            // STOPPED is ignored: it arrives late, after the app's next screen has already opened.
            PAUSED -> if (e.pkg == cur && pausedAt == null) pausedAt = e.time
            SCREEN_OFF, LOCKED, SHUTDOWN -> close(pausedAt ?: e.time)
            // No shutdown was logged (battery ran out), so stop at the last thing we know happened.
            STARTUP -> close(pausedAt ?: lastEvent)
        }
        lastEvent = maxOf(lastEvent, e.time)
    }

    /** The app on screen now, after saving its time so far. */
    fun settle(now: Long): String? {
        val p = pausedAt
        // Moving between two screens of one app pauses it for a moment.
        if (p != null) { if (now - p > 3000) close(p); return null }
        cur?.let { emit(it, start, now) }
        return cur
    }

    private fun close(at: Long) {
        cur?.let { if (at - start >= 1000) emit(it, start, at) }
        cur = null; pausedAt = null
    }

    companion object {
        const val RESUMED = 1; const val PAUSED = 2;
        const val SCREEN_OFF = 16; const val LOCKED = 17; const val SHUTDOWN = 26; const val STARTUP = 27
    }
}
