package app.noscroll

import android.os.Bundle
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import androidx.core.view.WindowCompat

/** Test branch only: BugButton.attach on a page with no bar. "edge" = the page goes under the system bars. */
class AttachTest : AppCompatActivity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        if (intent.getBooleanExtra("edge", false)) WindowCompat.setDecorFitsSystemWindows(window, false)
        setContentView(TextView(this).apply { text = "A page with no bar"; textSize = 20f; setBackgroundColor(0x3300AA00) })
        BugButton.attach(this)
    }
}
