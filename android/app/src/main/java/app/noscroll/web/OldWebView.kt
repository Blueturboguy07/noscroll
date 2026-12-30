package app.noscroll.web

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.net.Uri
import android.view.Gravity
import android.view.View
import android.webkit.WebView
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import app.noscroll.R

/**
 * The rules need `:has()`, so Chromium 105. With an older web view the Reels and Shorts stay (below 85 the engine
 * does not even start), and nothing told the person. The web view is an app of its own with updates in the store.
 */
object OldWebView {
    private const val NEEDS = 105

    fun isTooOld(version: String?): Boolean = (version?.substringBefore('.')?.toIntOrNull() ?: NEEDS) < NEEDS

    private fun tooOld(): PackageInfo? = WebView.getCurrentWebViewPackage()?.takeIf { isTooOld(it.versionName) }

    /** The words for the person, or null when the web view is new enough. */
    fun warning(context: Context): String? = tooOld()?.let {
        // "Android System WebView", or on some phones "Chrome"
        context.getString(R.string.old_web_view, it.applicationInfo.loadLabel(context.packageManager))
    }

    /** The message above the page, or null when the web view is new enough. */
    fun notice(context: Context): View? {
        val webView = tooOld() ?: return null
        val dp = context.resources.displayMetrics.density
        return LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding((16 * dp).toInt(), (4 * dp).toInt(), (12 * dp).toInt(), (4 * dp).toInt())
            val text = TextView(context).apply {
                text = warning(context)
                setTextAppearance(androidx.appcompat.R.style.TextAppearance_AppCompat_Body1)
            }
            addView(text, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
            addView(Button(context).apply {
                isAllCaps = false
                setText(R.string.old_web_view_update)
                setOnClickListener { openStore(context, webView.packageName) }
            })
        }
    }

    private fun openStore(context: Context, id: String) {
        for (address in listOf("market://details?id=$id", "https://play.google.com/store/apps/details?id=$id")) {
            try {
                return context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(address)))
            } catch (e: ActivityNotFoundException) {
                // no Play Store: the browser shows the same page
            }
        }
    }
}
