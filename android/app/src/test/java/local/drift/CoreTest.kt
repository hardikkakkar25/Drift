package local.drift

import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Test
import java.io.File

class CoreTest {
    private val shared = File(System.getProperty("shared")!!)

    @Test fun reminderRulesMatchTheMac() {
        val cases = JSONArray(File(shared, "reminder-cases.json").readText())
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val s = ReminderSettings(c.getInt("first"), c.getInt("repeat"), c.getInt("pauseAfter"))
            val e = ReminderEngine(); var t = 0; val got = mutableListOf<String>()
            val spans = c.getJSONArray("spans")
            e.tick(0.0, spans.getJSONObject(0).getBoolean("drift"), s)
            for (j in 0 until spans.length()) spans.getJSONObject(j).let { sp ->
                repeat(sp.getInt("seconds") / 5) {
                    t += 5
                    val r = e.tick(t.toDouble(), sp.getBoolean("drift"), s)
                    if (r != ReminderEngine.Event.NONE) got += "$t ${r.name.lowercase()}"
                }
            }
            val want = c.getJSONArray("expect").let { a -> (0 until a.length()).map { "${a.getJSONArray(it).getInt(0)} ${a.getJSONArray(it).getString(1)}" } }
            assertEquals(c.getString("why"), want, got)
        }
    }

    private fun sessions(vararg e: UsageEvent, now: Long? = null): Map<Pair<String, Long>, Long> {
        val out = linkedMapOf<Pair<String, Long>, Long>()
        val b = SessionBuilder { p, s, t -> out[p to s] = t }
        e.forEach(b::feed); now?.let(b::settle)
        return out
    }

    @Test fun switchingAppsEndsTheFirstWhenItPaused() = assertEquals(mapOf(("a" to 1000L) to 9000L, ("b" to 9500L) to 20000L),
        sessions(UsageEvent(1, "a", 1000), UsageEvent(2, "a", 9000), UsageEvent(1, "b", 9500), UsageEvent(23, "a", 9900), now = 20000))
    @Test fun movingBetweenScreensOfOneAppIsOneSession() = assertEquals(mapOf(("a" to 1000L) to 30000L),
        sessions(UsageEvent(1, "a", 1000), UsageEvent(2, "a", 5000), UsageEvent(1, "a", 5100), UsageEvent(23, "a", 5600), UsageEvent(16, "", 30000)))
    @Test fun screenOffEndsTheSession() = assertEquals(mapOf(("a" to 1000L) to 7000L), sessions(UsageEvent(1, "a", 1000), UsageEvent(16, "", 7000), now = 90000))
    @Test fun aDeadBatteryDoesNotInventTime() = assertEquals(mapOf(("a" to 1000L) to 4000L), sessions(UsageEvent(1, "a", 1000), UsageEvent(5, "x", 4000), UsageEvent(27, "", 9_000_000)))

    @Test fun cryptoRoundTripAndWrongCode() {
        val sealed = Pairing.seal("hi".toByteArray(), "ABCD-EFGH-JKLM-NPQR", "req")
        assertEquals("hi", String(Pairing.open(sealed, "abcdefghjklmnpqr", "req")))
        assertTrue(runCatching { Pairing.open(sealed, "ZBCDEFGHJKLMNPQR", "req") }.isFailure)
        assertTrue(runCatching { Pairing.open(sealed, "ABCDEFGHJKLMNPQR", "res") }.isFailure)
    }
    @Test fun daysAreClippedAndChoicesWin() {
        val s = listOf(Session("x", "d", "YouTube", "video", 500, 1400), Session("y", "d", "Maps", null, 1900, 2600))
        DaySummary(1000, 2000, s, emptyMap()).let { assertEquals(500L, it.total); assertEquals(400L, it.drift) }
        assertEquals(100L, DaySummary(1000, 2000, s, mapOf("YouTube" to false, "Maps" to true)).drift)
    }
}
