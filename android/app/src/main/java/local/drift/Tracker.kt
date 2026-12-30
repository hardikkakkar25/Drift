package local.drift

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Process

data class Current(val name: String, val cat: String?)

/** Reads the system usage log. It survives restarts: whatever was missed is read on the next pass. */
class Tracker(private val context: Context, private val db: Db) {
    private val catalog = Catalog(context.assets.open("catalog.json").bufferedReader().readText())
    private val labels = HashMap<String, Current>()
    private var cursor = db["cursor"]?.toLong() ?: (System.currentTimeMillis() - 6 * 86_400_000L)
    /** Home screens and Drift itself. Settings also declares a fallback home screen, but it's a real app. */
    private val ignored: Set<String> = context.packageManager
        .queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), PackageManager.MATCH_ALL)
        .map { it.activityInfo.packageName }.toSet() - "com.android.settings" + setOf("com.android.systemui", context.packageName)

    private val builder = SessionBuilder(db["cur"], db["curStart"]?.toLong() ?: 0, cursor) { pkg, start, end ->
        if (pkg !in ignored) info(pkg).let { db.saveOwn(Session("${db.deviceId}-$start", db.deviceId, it.name, it.cat, start, end)) }
    }

    @Synchronized
    fun pump(screenOn: Boolean): Current? {
        if (!allowed(context)) return null
        val now = System.currentTimeMillis()
        val log = context.getSystemService(UsageStatsManager::class.java).queryEvents(cursor + 1, now + 1000) ?: return null
        val e = UsageEvents.Event()
        db.writableDatabase.beginTransaction()
        val cur: String?
        try {
            while (log.getNextEvent(e)) if (e.timeStamp > cursor || e.timeStamp == builder.lastEvent)
                builder.feed(UsageEvent(e.eventType, e.packageName ?: "", e.timeStamp))
            cursor = maxOf(cursor, builder.lastEvent)
            cur = if (screenOn) builder.settle(now) else null
            db["cursor"] = cursor.toString()
            db["cur"] = builder.cur
            db["curStart"] = builder.start.toString()
            db.writableDatabase.setTransactionSuccessful()
        } finally { db.writableDatabase.endTransaction() }
        return cur?.takeIf { it !in ignored }?.let(::info)
    }

    private fun info(pkg: String) = labels.getOrPut(pkg) {
        catalog.app(pkg)?.let { return@getOrPut Current(it.first, it.second) }
        try {
            val pm = context.packageManager
            val a = pm.getApplicationInfo(pkg, 0)
            val cat = when (a.category) {
                ApplicationInfo.CATEGORY_GAME -> "game"
                ApplicationInfo.CATEGORY_SOCIAL -> "social"
                else -> null
            }
            Current(pm.getApplicationLabel(a).toString(), cat)
        } catch (_: PackageManager.NameNotFoundException) { Current(pkg, null) }
    }

    companion object {
        @Suppress("DEPRECATION")
        fun allowed(c: Context) = c.getSystemService(AppOpsManager::class.java)
            .checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), c.packageName) == AppOpsManager.MODE_ALLOWED
    }
}
