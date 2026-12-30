package local.drift

import android.Manifest
import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import kotlinx.coroutines.flow.MutableStateFlow
import java.util.Calendar
import java.util.concurrent.Executors

class DriftApp : Application() {
    val db by lazy { Db(this) }
    val tracker by lazy { Tracker(this, db) }
    private val sync by lazy { Sync(this, db) }
    private val io = Executors.newSingleThreadExecutor()
    /** Goes up whenever stored data changes, so the screens reload. */
    val version = MutableStateFlow(0)
    val syncing = MutableStateFlow(false)

    fun changed() { version.value++ }
    fun syncNow() {
        if (db["code"] == null || syncing.value) return
        syncing.value = true
        io.execute { try { sync.run() } finally { syncing.value = false; changed() } }
    }
    fun today(): DaySummary = day(startOfDay(System.currentTimeMillis()))
    fun day(start: Long): DaySummary {
        val end = addDays(start, 1)
        return DaySummary(start, end, db.sessions(start, end), db.overrideMap())
    }

    override fun onCreate() {
        super.onCreate()
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel("tracking", "Tracking", NotificationManager.IMPORTANCE_MIN))
        nm.createNotificationChannel(NotificationChannel("reminders", "Reminders", NotificationManager.IMPORTANCE_HIGH))
    }
}

val Context.drift get() = applicationContext as DriftApp

fun startOfDay(t: Long): Long = Calendar.getInstance().run {
    timeInMillis = t
    set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
    timeInMillis
}
fun addDays(t: Long, n: Int): Long = Calendar.getInstance().run { timeInMillis = t; add(Calendar.DAY_OF_YEAR, n); timeInMillis }

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) = DriftService.start(c)
}

/** Watches the app on screen every five seconds while the display is on, and rests when it's off. */
class DriftService : Service() {
    private val thread = HandlerThread("drift").apply { start() }
    private val work = Handler(thread.looper)
    private val main = Handler(Looper.getMainLooper())
    private val engine = ReminderEngine()
    private lateinit var overlay: PauseOverlay
    private var lastSync = 0L
    private var lastStatus = ""

    private val loop = object : Runnable {
        override fun run() {
            tick()
            if (screenOn()) work.postDelayed(this, 5000)
        }
    }
    private val screen = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            if (i.action == Intent.ACTION_SCREEN_OFF) overlay.close()
            restart()
        }
    }

    override fun onCreate() {
        super.onCreate()
        overlay = PauseOverlay(this)
        val type = if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0
        ServiceCompat.startForeground(this, 1, status("Tracking"), type)
        ContextCompat.registerReceiver(this, screen, IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON); addAction(Intent.ACTION_SCREEN_OFF)
        }, ContextCompat.RECEIVER_NOT_EXPORTED)
        work.post { drift.db.prune(System.currentTimeMillis() - 90 * 86_400_000L) }
    }

    override fun onStartCommand(i: Intent?, flags: Int, id: Int): Int {
        if (i?.action == SNOOZE) {
            drift.db["snooze"] = (System.currentTimeMillis() + 3_600_000).toString()
            getSystemService(NotificationManager::class.java).cancel(2)
            drift.changed()
        }
        restart()
        return START_STICKY
    }
    override fun onBind(i: Intent?): IBinder? = null
    override fun onDestroy() { unregisterReceiver(screen); overlay.close(); thread.quitSafely(); super.onDestroy() }

    private fun restart() { work.removeCallbacks(loop); work.post(loop) }
    private fun screenOn() = getSystemService(PowerManager::class.java).isInteractive

    private fun tick() {
        val on = screenOn()
        val cur = drift.tracker.pump(on)
        drift.changed()
        val now = SystemClock.elapsedRealtime()
        if (on && now - lastSync > 120_000) { lastSync = now; drift.syncNow() }
        if (overlay.showing) {
            // The person went elsewhere, or the app hides overlays. Either way the pause is over.
            if (cur?.name != overlay.app) main.post { overlay.close() }
            return
        }
        val snoozed = (drift.db["snooze"]?.toLong() ?: 0) > System.currentTimeMillis()
        val drifting = cur != null && isDrifting(cur.name, cur.cat, drift.db.overrideMap())
        val event = engine.tick(now / 1000.0, drifting && !snoozed, drift.db.settings)
        val today = duration(drift.today().drift)
        val nm = getSystemService(NotificationManager::class.java)
        if (today != lastStatus) { lastStatus = today; nm.notify(1, status("$today drifting today")) }
        if (cur == null || event == ReminderEngine.Event.NONE) return
        val title = "${duration((engine.driftSeconds * 1000).toLong())} on ${cur.name}"
        val detail = "You've drifted for $today today across your devices."
        if (event == ReminderEngine.Event.PAUSE && Settings.canDrawOverlays(this)) {
            nm.cancel(2)
            main.post { overlay.show(title, detail, cur.name) }
        } else if (Build.VERSION.SDK_INT < 33 || checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
            // Cancel first so the replacement alerts again instead of updating silently.
            nm.cancel(2)
            nm.notify(2, NotificationCompat.Builder(this, "reminders").setSmallIcon(R.drawable.ic_stat)
                .setContentTitle(title).setContentText(detail).setAutoCancel(true).setContentIntent(open())
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .addAction(0, "Pause for 1 hour", PendingIntent.getService(this, 1, Intent(this, DriftService::class.java).setAction(SNOOZE), PendingIntent.FLAG_IMMUTABLE))
                .build())
        }
    }

    private fun open() = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
    private fun status(text: String) = NotificationCompat.Builder(this, "tracking").setSmallIcon(R.drawable.ic_stat)
        .setContentTitle(text).setOngoing(true).setSilent(true).setContentIntent(open()).build()

    companion object {
        const val SNOOZE = "local.drift.SNOOZE"
        fun start(c: Context) { runCatching { ContextCompat.startForegroundService(c, Intent(c, DriftService::class.java)) } }
    }
}
