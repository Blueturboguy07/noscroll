package app.noscroll.publik

import android.annotation.SuppressLint
import android.app.Activity
import android.app.Dialog
import android.graphics.Bitmap
import android.graphics.Typeface
import android.os.Message
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import app.noscroll.PublikReport

/**
 * Sign in with publik inside the app: publik's sign-in page (/embed/claim/<code>) in a full-screen WebView.
 * No browser, no Custom Tab and no other app opens:
 *  - the main frame loads only publik pages (Publik.signInMayLoad); a refused link goes nowhere;
 *  - no link ever goes to an Intent, and the page cannot open a new window;
 *  - when it ends, the WebView is destroyed and publik's web storage on this device is deleted.
 * It ends with "done" when the page has loaded a path that starts with /embed/done, and with "closed" when
 * the person taps Close or the back button.
 */
class PublikSignInDialog(
    private val activity: Activity,
    private val url: String,
    private val origin: String,
    private val onEnd: (String) -> Unit,
) {
    private val paper = 0xFFF7EFE0.toInt()
    private val ink = 0xFF141414.toInt()
    private val dialog = Dialog(activity, android.R.style.Theme_DeviceDefault_Light_NoActionBar)
    private val webView = WebView(activity)
    private val problem = TextView(activity)
    private val tryAgain = Button(activity)
    private var reachedDone = false
    private var ended = false

    companion object {
        /** True while the person signs in. An update waits for the end. */
        @Volatile var isOpen = false
            private set
    }

    @SuppressLint("SetJavaScriptEnabled")
    fun show() {
        webView.settings.apply {
            javaScriptEnabled = true // publik's sign-in page is a script page
            domStorageEnabled = true
            setSupportMultipleWindows(false) // a link that asks for a new window loads in this view
            javaScriptCanOpenWindowsAutomatically = false
            allowFileAccess = false
            allowContentAccess = false
        }
        webView.setBackgroundColor(paper)
        webView.webViewClient = object : WebViewClient() {
            // true: this WebView does not load it, and nothing else does (no Intent, no browser).
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val target = request.url.toString()
                if (request.isForMainFrame && Publik.isEmbedDone(target, origin)) reachedDone = true
                return !Publik.signInMayLoad(target, request.isForMainFrame, origin)
            }

            override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
                if (url != null && Publik.isEmbedDone(url, origin)) reachedDone = true
            }

            // After the done page loaded: the device was linked before the page moved there.
            override fun onPageFinished(view: WebView, url: String?) {
                if (reachedDone || (url != null && Publik.isEmbedDone(url, origin))) finish("done")
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (!request.isForMainFrame) return
                if (reachedDone) return finish("done") // the done page did not load, but the device was linked before
                webView.visibility = View.GONE
                problem.visibility = View.VISIBLE
                PublikReport.message(problem.text.toString())
                tryAgain.visibility = View.VISIBLE
            }
        }
        webView.webChromeClient = object : WebChromeClient() {
            override fun onCreateWindow(view: WebView, isDialog: Boolean, isUserGesture: Boolean, resultMsg: Message?): Boolean = false
        }

        val title = TextView(activity).apply {
            text = "Sign in with publik"
            textSize = 17f
            setTextColor(ink)
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER_VERTICAL
        }
        val close = Button(activity).apply {
            text = "Close"
            isAllCaps = false
            textSize = 17f
            setTextColor(ink)
            setBackgroundColor(paper)
            contentDescription = "Close"
            setOnClickListener { finish("closed") }
        }
        val bar = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(20), dp(4), dp(8), dp(4))
            addView(title, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(close, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(48)))
        }
        problem.apply {
            text = "publik is not reachable. Check your connection."
            textSize = 17f
            setTextColor(ink)
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(28), dp(48), dp(28), dp(12))
            visibility = View.GONE
        }
        tryAgain.apply {
            text = "Try again"
            isAllCaps = false
            textSize = 17f
            visibility = View.GONE
            setOnClickListener { load() }
        }
        val root = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(paper)
            fitsSystemWindows = true
            addView(bar, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            addView(problem, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            addView(tryAgain, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { gravity = Gravity.CENTER_HORIZONTAL })
            addView(webView, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        }

        dialog.setContentView(root)
        dialog.setCancelable(true)
        dialog.setOnCancelListener { finish("closed") } // the back button
        dialog.window?.apply {
            setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            @Suppress("DEPRECATION")
            setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        }
        dialog.show()
        isOpen = true
        load()
    }

    private fun load() {
        problem.visibility = View.GONE
        tryAgain.visibility = View.GONE
        webView.visibility = View.VISIBLE
        webView.loadUrl(url)
    }

    private fun finish(result: String) {
        if (ended) return
        ended = true
        close()
        onEnd(result)
    }

    /** The gate stopped (for example the screen went away): close without a result. */
    fun dismissQuietly() {
        if (ended) return
        ended = true
        close()
    }

    private fun close() {
        isOpen = false
        try { dialog.dismiss() } catch (e: IllegalArgumentException) { /* the window is gone already */ }
        webView.stopLoading()
        webView.destroy()
        // Keep nothing of the sign-in on this device: publik's web storage goes. (Cookies stay: the app's other
        // WebView shares them, and publik's sign-in page keeps its session in the page's memory only.)
        try { WebStorage.getInstance().deleteOrigin(origin) } catch (e: Exception) {}
    }

    private fun dp(value: Int) = (value * activity.resources.displayMetrics.density).toInt()
}
