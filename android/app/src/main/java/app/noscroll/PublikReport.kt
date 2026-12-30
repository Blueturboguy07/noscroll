// "Report a Bug" for Android (publik): the page without Compose, the button, and the call.
// Put it into the package of your app's namespace, and change the package and APP_SLUG.
// It needs androidx.activity 1.7 and androidx.core 1.12, or newer. AppCompat, Compose and Capacitor apps have them.
package app.noscroll

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.SharedPreferences
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.graphics.drawable.RippleDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.Editable
import android.text.InputFilter
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.GetMultipleContents
import androidx.activity.result.contract.ActivityResultContracts.PickMultipleVisualMedia
import androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia
import androidx.core.graphics.ColorUtils
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.Timer
import java.util.UUID
import kotlin.concurrent.schedule
import kotlin.concurrent.thread
import kotlin.math.max
import kotlin.math.roundToInt

private const val APP_SLUG = "noscroll"

/** The texts of the step and the new texts of the page. %s is the name of the app. */
class ReportWords(
    val stepTitle: String = "Found a bug? Have an idea?",
    val stepText: String = "Press this button at the top right at any time. Tell us what is broken, what you miss, or what you think of %s.",
    val stepAnswer: String = "Leave your email, and we will respond to you within 24 hours.",
    val stepSend: String = "Send Feedback",
    val stepOk: String = "Got It",
    val what: String = "What went wrong, or what is your idea?",
    val whatHint: String = "What did you do? What happened? What do you want to see?",
    val emailHint: String = "We will respond to you within 24 hours",
    val answer: String = "We will respond to you within 24 hours.",
)

/** What the page shows. It stays when the page closes, until it is sent. */
object PublikReport {
    const val TITLE = "Report a Bug"
    const val LEAST = 10
    const val MOST = 4000
    const val PICTURES = 3
    private const val UNREACHABLE = "publik is not reachable. Check your connection."

    /** The publik install key (pk_...), when the app has one. It runs on a background thread. */
    @JvmStatic var installKey: () -> String? = { null }
    /** The background and the text color of the page, for dark = true and false. */
    @JvmStatic var colors: (Boolean) -> Pair<Int, Int> = { dark -> if (dark) 0xFF121212.toInt() to 0xFFF2F2F2.toInt() else 0xFFFFFFFF.toInt() to 0xFF161616.toInt() }

    /** An app with other languages, or with its button in another place, gives its own texts here. */
    @JvmStatic var words: (Context) -> ReportWords = { ReportWords() }

    enum class State { WRITE, SENDING, SENT }
    var text = ""
    var email = ""
    var pictures = listOf<ByteArray>()
    var details = ""; private set
    var key: String? = null; private set
    var state = State.WRITE; private set
    var error = ""
    /** The open page. It runs on the main thread when something changed. */
    var changed: () -> Unit = {}
    internal var origin = "https://publikhq.com" // only a test changes it
    private val pages = mutableListOf<String>()
    private val messages = mutableListOf<String>()

    /** Call it when a main page opens. Give the name of the page, never a text or a file name of the person. */
    @JvmStatic fun page(name: String) = keep(pages, name.take(40), 8)
    /** Call it when the app shows or catches an error. */
    @JvmStatic fun message(text: String?) = keep(messages, clean(text.orEmpty()).take(160), 5)
    private fun keep(list: MutableList<String>, text: String, most: Int) = synchronized(list) {
        if (text.isNotBlank() && list.lastOrNull() != text) list += text
        if (list.size > most) list.removeAt(0)
    }

    /** Opens the page. Your text of the last time is still there. */
    @JvmStatic fun open(context: Context) {
        val inside = generateSequence(context) { (it as? ContextWrapper)?.baseContext }.any { it is Activity }
        context.startActivity(Intent(context, ReportActivity::class.java).apply { if (!inside) addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) })
    }

    // The step "Found a bug? Have an idea?": one time for each install.
    internal const val STEP = "publik-feedback-step"
    internal var stepClosed = false // if the settings cannot be written, the step comes one time for each start
    internal fun stepDue(store: SharedPreferences) = !stepClosed && !store.getBoolean(STEP, false)
    internal fun stepSeen(store: SharedPreferences) { stepClosed = true; store.edit().putBoolean(STEP, true).apply() }
    private fun store(context: Context) = context.getSharedPreferences(STEP, Context.MODE_PRIVATE)
    /** True until the person closes the step. */
    @JvmStatic fun stepDue(context: Context) = stepDue(store(context))
    /** Only an app that draws the step itself calls it, when the person closes the step. */
    @JvmStatic fun stepSeen(context: Context) = stepSeen(store(context))

    /** Shows the step as a full page, one time for each install. Call it when a main page is open and nothing runs or lies over it. True when it opens. */
    @JvmStatic fun showStepOnce(activity: Activity): Boolean {
        if (activity.isFinishing || !stepDue(activity)) return false
        activity.startActivity(Intent(activity, ReportActivity::class.java).putExtra(STEP, true).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP))
        return true
    }

    /** The page calls it when it opens. */
    fun begin(context: Context) {
        val app = context.packageManager.getApplicationLabel(context.applicationInfo)
        val c = context.resources.configuration
        details = details("$app ${version(context)} on Android ${Build.VERSION.RELEASE}, ${Build.MANUFACTURER} ${Build.MODEL}, ${c.screenWidthDp} x ${c.screenHeightDp}")
        error = ""
        if (state == State.SENT) state = State.WRITE
        thread { val k = runCatching(installKey).getOrNull(); main { key = k; changed() } }
    }

    fun send(context: Context) {
        if (state != State.WRITE || text.trim().length < LEAST) return
        state = State.SENDING; error = ""; changed()
        val version = version(context)
        thread {
            val fault = post(version, "${text.trim()}\n\n$details", email.trim(), pictures, key)
            main {
                state = if (fault == null) State.SENT else State.WRITE
                if (fault == null) { text = ""; pictures = listOf() } else error = "$fault Your text stays here."
                changed()
            }
        }
    }

    /** Reads the pictures, at most 1600 px long, as JPEG. */
    fun add(context: Context, from: List<Uri>) {
        val app = context.applicationContext
        thread {
            val read = from.take(PICTURES).map { runCatching { jpeg(app, it) }.getOrNull() }
            main { pictures = (pictures + read.filterNotNull()).take(PICTURES); error = if (null in read) "This picture does not open." else ""; changed() }
        }
    }

    internal fun details(phone: String) = listOfNotNull(phone,
        synchronized(pages) { if (pages.isEmpty()) null else "Pages: ${pages.joinToString(" > ")}" },
        synchronized(messages) { if (messages.isEmpty()) null else "Messages: ${messages.joinToString(" | ")}" }).joinToString("\n").take(950)

    // An IPv4 address. The IPv6 forms below can end with one.
    private const val IP4 = "(?:(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)\\.){3}(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)"
    private val hidden = listOf(
        Regex("bearer\\s+\\S+", RegexOption.IGNORE_CASE) to "Bearer [key]",
        Regex("(?<![a-z])(pk_|pat_|pbt_|sk-)[\\w.-]+", RegexOption.IGNORE_CASE) to "[key]",
        Regex("\\S+@[^\\s@]+\\.\\w+") to "[mail]",
        Regex("(https?://[^\\s?#]+)[?#]\\S*", RegexOption.IGNORE_CASE) to "$1",
        // IPv6: in brackets with a port, then in full, then with "::". Then IPv4 with a port.
        Regex("\\[[0-9a-f.]*:[0-9a-f.]*:[0-9a-f:.]*(?:%\\w+)?\\](?::\\d{1,5})?", RegexOption.IGNORE_CASE) to "[ip]",
        Regex("(?<![\\w.])(?<![0-9a-f]:)(?:(?:[0-9a-f]{1,4}:){7}[0-9a-f]{1,4}|(?:[0-9a-f]{1,4}:){6}$IP4|(?=[0-9a-f:]*[0-9a-f])(?:(?:[0-9a-f]{1,4}:){0,6}[0-9a-f]{1,4})?::(?:(?:[0-9a-f]{1,4}:){0,6}(?:$IP4|[0-9a-f]{1,4}))?)(?:%\\w+)?(?!\\w|:[0-9a-f])", RegexOption.IGNORE_CASE) to "[ip]",
        Regex("(?<![\\w.])$IP4(?::\\d{1,5})?(?!\\w|\\.\\d)") to "[ip]",
        // A path to the next `"` or `: `, because a name of a file can have spaces.
        Regex("(\\b(file|content|ph):/{1,3}|\\\\\\\\(?=\\w)|(?<![\\w/.])((~|[a-z]:)[/\\\\]|[/\\\\](users|home|root|data|storage|sdcard|mnt|media|volumes|private|var|tmp)[/\\\\]))((?!: )[^\"\\n])*", RegexOption.IGNORE_CASE) to "[path]",
        // The name of a file without its path, and every name in curly quotes.
        Regex("“[^”\\n]*”|„[^“”\\n]*[“”]|«[^»\\n]*»") to "“...”",
        // "Couldn't open Anna Miller: denied": all up to ": " is a name, also with no ending. The error behind it often has the name again.
        Regex("\\b((?:could(?: not|n['’]t)|can(?:not|['’]t)|failed to|unable to) (?:open|place|read|write) )(?!propert|a named|the ['\"]|\"?\\[path\\]\"?:)(.+?)(?=:\\s)(?:: \\2(?=:\\s|$))*", RegexOption.IGNORE_CASE) to "$1[file]",
        // A word with any ending, and the words before it. Not a version, a host, a type of error or a call in code.
        Regex("((?:^|\\n|:\\s|(?<!\\w)'|\"|[\"'`][^\\w\\s\"'`]* |https?://\\S+ )(?:(?:could(?: not|n['’]t)|can(?:not|['’]t)|failed to|unable to) \\w+ )?)[^:\"'`\\n]*(?:(?:(?<=\\w)'(?=\\w)|:(?=[^\\s/]))[^:\"'`\\n]*){0,40}[^\\s:\"'`](?<!\\b(?:java|kotlin|android)x?\\.[\\w.\$]{0,80})\\.(?!(?:com|org|net|io)\\b|\\w*(?:error|exception)\\b)(?:[a-z][a-z\\d]+|7z|3ds|3mf|3gp|3fr)(?![a-z\\d_@/\\\\(-]|\\.\\w|:\\d|\\)? is (?:not (?:a (?:function|constructor)|defined|iterable|an object)|undefined|null))", RegexOption.IGNORE_CASE) to "$1[file]",
        Regex("((?<!\\w)'|\")?(?:(?<=['\"])[^'\"\\n]*|[^\\s\"'`<>(]+)\\.(?:pdf|docx?|xlsx?|pptx?|txt|md|csv|rtf|png|jpe?g|gif|webp|heic|svg|psd|mp3|wav|m4a|flac|midi?|mp4|mov|mkv|webm|zip|srt|epub)\\b", RegexOption.IGNORE_CASE) to "$1[file]",
    )
    internal fun clean(text: String) = hidden.fold(text.take(1000)) { t, (find, put) -> find.replace(t, put) }.replace(Regex("\\s+"), " ").trim()

    /** Sends the report. It gives null when the report arrived, else one sentence. Not on the main thread. */
    internal fun post(version: String, description: String, email: String, pictures: List<ByteArray>, key: String?): String? {
        val edge = "publik-${UUID.randomUUID()}"
        val body = ByteArrayOutputStream()
        fun part(head: String, data: ByteArray) = listOf("--$edge\r\nContent-Disposition: form-data; $head\r\n\r\n".toByteArray(), data, "\r\n".toByteArray()).forEach { body.write(it, 0, it.size) }
        listOf("appSlug" to APP_SLUG, "surface" to "in_app", "appVersion" to version, "platform" to "android", "description" to description, "email" to email)
            .forEach { (name, value) -> if (value.isNotEmpty()) part("name=\"$name\"", value.toByteArray()) }
        pictures.forEachIndexed { i, p -> part("name=\"screenshots\"; filename=\"screenshot-${i + 1}.jpg\"\r\nContent-Type: image/jpeg", p) }
        "--$edge--\r\n".toByteArray().let { body.write(it, 0, it.size) }
        var limit: Timer? = null
        return try {
            val c = URL("$origin/api/report").openConnection() as HttpURLConnection
            limit = Timer(true).apply { schedule(60_000) { c.disconnect() } }
            c.connectTimeout = 30_000; c.readTimeout = 60_000
            c.doOutput = true; c.useCaches = false
            c.setRequestProperty("Accept", "application/json")
            c.setRequestProperty("Content-Type", "multipart/form-data; boundary=$edge")
            if (key != null && Regex("pk_[\\w.-]+").matches(key)) c.setRequestProperty("Authorization", "Bearer $key")
            c.setFixedLengthStreamingMode(body.size())
            c.outputStream.use(body::writeTo)
            val answer = JSONObject((if (c.responseCode < 400) c.inputStream else c.errorStream).bufferedReader().readText())
            if (answer.optBoolean("ok")) null else answer.optString("error").takeIf { " " in it } ?: UNREACHABLE
        } catch (e: Exception) { UNREACHABLE } finally { limit?.cancel() }
    }

    private fun jpeg(context: Context, uri: Uri): ByteArray {
        val files = context.contentResolver
        fun scale(w: Int, h: Int) = minOf(1f, 1600f / max(w, h))
        val picture = if (Build.VERSION.SDK_INT >= 28) ImageDecoder.decodeBitmap(ImageDecoder.createSource(files, uri)) { d, info, _ ->
            val k = scale(info.size.width, info.size.height)
            d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            d.setTargetSize(max(1, (info.size.width * k).roundToInt()), max(1, (info.size.height * k).roundToInt()))
        } else {
            val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            files.openInputStream(uri).use { BitmapFactory.decodeStream(it, null, o) }
            o.inSampleSize = max(1, max(o.outWidth, o.outHeight) / 1600); o.inJustDecodeBounds = false
            val b = files.openInputStream(uri).use { BitmapFactory.decodeStream(it, null, o) }!!
            val k = scale(b.width, b.height)
            Bitmap.createScaledBitmap(b, max(1, (b.width * k).roundToInt()), max(1, (b.height * k).roundToInt()), true)
        }
        return ByteArrayOutputStream().also { picture.compress(Bitmap.CompressFormat.JPEG, 80, it) }.toByteArray()
    }

    private fun version(context: Context) = context.packageManager.getPackageInfo(context.packageName, 0).versionName ?: "?"
    private fun main(run: () -> Unit) { Handler(Looper.getMainLooper()).post(run) }
}

private fun Context.dp(n: Int) = (n * resources.displayMetrics.density).roundToInt()
private fun Context.dark() = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
private fun alpha(color: Int, a: Int) = ColorUtils.setAlphaComponent(color, a)
private fun Context.shape(fill: Int, line: Int, radius: Int) = GradientDrawable().apply { setColor(fill); setStroke(dp(1), line); cornerRadius = dp(radius).toFloat() }
/** A shape that shows a touch and the focus of a keyboard. */
private fun Context.press(fill: Int, line: Int, radius: Int, ink: Int) = RippleDrawable(ColorStateList.valueOf(alpha(ink, 70)), shape(fill, line, radius), shape(Color.BLACK, Color.BLACK, radius))

/** The round button, for views: 36 dp, in a touch area of 44 dp. Put it at the top right of every main page. */
class BugButton @JvmOverloads constructor(
    context: Context,
    attrs: android.util.AttributeSet? = null,
    /** The background and the text color of the page, when the page has its own colors. */
    colors: Pair<Int, Int> = PublikReport.colors(context.dark()),
) : ImageButton(context, attrs) {
    init {
        val (back, ink) = colors
        background = InsetDrawable(context.press(back, alpha(ink, 40), 18, ink), context.dp(4))
        setImageResource(R.drawable.ic_publik_bug)
        imageTintList = ColorStateList.valueOf(ink)
        scaleType = ScaleType.CENTER
        contentDescription = PublikReport.TITLE
        setOnClickListener { PublikReport.open(context) }
    }
    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(context.dp(44), context.dp(44))

    companion object {
        /** For a page with no bar: puts the button over the page, under the status bar, 16 dp from the right edge. Call it after setContentView. */
        @JvmStatic fun attach(activity: Activity) = BugButton(activity).also { b ->
            val place = FrameLayout.LayoutParams(activity.dp(44), activity.dp(44), Gravity.TOP or Gravity.RIGHT)
            place.setMargins(0, activity.dp(4), activity.dp(12), 0) // a page that ends at the status bar gets no insets
            activity.addContentView(b, place)
            ViewCompat.setOnApplyWindowInsetsListener(b) { v, all ->
                val i = all.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
                place.setMargins(0, i.top + activity.dp(4), i.right + activity.dp(12), 0); v.layoutParams = place
                all
            }
            ViewCompat.requestApplyInsets(b)
        }
    }
}

/** The page "Report a Bug" with plain views. The button and the menu of the app's icon open it. It also shows the step "Found a bug? Have an idea?". */
class ReportActivity : ComponentActivity() {
    private val report = PublikReport
    private val words by lazy { report.words(this) }
    private var step = false
    private var back = 0
    private var ink = 0
    private lateinit var what: EditText
    private lateinit var email: EditText
    private lateinit var pictures: LinearLayout
    private lateinit var also: TextView
    private lateinit var error: TextView
    private lateinit var send: Button
    private var sent = false
    private val onChange = { update() }
    private val pick = registerForActivityResult(PickMultipleVisualMedia(PublikReport.PICTURES)) { report.add(this, it) }
    private val pickOld = registerForActivityResult(GetMultipleContents()) { report.add(this, it) }

    override fun onCreate(savedInstanceState: Bundle?) {
        requestWindowFeature(Window.FEATURE_NO_TITLE)
        super.onCreate(savedInstanceState)
        step = intent.getBooleanExtra(PublikReport.STEP, false) && report.stepDue(this)
        title = if (step) words.stepTitle else PublikReport.TITLE
        report.colors(dark()).let { back = it.first; ink = it.second }
        // The page fills the screen, under the bars too. (enableEdgeToEdge needs androidx.activity 1.8, and AppCompat 1.7.0 brings 1.7.0.)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.statusBarColor = back
        if (Build.VERSION.SDK_INT >= 26) window.navigationBarColor = back // before 26 its buttons are always white
        WindowCompat.getInsetsController(window, window.decorView).run {
            isAppearanceLightStatusBars = ColorUtils.calculateLuminance(back) > .5
            isAppearanceLightNavigationBars = isAppearanceLightStatusBars
        }
        if (savedInstanceState == null || report.details.isEmpty()) report.begin(this)
        show(if (step) stepPage() else page())
    }
    override fun onStart() {
        super.onStart()
        if (!step) front()
    }
    /** Two pages can be open: one in the app and one from the menu of its icon. The one in front shows and gets everything. */
    private fun front() {
        report.changed = onChange
        if (what.text.toString() != report.text) what.setText(report.text)
        if (email.text.toString() != report.email) email.setText(report.email)
        update()
    }
    /** "Got It", the back key and Escape close the step. */
    override fun finish() { if (step) report.stepSeen(this); super.finish() }
    override fun onDestroy() { if (report.changed === onChange) report.changed = {}; super.onDestroy() }
    override fun onKeyUp(code: Int, event: KeyEvent): Boolean = if (code == KeyEvent.KEYCODE_ESCAPE) { finish(); true } else super.onKeyUp(code, event)

    private fun stepPage() = column().apply {
        val app = packageManager.getApplicationLabel(applicationInfo).toString()
        val main = column().apply { gravity = Gravity.CENTER; setPadding(dp(24), dp(24), dp(24), dp(8)) }
        val bug = ImageView(context).apply { setImageResource(R.drawable.ic_publik_bug); imageTintList = ColorStateList.valueOf(ink); setPadding(dp(13), dp(13), dp(13), dp(13)); background = shape(back, alpha(ink, 40), 28) }
        main.addView(bug, LinearLayout.LayoutParams(dp(56), dp(56)))
        fun line(text: String, size: Float, bold: Boolean, top: Int) = label(text, size, bold).apply { gravity = Gravity.CENTER; setPadding(0, dp(top), 0, 0) }.also(main::addView)
        ViewCompat.setAccessibilityHeading(line(words.stepTitle, 26f, true, 16), true)
        line(words.stepText.replace("%s", app), 16f, false, 12)
        line(words.stepAnswer, 16f, true, 12)
        addView(ScrollView(context).apply { isFillViewport = true; addView(main) }, LinearLayout.LayoutParams(-1, 0, 1f))
        addView(main(words.stepSend, second = true) {
            report.stepSeen(context); step = false
            title = PublikReport.TITLE
            show(page()); front()
        })
        addView(main(words.stepOk) { finish() }.apply { (layoutParams as LinearLayout.LayoutParams).topMargin = 0; post { requestFocus() } })
    }

    private fun page() = column().apply {
        val head = FrameLayout(context)
        head.addView(label(PublikReport.TITLE, 16f, bold = true).apply { gravity = Gravity.CENTER; ViewCompat.setAccessibilityHeading(this, true) }, FrameLayout.LayoutParams(-1, -1))
        head.addView(key("×", "Close", 28) { finish() }.apply { textSize = 28f }, FrameLayout.LayoutParams(dp(56), dp(56), Gravity.START))
        addView(head, LinearLayout.LayoutParams(-1, dp(56)))
        val form = column().apply { setPadding(dp(16), dp(4), dp(16), dp(24)) }
        what = field(form, words.what, words.whatHint, report.text, PublikReport.MOST, InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES) { report.text = it; report.error = "" }
            .apply { minLines = 6; gravity = Gravity.TOP }
        form.addView(label("Screenshots (optional)", 14f, bold = true).apply { setPadding(0, dp(20), 0, dp(8)) })
        pictures = LinearLayout(context).also(form::addView)
        email = field(form, "Email (optional)", words.emailHint, report.email, 320, InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS) { report.email = it }
        also = label("", 12f, muted = true).apply { setPadding(0, dp(20), 0, 0); setTextIsSelectable(true) }.also(form::addView)
        addView(ScrollView(context).apply { addView(form) }, LinearLayout.LayoutParams(-1, 0, 1f))
        error = label("", 14f).apply { setPadding(dp(16), dp(12), dp(16), 0); accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_ASSERTIVE }.also(::addView)
        send = main("Send Report") { report.send(context) }.also(::addView)
    }

    /** Puts the state of the report into the views. */
    private fun update() {
        if (report.state == PublikReport.State.SENT) { if (!sent) show(thanks()); sent = true; return }
        val writes = report.state == PublikReport.State.WRITE
        send.text = if (writes) "Send Report" else "Sending..."
        send.isEnabled = writes && report.text.trim().length >= PublikReport.LEAST
        send.alpha = if (send.isEnabled) 1f else .45f
        what.isEnabled = writes; email.isEnabled = writes // what a person adds now would be lost
        // Android 16: the keyboard keeps its line to a field that is off and types into it. A restart cuts the line, and the focus goes too.
        for (v in listOf(what, email)) { if (!writes) getSystemService(InputMethodManager::class.java).restartInput(v); v.isFocusable = writes; v.isFocusableInTouchMode = writes }
        error.text = report.error
        error.visibility = if (report.error.isEmpty()) View.GONE else View.VISIBLE
        also.text = "Also sent:\n${report.details}" + if (report.key != null) "\n\nThe publik key of this app goes with it, so that we can answer to your publik account." else ""
        val shown = report.pictures to writes
        if (pictures.tag == shown) return
        pictures.tag = shown
        pictures.removeAllViews()
        report.pictures.forEachIndexed { i, p ->
            val box = FrameLayout(this)
            box.addView(ImageView(this).apply { setImageBitmap(BitmapFactory.decodeByteArray(p, 0, p.size, BitmapFactory.Options().apply { inSampleSize = 4 })); scaleType = ImageView.ScaleType.CENTER_CROP; contentDescription = "Screenshot ${i + 1}" }, FrameLayout.LayoutParams(dp(72), dp(96), Gravity.BOTTOM))
            box.addView(key("×", "Remove Screenshot ${i + 1}", 12, alpha(ink, 90), 10) { report.pictures = report.pictures - p; update() }.apply { textSize = 18f; isEnabled = writes }, FrameLayout.LayoutParams(dp(44), dp(44), Gravity.TOP or Gravity.END))
            pictures.addView(box, LinearLayout.LayoutParams(dp(84), dp(108)))
        }
        if (report.pictures.size < PublikReport.PICTURES) pictures.addView(key("+", "Add Screenshot", 10, alpha(ink, 90)) { add() }.apply { textSize = 24f; isEnabled = writes }, LinearLayout.LayoutParams(dp(72), dp(96)).apply { topMargin = dp(12) })
    }
    /** The photo picker of Android needs no permission. A phone without one opens a file app. */
    private fun add() {
        try { pick.launch(PickVisualMediaRequest(PickVisualMedia.ImageOnly)) } catch (e: ActivityNotFoundException) {
            try { pickOld.launch("image/*") } catch (e: ActivityNotFoundException) { report.error = "This phone has no app that opens pictures."; update() }
        }
    }

    private fun thanks() = column().apply {
        val app = packageManager.getApplicationLabel(applicationInfo)
        val main = column().apply { gravity = Gravity.CENTER; setPadding(dp(24), dp(24), dp(24), dp(24)) }
        main.addView(label("✓", 32f, color = back).apply { gravity = Gravity.CENTER; background = shape(ink, ink, 32); importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO }, LinearLayout.LayoutParams(dp(64), dp(64)))
        main.addView(label("Report sent", 26f, bold = true).apply { gravity = Gravity.CENTER; setPadding(0, dp(16), 0, dp(8)); accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE })
        main.addView(label("Thank you. It is now with the people who build $app.", 16f).apply { gravity = Gravity.CENTER })
        if (report.email.isNotBlank()) main.addView(label(words.answer, 16f).apply { gravity = Gravity.CENTER; setPadding(0, dp(8), 0, 0) })
        addView(ScrollView(context).apply { isFillViewport = true; addView(main) }, LinearLayout.LayoutParams(-1, 0, 1f))
        addView(main("Done") { finish() })
    }

    // The parts of the two pages.
    private fun column() = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
    private fun show(view: View) {
        view.setBackgroundColor(back)
        ViewCompat.setOnApplyWindowInsetsListener(view) { v, all ->
            val i = all.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.ime())
            v.setPadding(i.left, i.top, i.right, i.bottom); WindowInsetsCompat.CONSUMED
        }
        setContentView(view)
        ViewCompat.requestApplyInsets(view)
    }
    private fun label(text: String, size: Float, bold: Boolean = false, muted: Boolean = false, color: Int = ink) = TextView(this).apply {
        this.text = text; textSize = size; setTextColor(if (muted) alpha(color, 170) else color); if (bold) typeface = Typeface.DEFAULT_BOLD
    }
    private fun key(text: String, name: String, radius: Int, line: Int = Color.TRANSPARENT, inset: Int = 0, run: () -> Unit) = Button(this).apply {
        this.text = text; contentDescription = name; setTextColor(ink); setPadding(0, 0, 0, 0); stateListAnimator = null; minWidth = 0; minHeight = 0
        background = InsetDrawable(press(back, line, radius, ink), dp(inset))
        setOnClickListener { run() }
    }
    private fun main(text: String, second: Boolean = false, run: () -> Unit) = Button(this).apply {
        this.text = text; textSize = 16f; isAllCaps = false; setTextColor(if (second) ink else back); stateListAnimator = null
        background = if (second) press(back, alpha(ink, 90), 24, ink) else press(ink, ink, 24, back)
        layoutParams = LinearLayout.LayoutParams(-1, dp(48)).apply { setMargins(dp(16), dp(12), dp(16), dp(12)) }
        setOnClickListener { run() }
    }
    private fun field(form: ViewGroup, name: String, hint: String, value: String, most: Int, type: Int, changed: (String) -> Unit): EditText {
        val e = EditText(this).apply {
            id = if (most == PublikReport.MOST) android.R.id.text1 else android.R.id.text2
            inputType = InputType.TYPE_CLASS_TEXT or type
            filters = arrayOf(InputFilter.LengthFilter(most)); setText(value); this.hint = hint; textSize = 16f
            setTextColor(ink); setHintTextColor(alpha(ink, 170)); setPadding(dp(14), dp(12), dp(14), dp(12))
            fun box(focus: Boolean) { background = shape(alpha(ink, 10), if (focus) ink else alpha(ink, 60), 12) }
            box(false); setOnFocusChangeListener { _, focus -> box(focus) }
            addTextChangedListener(object : TextWatcher {
                override fun afterTextChanged(s: Editable) { changed(s.toString()); update() }
                override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            })
        }
        form.addView(label(name, 14f, bold = true).apply { labelFor = e.id; setPadding(0, dp(if (most == PublikReport.MOST) 0 else 20), 0, dp(8)) })
        form.addView(e, LinearLayout.LayoutParams(-1, -2))
        return e
    }
}
