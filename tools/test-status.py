"""Run the Android status screen and home button on the JVM, without a device.

Run with python3 tools/test-status.py and kotlinc on PATH (or in KOTLINC). The script compiles the app's own
view construction, refresh, switch listener, onResume and home button code against small fakes for the views.
strings.xml supplies the words. It does not check layout, real Android views or the real accessibility service.
"""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import xml.etree.ElementTree as ET

main = Path(__file__).resolve().parents[1] / "android/app/src/main"
status = (main / "java/app/noscroll/shield/StatusActivity.kt").read_text()
home = (main / "java/app/noscroll/MainActivity.kt").read_text()
strings = ET.parse(main / "res/values/strings.xml").findall("string")
resources = "\n".join(
    f'const val {s.attrib["name"]} = ' + json.dumps((s.text or "").replace("\\'", "'")).replace("$", "\\$")
    for s in strings if s.attrib["name"].startswith("status_")
)


def between(text, start, end):
    assert start in text, f"not found: {start!r}"
    tail = text.split(start, 1)[1]
    assert end in tail, f"not found after {start!r}: {end!r}"
    return tail.split(end, 1)[0]


construction = "bannerText = TextView(this).apply {" + between(
    status, "bannerText = TextView(this).apply {",
    "root.addView(TextView(this).apply {\n            text = getString(R.string.status_shielded_apps)")
parts = {
    "CONSTRUCTION": construction,
    "REFRESH": between(status, "private fun refresh() {", "val stale ="),
    "STATUS_RESUME": between(status, "override fun onResume() {", "\n    }"),
    "SWITCH": between(status, "row.addView(Switch(this).apply {", "\n        })\n        return row"),
    "HOME_BUTTON": "Button(this@MainActivity).apply {" + between(
        between(home, "which service is loaded.", "\n        lifecycleScope"),
        "Button(this@MainActivity).apply {", "\n                    },\n                    FrameLayout") + "\n}",
    "LABEL": between(home, "private fun labelStatusButton() {", "\n    }"),
    "HOME_RESUME": between(home, "override fun onResume() {", "\n    }"),
    "RESOURCES": resources,
}

fixture = r'''
object R { object string {
RESOURCES
} }
object Build {
    object VERSION { var SDK_INT = 32 }
    object VERSION_CODES { const val TIRAMISU = 33 }
}
object Settings {
    const val ACTION_ACCESSIBILITY_SETTINGS = "accessibility"
    const val ACTION_APPLICATION_DETAILS_SETTINGS = "app-details"
}
object Uri { fun fromParts(a: String, b: String, c: String?) = "$a:$b" }
class Intent(val action: String, val data: String? = null) {
    constructor(context: Any, target: Class<*>) : this(target.simpleName)
}
val started = mutableListOf<Intent>()
object World {
    var on = false
    val apps = mutableSetOf("com.instagram.android", "com.google.android.youtube")
}
object AccessibilityStatus { fun isForegroundMonitorEnabled(context: Any) = World.on }
class ShieldSettings {
    fun isShielded(pkg: String) = pkg in World.apps
    fun shieldedPackages(): Set<String> = World.apps.toSet()
    fun setShielded(next: Set<String>) { World.apps.clear(); World.apps.addAll(next) }
}
open class View {
    companion object { const val GONE = 8; const val VISIBLE = 0 }
    var visibility = 0
}
open class TextView(context: Any) : View() {
    @set:JvmName("assignText") var text = ""
    var textSize = 0f
    var click: ((View) -> Unit)? = null
    fun setTextColor(color: Int) {}
    fun setPadding(a: Int, b: Int, c: Int, d: Int) {}
    fun setOnClickListener(f: (View) -> Unit) { click = f }
}
class Button(context: Any) : TextView(context) {
    fun setText(value: String) { text = value }
}
class CompoundButton
class Switch(context: Any) {
    var isChecked = false
    var changed: ((CompoundButton, Boolean) -> Unit)? = null
    fun setOnCheckedChangeListener(f: (CompoundButton, Boolean) -> Unit) { changed = f }
    fun tap() { isChecked = !isChecked; changed!!(CompoundButton(), isChecked) }
}
class Root { val views = mutableListOf<View>(); fun addView(v: View) { views += v } }
open class Activity {
    open fun onResume() {}
    val packageName = "app.noscroll"
    fun startActivity(intent: Intent) { started += intent }
    fun getString(value: String, vararg args: String) = value.format(*args)
}
class StatusActivity : Activity() {
    val root = Root()
    val settings = ShieldSettings()
    lateinit var bannerText: TextView
    lateinit var bannerDetail: TextView
    lateinit var openSettingsButton: Button
    lateinit var restrictedDetail: TextView
    lateinit var appInfoButton: Button
    var deletePending = false
    fun afterSignOut() {}
    fun refreshPublik() {}
    fun create() {
CONSTRUCTION
    }
    fun refresh() {
REFRESH
    }
    override fun onResume() {
STATUS_RESUME
    }
    fun serviceSwitch(pkg: String) = Switch(this).apply {
SWITCH
    }
}
class MainActivity : Activity() {
    var statusButton: Button? = null
    fun button(): Button =
HOME_BUTTON
    fun labelStatusButton() {
LABEL
    }
    override fun onResume() {
STATUS_HOME_RESUME
    }
}

var checks = 0
fun expect(ok: Boolean, what: () -> String) { check(ok) { what() }; checks++ }
val pkgs = listOf("com.instagram.android", "com.google.android.youtube")
fun sentence() = if (!World.on) "The Instagram and YouTube apps are not blocked yet."
    else when (pkgs.map { it in World.apps }) {
        listOf(false, false) -> "The Instagram and YouTube apps are not blocked: both switches below are off."
        listOf(true, false) -> "The Instagram app is set aside when you open it."
        listOf(false, true) -> "The YouTube app is set aside when you open it."
        else -> "The Instagram and YouTube apps are set aside when you open them."
    }

for (sdk in listOf(26, 32, 33, 34, 35)) {
    Build.VERSION.SDK_INT = sdk
    World.on = false
    World.apps.clear(); World.apps.addAll(pkgs)
    val screen = StatusActivity()
    screen.create()
    val switches = pkgs.map { screen.serviceSwitch(it) }
    val main = MainActivity()
    val homeButton = main.button()
    expect(homeButton.text == "Block the apps") { "sdk=$sdk first label: ${homeButton.text}" }
    fun verify(step: String) = with(screen) {
        val at = "sdk=$sdk on=${World.on} apps=${World.apps} $step"
        for (v in listOf(bannerText, bannerDetail, openSettingsButton, restrictedDetail, appInfoButton))
            expect(v in root.views) { "$at: view not on screen" }
        expect(bannerText.visibility == View.VISIBLE && bannerText.text == sentence()) { "$at: ${bannerText.text}" }
        for (v in listOf(bannerDetail, openSettingsButton))
            expect(v.visibility == if (World.on) View.GONE else View.VISIBLE) { "$at: step 1" }
        for (v in listOf(restrictedDetail, appInfoButton))
            expect(v.visibility == if (!World.on && sdk >= 33) View.VISIBLE else View.GONE) { "$at: step 2" }
        expect("Open Accessibility Settings" in bannerDetail.text) { "$at: ${bannerDetail.text}" }
        expect("Allow restricted settings" in restrictedDetail.text) { "$at: ${restrictedDetail.text}" }
        expect(openSettingsButton.text == "Open Accessibility Settings") { "$at: ${openSettingsButton.text}" }
        expect(appInfoButton.text == "Open App info") { "$at: ${appInfoButton.text}" }
    }
    // Off, then on, then off again on the same screen, with every switch state reached by tapping.
    for (on in listOf(false, true, false)) {
        World.on = on
        screen.onResume()
        main.onResume()
        verify("after resume")
        expect(homeButton.text == if (on) "Status" else "Block the apps") { "sdk=$sdk on=$on home: ${homeButton.text}" }
        for (i in listOf(0, 1, 0, 1)) {
            switches[i].tap()
            verify("after switch $i")
        }
    }
    started.clear()
    screen.openSettingsButton.click!!(screen.openSettingsButton)
    screen.appInfoButton.click!!(screen.appInfoButton)
    homeButton.click!!(homeButton)
    expect(started.map { it.action } == listOf("accessibility", "app-details", "StatusActivity")) { "intents ${started.map { it.action }}" }
    expect(started[1].data == "package:app.noscroll") { "app info for ${started[1].data}" }
}
println("$checks status checks passed")
'''
fixture = fixture.replace("STATUS_HOME_RESUME", "HOME_RESUME")
for name, body in parts.items():
    fixture = fixture.replace("\n" + name + "\n", "\n" + body + "\n")
with tempfile.TemporaryDirectory() as folder:
    script = Path(folder) / "Status.kts"
    script.write_text(fixture)
    subprocess.run([os.environ.get("KOTLINC", "kotlinc"), "-script", str(script)], check=True)
