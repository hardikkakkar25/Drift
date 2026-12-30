package local.drift

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.text.format.DateUtils
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Orange always means drifting, so controls stay ink-colored. */
val Drifting = Color(0xFFFF8D28)
private val Light = lightColorScheme(primary = Color(0xFF15171C), onPrimary = Color.White, secondaryContainer = Color(0xFFE1E2E6), onSecondaryContainer = Color(0xFF15171C),
    background = Color(0xFFF6F6F7), surface = Color(0xFFF6F6F7), onSurface = Color(0xFF15171C), onSurfaceVariant = Color(0xFF5B5F69),
    surfaceContainer = Color(0xFFECEDEF), surfaceContainerHighest = Color(0xFFE4E5E9), outline = Color(0xFF767A84), outlineVariant = Color(0xFFD0D2D8))
private val Dark = darkColorScheme(primary = Color(0xFFF2F2F4), onPrimary = Color(0xFF15171C), secondaryContainer = Color(0xFF33363E), onSecondaryContainer = Color(0xFFF2F2F4),
    background = Color(0xFF111215), surface = Color(0xFF111215), onSurface = Color(0xFFF2F2F4), onSurfaceVariant = Color(0xFFA9ACB4),
    surfaceContainer = Color(0xFF1B1D21), surfaceContainerHighest = Color(0xFF272A30), outline = Color(0xFF8A8E98), outlineVariant = Color(0xFF3A3D45))

private enum class Tab(val label: String, val icon: ImageVector?) {
    Dashboard("Dashboard", Icons.Filled.Home), Apps("Apps", Icons.AutoMirrored.Filled.List),
    Devices("Devices", null), Settings("Settings", Icons.Filled.Settings)
}

class MainActivity : ComponentActivity() {
    private val resumes = mutableIntStateOf(0)
    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        enableEdgeToEdge()
        setContent {
            MaterialTheme(if (isSystemInDarkTheme()) Dark else Light) {
                var tab by rememberSaveable { mutableStateOf(Tab.Dashboard) }
                Scaffold(bottomBar = {
                    NavigationBar { Tab.entries.forEach { t ->
                        NavigationBarItem(selected = tab == t, onClick = { tab = t }, icon = { Icon(t.icon ?: ImageVector.vectorResource(R.drawable.ic_devices), null) }, label = { Text(t.label) })
                    } }
                }) { pad ->
                    LazyColumn(Modifier.fillMaxSize().padding(top = pad.calculateTopPadding()), contentPadding = PaddingValues(20.dp, 16.dp, 20.dp, pad.calculateBottomPadding() + 24.dp)) {
                        when (tab) {
                            Tab.Dashboard -> item { DashboardScreen(resumes.intValue) }
                            Tab.Apps -> item { AppsScreen() }
                            Tab.Devices -> item { DevicesScreen() }
                            Tab.Settings -> item { SettingsScreen(resumes.intValue) }
                        }
                    }
                }
            }
        }
    }
    override fun onResume() { super.onResume(); resumes.intValue++; DriftService.start(this); drift.syncNow() }
}

/** Reloads off the main thread whenever stored data changes. */
@Composable
private fun <T> loaded(vararg keys: Any?, read: DriftApp.() -> T): T? {
    val app = LocalContext.current.drift
    val v by app.version.collectAsState()
    return produceState<T?>(null, v, *keys) { value = withContext(Dispatchers.IO) { app.read() } }.value
}

@Composable private fun Title(t: String) = Text(t, style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold, modifier = Modifier.semantics { heading() })
@Composable private fun Heading(t: String) = Text(t, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 32.dp, bottom = 10.dp).semantics { heading() })
@Composable private fun Quiet(t: String, m: Modifier = Modifier) = Text(t, m, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)

// Dashboard

private class Board(val day: DaySummary, val week: List<Pair<Long, Long>>, val devices: List<Device>)

@Composable
private fun DashboardScreen(resumes: Int) {
    val today = startOfDay(System.currentTimeMillis())
    var day by rememberSaveable { mutableLongStateOf(today) }
    val b = loaded(day) { Board(day(day), (6 downTo 0).map { addDays(day, -it).let { d -> d to day(d).drift } }, db.devices()) }
    Column {
        Setup(resumes, onlyMissing = true)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(if (day == today) "Today" else SimpleDateFormat("EEE d MMM", Locale.getDefault()).format(Date(day)), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            IconButton({ day = addDays(day, -1) }) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, "Previous day") }
            IconButton({ day = addDays(day, 1) }, enabled = day < today) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, "Next day") }
        }
        if (b == null) return@Column
        val s = b.day
        Title("${duration(s.drift)} drifting")
        Quiet(if (s.total == 0L) "No activity recorded on this day." else "out of ${duration(s.total)} on your devices, or ${Math.round(s.drift * 100.0 / s.total)}%", Modifier.padding(top = 4.dp))

        Heading("When you drifted")
        DayTape(s, b.devices)
        Heading("Last 7 days")
        WeekChart(b.week, day)
        Heading("Top distractions")
        AppRows(s.apps.filter { it.drifting }, "Nothing distracting recorded.")
        Heading("Everything else")
        AppRows(s.apps.filter { !it.drifting }, "Nothing recorded yet.")
    }
}

/** One lane per device over 24 hours. Drifting stands taller than ordinary use, so it doesn't rely on color. */
@Composable
private fun DayTape(s: DaySummary, devices: List<Device>) {
    val on = s.apps.filter { it.drifting }.map { it.name }.toSet()
    val quiet = MaterialTheme.colorScheme.outline
    val line = MaterialTheme.colorScheme.outlineVariant
    devices.forEach { d ->
        val mine = s.sessions.filter { it.device == d.id }
        val total = mine.sumOf { it.end - it.start }
        val drift = mine.filter { it.name in on }.sumOf { it.end - it.start }
        Column(Modifier.padding(bottom = 14.dp).clearAndSetSemantics { contentDescription = "${d.name}: ${duration(drift)} drifting out of ${duration(total)}" }) {
            Row {
                Text(d.name, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Quiet("${duration(drift)} of ${duration(total)}")
            }
            Canvas(Modifier.fillMaxWidth().padding(top = 6.dp).height(32.dp)) {
                val span = (s.to - s.from).toFloat()
                drawRect(line, Offset(0f, size.height - 1.dp.toPx()), Size(size.width, 1.dp.toPx()))
                for (tall in listOf(false, true)) mine.filter { (it.name in on) == tall }.forEach {
                    val x = (it.start - s.from) / span * size.width
                    val w = maxOf(1.dp.toPx(), (it.end - it.start) / span * size.width)
                    val h = if (tall) size.height else 5.dp.toPx()
                    drawRoundRect(if (tall) Drifting else quiet, Offset(x, size.height - h), Size(w, h), CornerRadius(if (tall) minOf(2.dp.toPx(), w / 2) else 0f))
                }
            }
        }
    }
    Row(Modifier.clearAndSetSemantics {}) {
        val f = android.text.format.DateFormat.getTimeFormat(LocalContext.current)
        listOf(0, 6, 12, 18).forEach { Text(f.format(Date(s.from + it * 3_600_000L)), Modifier.weight(1f), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
    }
}

@Composable
private fun WeekChart(week: List<Pair<Long, Long>>, selected: Long) {
    val top = maxOf(week.maxOf { it.second }, 1L)
    val f = SimpleDateFormat("EEE", Locale.getDefault())
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        week.forEach { (d, v) ->
            Column(Modifier.weight(1f).clearAndSetSemantics { contentDescription = "${f.format(Date(d))}: ${duration(v)} drifting" }, horizontalAlignment = Alignment.CenterHorizontally) {
                Text("%.1f h".format(v / 3_600_000.0), style = MaterialTheme.typography.labelSmall, maxLines = 1)
                Canvas(Modifier.fillMaxWidth().height(110.dp).padding(vertical = 4.dp)) {
                    val h = size.height * v / top
                    drawRoundRect(Drifting.copy(alpha = if (d == selected) 1f else .55f), Offset(0f, size.height - h), Size(size.width, h), CornerRadius(3.dp.toPx()))
                }
                Text(f.format(Date(d)), style = MaterialTheme.typography.labelMedium, fontWeight = if (d == selected) FontWeight.Bold else null, maxLines = 1)
            }
        }
    }
}

@Composable
private fun AppRows(apps: List<AppTotal>, empty: String) {
    if (apps.isEmpty()) Quiet(empty)
    apps.take(8).forEach {
        Row(Modifier.fillMaxWidth().heightIn(min = 40.dp).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
            Text(it.name, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
            Quiet(duration(it.millis))
        }
    }
}

// Apps

@Composable
private fun AppsScreen() {
    val app = LocalContext.current.drift
    val apps = loaded { System.currentTimeMillis().let { DaySummary(it - 30 * 86_400_000L, it + 1, db.sessions(it - 30 * 86_400_000L, it + 1), db.overrideMap()).apps } }
    Column {
        Title("Apps")
        Quiet("Drift reminds you about apps that are turned on. Your choices apply to all your devices.", Modifier.padding(top = 4.dp, bottom = 12.dp))
        if (apps?.isEmpty() == true) Quiet("Apps appear here once you use them.")
        apps?.forEach { a ->
            Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).toggleable(a.drifting, role = Role.Switch) {
                app.db.save(Override(a.name, it, System.currentTimeMillis())); app.changed(); app.syncNow()
            }, verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(a.name, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Quiet("${duration(a.millis)} in the last 30 days")
                }
                Switch(a.drifting, null)
            }
        }
    }
}

// Devices

private class Link(val code: String?, val address: String?, val problem: String?, val last: Long?, val devices: List<Device>)

@Composable
private fun DevicesScreen() {
    val app = LocalContext.current.drift
    val link = loaded { Link(db["code"], db["address"], db["syncProblem"], db["lastSync"]?.toLong(), db.devices()) } ?: return
    val syncing by app.syncing.collectAsState()
    var code by rememberSaveable { mutableStateOf("") }
    var address by rememberSaveable { mutableStateOf(link.address ?: "") }
    var editing by rememberSaveable { mutableStateOf(false) }
    Column {
        Title("Devices")
        if (link.code == null || editing) {
            Quiet("On your Mac, open Drift and choose Devices. Enter the pairing code shown there while both are on the same Wi-Fi.", Modifier.padding(top = 4.dp, bottom = 16.dp))
            OutlinedTextField(code, { code = it }, Modifier.fillMaxWidth(), label = { Text("Pairing code") }, placeholder = { Text("XXXX-XXXX-XXXX-XXXX") }, singleLine = true,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, autoCorrectEnabled = false))
            OutlinedTextField(address, { address = it }, Modifier.fillMaxWidth().padding(top = 8.dp), label = { Text("Mac address (optional)") }, singleLine = true,
                supportingText = { Text("Only needed if the Mac isn't found automatically.") })
            Button({
                app.db["code"] = Pairing.clean(code); app.db["address"] = address.trim().ifEmpty { null }; app.db["found"] = null
                editing = false; app.changed(); app.syncNow()
            }, Modifier.padding(top = 12.dp), enabled = Pairing.clean(code).length == 16) { Text("Pair") }
        } else {
            Text(when {
                syncing -> "Syncing…"
                link.problem != null -> link.problem
                link.last != null && System.currentTimeMillis() - link.last < 60_000 -> "Synced just now"
                link.last != null -> "Synced ${DateUtils.getRelativeTimeSpanString(link.last)}"
                else -> "Not synced yet"
            }, Modifier.padding(top = 8.dp, bottom = 12.dp), color = if (link.problem != null && !syncing) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button({ app.syncNow() }, enabled = !syncing) { Text("Sync now") }
                TextButton({ code = link.code; editing = true }) { Text("Change code") }
            }
        }
        Heading("Your devices")
        link.devices.forEachIndexed { i, d ->
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(d.name, Modifier.weight(1f)); Quiet(if (i == 0) "This device" else if (d.kind == "mac") "Mac" else "Android")
            }
        }
    }
}

// Settings and setup

@Composable
private fun SettingsScreen(resumes: Int) {
    val app = LocalContext.current.drift
    val data = loaded { db.settings to (db["snooze"]?.toLong() ?: 0) } ?: return
    val s = data.first
    fun save(n: ReminderSettings) { app.db.settings = n.copy(at = System.currentTimeMillis()); app.changed(); app.syncNow() }
    fun minutes(m: Int) = if (m == 1) "1 minute" else "$m minutes"
    Column {
        Title("Settings")
        Heading("Reminders")
        Choice("First reminder after", listOf(1, 3, 5, 10, 15, 20, 30), s.first, ::minutes) { save(s.copy(first = it)) }
        Choice("Then remind every", listOf(1, 2, 3, 5, 10, 15), s.repeat, ::minutes) { save(s.copy(repeat = it)) }
        Choice("Cover the screen", listOf(1, 2, 3, 5, 0), s.pauseAfter, { if (it == 0) "Never" else "From reminder $it" }) { save(s.copy(pauseAfter = it)) }
        Quiet("The count starts again after a five-minute break. These settings apply to all your devices.", Modifier.padding(top = 8.dp, bottom = 12.dp))
        val snoozed = data.second > System.currentTimeMillis()
        OutlinedButton({ app.db["snooze"] = if (snoozed) null else (System.currentTimeMillis() + 3_600_000).toString(); app.changed() }) {
            Text(if (snoozed) "Resume reminders" else "Pause reminders for 1 hour")
        }
        Heading("Permissions")
        Setup(resumes, onlyMissing = false)
    }
}

@Composable
private fun Choice(label: String, options: List<Int>, value: Int, show: (Int) -> String, pick: (Int) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        ListItem({ Text(label) }, Modifier.toggleable(open, role = Role.DropdownList) { open = it }, trailingContent = { Text(show(value), style = MaterialTheme.typography.bodyLarge) },
            colors = ListItemDefaults.colors(containerColor = Color.Transparent))
        Box(Modifier.align(Alignment.BottomEnd)) {
            DropdownMenu(open, { open = false }) { (options + value).distinct().forEach { DropdownMenuItem({ Text(show(it)) }, { open = false; pick(it) }) } }
        }
    }
}

private class Step(val title: String, val why: String, val done: Boolean, val open: () -> Unit)

@SuppressLint("BatteryLife")
@Composable
private fun Setup(resumes: Int, onlyMissing: Boolean) {
    val c = LocalContext.current
    var asked by remember { mutableIntStateOf(0) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
        asked++
        if (!ok) c.go(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, c.packageName))
    }
    val me = Uri.parse("package:${c.packageName}")
    val steps = remember(resumes, asked) { listOf(
        Step("Usage access", "Lets Drift see which app is open. If the switch is grayed out, open App info for Drift, tap ⋮, and choose Allow restricted settings.", Tracker.allowed(c)) {
            if (!c.go(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS, me))) c.go(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
        },
        Step("Notifications", "Lets Drift remind you.", androidx.core.app.NotificationManagerCompat.from(c).areNotificationsEnabled()) {
            if (Build.VERSION.SDK_INT >= 33) ask.launch(Manifest.permission.POST_NOTIFICATIONS)
            else c.go(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, c.packageName))
        },
        Step("Display over other apps", "Lets Drift cover a distracting app with a full-screen pause.", Settings.canDrawOverlays(c)) {
            c.go(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, me))
        },
        Step("Run in the background", "Stops Android from closing Drift to save battery.", c.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(c.packageName)) {
            c.go(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, me))
        },
    ) }
    val shown = if (onlyMissing) steps.filter { !it.done } else steps
    if (shown.isEmpty()) return
    Column(Modifier.padding(bottom = if (onlyMissing) 24.dp else 0.dp)) {
        if (onlyMissing) { Title("Finish setup"); Spacer(Modifier.height(8.dp)) }
        shown.forEach { s ->
            Row(Modifier.fillMaxWidth().padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f).padding(end = 12.dp)) { Text(s.title, style = MaterialTheme.typography.bodyLarge); Quiet(s.why) }
                if (s.done) Quiet("Allowed") else Button(s.open) { Text("Allow") }
            }
        }
    }
}

private fun Context.go(i: Intent) = runCatching { startActivity(i) }.isSuccess
