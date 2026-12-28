package app.noscroll

import android.app.Application
import app.noscroll.publik.Publik
import app.noscroll.publik.PublikSignInDialog
import java.util.function.BooleanSupplier

/** Starts before every screen: the menu of the app's icon opens Report a Bug without MainActivity. */
class NoScrollApp : Application() {
    override fun onCreate() {
        super.onCreate()
        PublikReport.installKey = { Publik.readCredential(this)?.key }
        // A sign-in and a bug report that is not sent do not survive an update.
        PublikUpdate.busy = BooleanSupplier { PublikSignInDialog.isOpen || PublikReport.text.isNotBlank() || PublikReport.state == PublikReport.State.SENDING }
        PublikUpdate.start(this, Publik.APP_SLUG)
        // The background and the text of Theme.AppCompat.DayNight.
        PublikReport.colors = { dark ->
            if (dark) 0xFF303030.toInt() to 0xFFFFFFFF.toInt() else 0xFFFAFAFA.toInt() to 0xFF212121.toInt()
        }
    }
}
