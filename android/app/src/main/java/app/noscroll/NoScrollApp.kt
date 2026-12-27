package app.noscroll

import android.app.Application
import app.noscroll.publik.Publik

/** Starts before every screen: the menu of the app's icon opens Report a Bug without MainActivity. */
class NoScrollApp : Application() {
    override fun onCreate() {
        super.onCreate()
        PublikReport.installKey = { Publik.readCredential(this)?.key }
        // The background and the text of Theme.AppCompat.DayNight.
        PublikReport.colors = { dark ->
            if (dark) 0xFF303030.toInt() to 0xFFFFFFFF.toInt() else 0xFFFAFAFA.toInt() to 0xFF212121.toInt()
        }
    }
}
