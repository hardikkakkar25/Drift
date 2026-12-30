package local.drift

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

/** Covers the screen. Leaving always works; carrying on unlocks after ten seconds. Main thread only. */
class PauseOverlay(private val c: Context) {
    private val wm = c.getSystemService(WindowManager::class.java)
    private val clock = Handler(Looper.getMainLooper())
    @Volatile private var view: View? = null
    val showing get() = view != null
    @Volatile var app: String? = null; private set

    fun show(title: String, detail: String, app: String) {
        if (showing) return
        val dark = c.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        val ink = Color.parseColor(if (dark) "#F2F2F4" else "#15171C")
        val quiet = Color.parseColor(if (dark) "#A9ACB4" else "#5B5F69")
        val page = Color.parseColor(if (dark) "#111215" else "#F6F6F7")
        val dp = c.resources.displayMetrics.density
        fun px(v: Int) = (v * dp).toInt()

        val box = LinearLayout(c).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER; setPadding(px(28), px(48), px(28), px(48)) }
        box.addView(TextView(c).apply { text = title; textSize = 34f; typeface = Typeface.DEFAULT_BOLD; setTextColor(ink); gravity = Gravity.CENTER; isAccessibilityHeading = true })
        box.addView(TextView(c).apply { text = detail; textSize = 17f; setTextColor(quiet); gravity = Gravity.CENTER; setPadding(0, px(12), 0, px(36)) })
        fun button(label: String, filled: Boolean, tap: () -> Unit) = TextView(c).apply {
            text = label; textSize = 17f; gravity = Gravity.CENTER; typeface = Typeface.DEFAULT_BOLD
            minHeight = px(56); isClickable = true; isFocusable = true
            setTextColor(if (filled) page else ink)
            background = GradientDrawable().apply { cornerRadius = 28 * dp; setColor(if (filled) ink else Color.TRANSPARENT) }
            setOnClickListener { tap() }
            box.addView(this, LinearLayout.LayoutParams(px(300), LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = px(8) })
        }
        button("Leave $app", true) {
            close()
            c.startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        val stay = button("Keep going", false) { close() }
        val root = ScrollView(c).apply { isFillViewport = true; setBackgroundColor(page); addView(box) }

        var left = 10
        val count = object : Runnable {
            override fun run() {
                stay.isEnabled = left <= 0
                stay.setTextColor(if (left > 0) quiet else ink)
                stay.text = if (left > 0) "Keep going ($left)" else "Keep going"
                if (left-- > 0) clock.postDelayed(this, 1000)
            }
        }
        val p = WindowManager.LayoutParams(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY, WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN, PixelFormat.OPAQUE)
        p.title = "Drift pause"
        if (Build.VERSION.SDK_INT >= 30) {
            p.fitInsetsTypes = 0
            p.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        }
        wm.addView(root, p)
        this.app = app
        view = root
        count.run()
    }

    fun close() {
        clock.removeCallbacksAndMessages(null)
        view?.let { runCatching { wm.removeView(it) } }
        view = null
    }
}
