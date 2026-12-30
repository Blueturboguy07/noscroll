package app.noscroll

import android.annotation.SuppressLint
import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.view.Gravity
import android.webkit.WebView
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import app.noscroll.publik.Publik
import app.noscroll.publik.PublikGateView
import app.noscroll.shield.AccessibilityStatus
import app.noscroll.shield.ShieldSettings
import app.noscroll.shield.StatusActivity
import app.noscroll.web.EngineInjector
import app.noscroll.web.OldWebView
import app.noscroll.web.PageFrame
import app.noscroll.web.SessionCookieJar
import app.noscroll.web.WrappedWebViewClient
import kotlinx.coroutines.launch

private fun otherService(current: String) = if (current == "instagram") "youtube" else "instagram"
private fun serviceLabel(service: String) = if (service == "youtube") "YouTube" else "Instagram"

/**
 * The wrapped browser host.
 *
 * Android's WebView differs from WKWebView in two ways that matter here:
 *
 *  1. There is no per-profile cookie partition, so account isolation is done by
 *     SessionCookieJar rather than by the platform. See that file.
 *  2. `shouldInterceptRequest` exists, so hidden Reel media can be refused at the
 *     network layer instead of merely hidden after download — a real capability
 *     iOS lacks.
 *
 * There is no five-tab shell here (Sleep / Home / Shield / You) the way there is
 * on iOS — that UI was never built for this platform; see the README note added
 * alongside this file. What exists is the minimum needed for the wrapper and the
 * shield to both actually be usable: a way to reach the other probe-verified
 * service, and a way to see and change what's shielded (StatusActivity).
 */
class MainActivity : AppCompatActivity() {

    private lateinit var webView: WebView
    private lateinit var page: PageFrame
    private lateinit var wrappedClient: WrappedWebViewClient
    private lateinit var cookieJar: SessionCookieJar
    private lateinit var settings: ShieldSettings
    private lateinit var switchServiceButton: Button
    private var statusButton: Button? = null

    private var currentService = "instagram"
    private var signedIn = false
    private var pageEnded = false // the process of the page, while the app was in the background

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        savedInstanceState?.getString(SERVICE)?.let { currentService = it }

        // Sign in with publik (publik/Publik.kt). Required mode: it comes first, and NoScroll's own
        // screen starts only after the gate lets the person through. Optional mode: no wall; it is
        // on the Status screen, and a device that is already signed in starts usage counting.
        Publik.watchForeground(application)
        Publik.launchArguments = Publik.launchArgumentsFrom(intent?.extras)
        PublikReport.origin = Publik.origin // a test publik gets the bug reports too
        // Signed in earlier in this process (for example, the Shield's "open" button or a recreated
        // activity): go straight to the app; the gate does not show again.
        if (Publik.signedInThisProcess) {
            signedIn = true
            return
        }
        if (Publik.GATE_OPTIONAL) {
            signedIn = true
            lifecycleScope.launch { Publik.resume(this@MainActivity) }
            return
        }
        val gate = PublikGateView(this)
        setContentView(gate.view)
        lifecycleScope.launch {
            Publik.ensureSignedIn(this@MainActivity, gate)
            signedIn = true
            if (lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) enter()
        }
    }

    /**
     * The step "Found a bug? Have an idea?" (PublikReport.kt) comes one time, before the web view: a service that
     * loads and plays behind it would disturb. When it closes, onResume comes here again and the app starts.
     */
    private fun enter() {
        if (!PublikReport.showStepOnce(this)) startApp()
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun startApp() {
        cookieJar = SessionCookieJar(this)
        settings = ShieldSettings(this)
        // Fresh installs must block by default (README: "the core ones —
        // Reels, Shorts, Explore, suggested posts — arrive switched on"). Not
        // calling this was the reason the shield could never appear even
        // with the accessibility permission granted: nothing was ever
        // marked as shielded. Idempotent — see the doc comment on it.
        settings.ensureDefaultsInitialized()

        wrappedClient = WrappedWebViewClient(
            onRouteChange = { /* engine handles SPA routing in-page */ },
            isMediaBlockingEnabled = { true },
        )

        webView = WebView(this).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.mediaPlaybackRequiresUserGesture = false
            // Stock UA, unmodified: a custom user agent is a fingerprint that
            // raises the rate of "suspicious login attempt" checkpoints against
            // our users' own accounts.
            webViewClient = wrappedClient
            addJavascriptInterface(EngineInjector.Bridge(), "NoScrollAndroid")
        }
        page = PageFrame(this, webView)
        page.onProcessEnd = {
            when {
                !lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) -> pageEnded = true
                comesBack() -> recreate()
                else -> page.stayEnded { recreate() }
            }
        }

        switchServiceButton = Button(this).apply {
            isAllCaps = false
            setOnClickListener { switchService(otherService(currentService)) }
        }

        // Blocking failures used to be silent — no screen anywhere told
        // you whether the accessibility permission was granted or
        // whether anything was actually marked as shielded. This is
        // the way in to that answer, always reachable regardless of
        // which service is loaded.
        val status = Button(this).apply {
            isAllCaps = false
            setOnClickListener {
                startActivity(Intent(this@MainActivity, StatusActivity::class.java))
            }
        }
        statusButton = status
        labelStatusButton()

        // A bar above the page, not buttons on the page: there they cover the
        // page's own controls (the search of YouTube is at the top right).
        val wrap = LinearLayout.LayoutParams.WRAP_CONTENT
        val fill = LinearLayout.LayoutParams.MATCH_PARENT
        val bar = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), 0, dp(12), 0)
            addView(FrameLayout(context).apply { addView(switchServiceButton, FrameLayout.LayoutParams(wrap, wrap)) }, LinearLayout.LayoutParams(0, wrap, 1f))
            addView(BugButton(context))
            addView(status)
        }
        setContentView(
            LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                addView(bar, LinearLayout.LayoutParams(fill, wrap))
                addView(PublikUpdate.Card(context, false), LinearLayout.LayoutParams(fill, wrap))
                OldWebView.notice(context)?.let { addView(it, LinearLayout.LayoutParams(fill, wrap)) }
                addView(page, LinearLayout.LayoutParams(fill, 0, 1f))
            },
        )

        lifecycleScope.launch {
            cookieJar.switchTo(DEFAULT_ACCOUNT)
            loadService(currentService)
        }
    }

    /** User-initiated switch between the two probe-verified services. */
    private fun switchService(service: String) {
        if (service == currentService) return
        currentService = service
        loadService(service)
    }

    private fun loadService(service: String) {
        switchServiceButton.text = getString(R.string.switch_service_button, serviceLabel(otherService(service)))
        EngineInjector.install(this, webView, page, wrappedClient, service)
        page.load(homeUrl(service))
        PublikReport.page(serviceLabel(service))
    }

    /** A page can end its process each time, soon after it is there. Three times it comes back, then the message comes. */
    private fun comesBack(): Boolean {
        val now = SystemClock.elapsedRealtime()
        ends = if (now - lastEnd < 60_000) ends + 1 else 1
        lastEnd = now
        return ends <= 3
    }

    private fun homeUrl(service: String) = when (service) {
        "youtube" -> "https://m.youtube.com/"
        else -> "https://www.instagram.com/"
    }

    /** Until the apps themselves are blocked, the button says what it is for. */
    private fun labelStatusButton() {
        val on = AccessibilityStatus.isForegroundMonitorEnabled(this)
        statusButton?.setText(if (on) R.string.status_button else R.string.status_block_apps_button)
    }

    override fun onResume() {
        super.onResume()
        if (pageEnded) {
            pageEnded = false
            recreate()
            return
        }
        if (signedIn && !::webView.isInitialized) enter()
        labelStatusButton()
        if (::page.isInitialized) {
            PublikReport.page(serviceLabel(currentService))
            page.tryAgain()
        }
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putString(SERVICE, currentService)
    }

    override fun onPause() {
        super.onPause()
        if (!::cookieJar.isInitialized) return // still on Sign in with publik
        // Persist the outgoing session before anything else can touch the
        // process-global jar.
        cookieJar.currentAccountId()?.let { cookieJar.save(it) }
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (::webView.isInitialized && webView.canGoBack()) webView.goBack() else super.onBackPressed()
    }

    companion object {
        private const val DEFAULT_ACCOUNT = "default"
        private const val SERVICE = "service"

        // These stay when the screen is made new.
        private var ends = 0
        private var lastEnd = 0L
    }
}
