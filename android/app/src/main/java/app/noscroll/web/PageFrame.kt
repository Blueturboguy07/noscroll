package app.noscroll.web

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.ConnectivityManager
import android.net.Network
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import app.noscroll.R

/**
 * The web view, and a short message in its place when a page does not arrive.
 *
 * Without it Android shows its own error page with no way on, and a white page while a connection is open and silent.
 * The steps are those of iOS (WrappedWebViewController.swift): a page that fails is asked for again after 1 s and
 * after 4 s, a page that does not answer after 15 s. Then "Try Again" stays until a page arrives. The page is also
 * asked for again when the network is back and when the app comes to the front.
 */
@SuppressLint("ViewConstructor")
class PageFrame(context: Context, private val webView: WebView) : FrameLayout(context) {
    private val main = Handler(Looper.getMainLooper())
    private var wanted = ""
    private var failures = 0
    private var arrived = false
    private var siteBefore: String? = null
    private var newScreen: (() -> Unit)? = null

    /** Android ended the process of the page. This web view is dead, and the screen needs a new one. */
    var onProcessEnd: () -> Unit = {}

    private val button = Button(context).apply {
        isAllCaps = false
        textSize = 18f
        setTypeface(typeface, Typeface.BOLD)
        setTextColor(PAPER)
        setPadding(dp(16), dp(16), dp(16), dp(16))
        background = GradientDrawable().apply { cornerRadius = dp(32).toFloat(); setColor(INK) }
        setOnClickListener { tryAgain() }
    }

    private val message = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
        setPadding(dp(28), dp(24), dp(28), dp(24))
        setBackgroundColor(PAPER)
        isClickable = true // no tap reaches the page behind it
        visibility = View.GONE
        val text = TextView(context).apply {
            setText(R.string.page_not_loaded)
            textSize = 18f
            setTextColor(INK)
            gravity = Gravity.CENTER_HORIZONTAL
            setTypeface(typeface, Typeface.BOLD)
        }
        addView(text, LinearLayout.LayoutParams(FILL, WRAP))
        addView(button, LinearLayout.LayoutParams(FILL, WRAP).apply { topMargin = dp(24) })
    }

    private val networkBack = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) { main.post { tryAgain() } }
    }

    init {
        addView(webView, FrameLayout.LayoutParams(FILL, FILL))
        addView(message, FrameLayout.LayoutParams(FILL, FILL))
    }

    fun load(url: String) {
        newScreen?.let { return it() }
        siteBefore = Uri.parse(wanted).host
        failures = 0
        message.visibility = View.GONE
        ask(url)
    }

    /**
     * After "Switch to ..." an error of the service before can still come, until the new page starts. It changes
     * nothing: without this check the page of the service before came back.
     */
    private fun isLate(url: String?) = siteBefore != null && url != null && Uri.parse(url).host == siteBefore

    /** The page ends its process again and again. This web view is dead: "Try Again" makes a [newScreen]. */
    fun stayEnded(newScreen: () -> Unit) {
        this.newScreen = newScreen
        main.removeCallbacksAndMessages(null)
        show(trying = false)
    }

    /** "Try Again", the network is back, or the app comes to the front: only while the message waits for that. */
    fun tryAgain() {
        if (message.visibility != View.VISIBLE || !button.isEnabled) return
        newScreen?.let { return it() }
        failures = 0
        show(trying = true)
        ask(wanted)
    }

    private fun ask(url: String) {
        wanted = url
        arrived = false
        webView.stopLoading()
        webView.loadUrl(url)
        // The second time the load goes on behind the message: a slow connection can still bring the page.
        after(15_000) { if (failures == 0) { failures = 1; ask(wanted) } else show(trying = false) }
    }

    private fun after(milliseconds: Long, work: () -> Unit) {
        main.removeCallbacksAndMessages(null)
        main.postDelayed(work, milliseconds)
    }

    /** The first part of a page is here. Android says this for a page that failed too, and calls [pageFailed] then. */
    fun pageStarted(url: String?) {
        if (isLate(url)) return
        siteBefore = null
        arrived = true
        main.removeCallbacksAndMessages(null)
    }

    fun pageFailed(url: String) {
        if (isLate(url)) return
        arrived = false
        wanted = url
        val again = failures < WAITS.size
        show(trying = again)
        if (again) after(WAITS[failures++]) { ask(wanted) } else main.removeCallbacksAndMessages(null)
    }

    /** A page is drawn: the one that was asked for, or (also late) Android's error page behind the message. */
    fun pageVisible() {
        if (!arrived) return
        failures = 0
        message.visibility = View.GONE
    }

    private fun show(trying: Boolean) {
        button.isEnabled = !trying
        button.setText(if (trying) R.string.page_loading else R.string.page_try_again)
        message.visibility = View.VISIBLE
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        // Some phones throw here (WorkManager of Google catches the same). "Try Again" works without it.
        try { context.getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(networkBack) } catch (e: RuntimeException) {}
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        try { context.getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(networkBack) } catch (e: RuntimeException) {}
        main.removeCallbacksAndMessages(null)
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()

    private companion object {
        val WAITS = longArrayOf(1_000, 4_000)
        const val FILL = ViewGroup.LayoutParams.MATCH_PARENT
        const val WRAP = ViewGroup.LayoutParams.WRAP_CONTENT
        const val PAPER = 0xFFF7EFE0.toInt()
        const val INK = 0xFF141414.toInt()
    }
}
