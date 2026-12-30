package local.drift

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.Inet6Address
import java.net.URL
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.crypto.AEADBadTagException

/** Exchanges changes with the Mac over the local network. Call from a background thread. */
class Sync(private val context: Context, private val db: Db) {
    class Refused : IOException()

    /** Returns null on success, or a sentence that says what to do. */
    @Synchronized
    fun run(): String? {
        val code = db["code"] ?: return null
        val problem = try {
            if (!onWifi()) "Connect to your home Wi-Fi to sync." else {
                exchange(code)
                db["lastSync"] = System.currentTimeMillis().toString()
                null
            }
        } catch (_: Refused) { "The pairing code doesn't match. Check the code on your Mac, and that both clocks are right." }
        catch (_: AEADBadTagException) { "The pairing code doesn't match. Check the code on your Mac." }
        catch (_: Exception) { "Can't find your Mac. Check that it's awake, Drift is open, and both are on the same Wi-Fi." }
        db["syncProblem"] = problem
        return problem
    }

    private fun onWifi(): Boolean {
        val cm = context.getSystemService(ConnectivityManager::class.java)
        val n = cm.getNetworkCapabilities(cm.activeNetwork ?: return false) ?: return false
        return n.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || n.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
    }

    private fun exchange(code: String) {
        val manual = db["address"]
        val saved = manual?.let { if (":" in it) it else "$it:$PORT" } ?: db["found"]
        try {
            all(saved ?: throw IOException("no address"), code)
        } catch (e: IOException) {
            // A Mac can get a new address, so look again unless the person typed one.
            if (e is Refused || manual != null) throw e
            val found = discover() ?: throw e
            all(found, code)
            db["found"] = found
        }
    }

    private fun all(address: String, code: String) {
        repeat(50) { if (!once(address, code)) return }
    }

    /** One request. Returns true while either side has more to send. */
    private fun once(address: String, code: String): Boolean {
        val out = db.dirty(PAGE)
        val nonce = UUID.randomUUID().toString()
        val s = db.settings
        val body = JSONObject()
            .put("v", 1).put("nonce", nonce).put("ts", System.currentTimeMillis())
            .put("device", JSONObject().put("id", db.deviceId).put("name", db.deviceName).put("kind", "android"))
            .put("hub", db["hub"]).put("since", db["since"]?.toLong() ?: 0)
            .put("sessions", JSONArray(out.map { JSONObject().put("id", it.id).put("name", it.name).put("cat", it.cat).put("start", it.start).put("end", it.end) }))
            .put("overrides", JSONArray(db.overrides().map { JSONObject().put("name", it.name).put("on", it.on).put("at", it.at) }))
            .put("settings", JSONObject().put("first", s.first).put("repeat", s.repeat).put("pauseAfter", s.pauseAfter).put("at", s.at))
        val r = JSONObject(String(Pairing.open(post(address, Pairing.seal(body.toString().toByteArray(), code, "req")), code, "res")))
        if (r.getString("nonce") != nonce) throw IOException("stale answer")

        val newHub = r.getString("hub") != db["hub"]
        val w = db.writableDatabase
        w.beginTransaction()
        try {
            // A Mac we haven't met needs the whole history, not only what's new.
            if (newHub) db.resendAll()
            db.sent(out)
            r.getJSONArray("sessions").each { db.saveRemote(Session(it.getString("id"), it.getString("device"), it.getString("name"), it.optString("cat").ifEmpty { null }, it.getLong("start"), it.getLong("end"))) }
            db.setDevices(buildList { r.getJSONArray("devices").each { add(Device(it.getString("id"), it.getString("name"), it.getString("kind"), it.optLong("seen"))) } })
            r.getJSONArray("overrides").each { db.save(Override(it.getString("name"), it.getBoolean("on"), it.getLong("at"))) }
            r.getJSONObject("settings").let { db.settings = ReminderSettings(it.getInt("first"), it.getInt("repeat"), it.getInt("pauseAfter"), it.getLong("at")) }
            db["hub"] = r.getString("hub")
            db["since"] = r.getLong("seq").toString()
            w.setTransactionSuccessful()
        } finally { w.endTransaction() }
        return r.getBoolean("more") || newHub || out.size == PAGE
    }

    private fun post(address: String, body: ByteArray): ByteArray {
        val c = URL("http://$address/sync").openConnection() as HttpURLConnection
        try {
            c.requestMethod = "POST"; c.doOutput = true
            c.connectTimeout = 4000; c.readTimeout = 15_000
            c.setFixedLengthStreamingMode(body.size)
            c.outputStream.use { it.write(body) }
            if (c.responseCode == 401) throw Refused()
            if (c.responseCode != 200) throw IOException("HTTP ${c.responseCode}")
            return c.inputStream.use { it.readBytes() }
        } finally { c.disconnect() }
    }

    @Suppress("DEPRECATION")
    private fun discover(): String? {
        val nsd = context.getSystemService(NsdManager::class.java)
        val done = CountDownLatch(1)
        var found: String? = null
        val listener = object : NsdManager.DiscoveryListener {
            override fun onServiceFound(s: NsdServiceInfo) = nsd.resolveService(s, object : NsdManager.ResolveListener {
                override fun onServiceResolved(r: NsdServiceInfo) {
                    val h = r.host ?: return
                    found = (if (h is Inet6Address) "[${h.hostAddress}]" else h.hostAddress) + ":${r.port}"
                    done.countDown()
                }
                override fun onResolveFailed(r: NsdServiceInfo, e: Int) {}
            })
            override fun onServiceLost(s: NsdServiceInfo) {}
            override fun onDiscoveryStarted(t: String) {}
            override fun onDiscoveryStopped(t: String) {}
            override fun onStartDiscoveryFailed(t: String, e: Int) = done.countDown()
            override fun onStopDiscoveryFailed(t: String, e: Int) {}
        }
        nsd.discoverServices("_drift._tcp", NsdManager.PROTOCOL_DNS_SD, listener)
        done.await(8, TimeUnit.SECONDS)
        runCatching { nsd.stopServiceDiscovery(listener) }
        return found
    }

    private inline fun JSONArray.each(f: (JSONObject) -> Unit) { for (i in 0 until length()) f(getJSONObject(i)) }
    private companion object { const val PORT = 47321; const val PAGE = 1000 }
}
