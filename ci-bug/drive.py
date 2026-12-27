"""Drives the test APK on a runner: python3 drive.py APK OUT. Pictures and a log go to OUT."""
import subprocess as sp, sys, re, time, html, urllib.request, os
APK, OUT = sys.argv[1:3]; os.makedirs(OUT, exist_ok=True)
def sh(*a, raw=False):
    r = sp.run(["adb", "shell", *a], capture_output=True, timeout=90); return r.stdout if raw else r.stdout.decode(errors="replace")
def nodes():
    for _ in range(4):
        sh("uiautomator dump /sdcard/w.xml"); x = sh("cat /sdcard/w.xml"); out = []
        for m in re.finditer(r"<node [^>]*>", x):
            g = lambda k: html.unescape((re.search(r'\b' + k + r'="([^"]*)"', m[0]) or [0, ""])[1])
            out.append((g("text"), g("content-desc"), [int(v) for v in re.findall(r"\d+", g("bounds"))]))
        if out: return out
        time.sleep(2)
    return []
def find(t):
    return next(((a, d, b) for a, d, b in nodes() if t.lower() in (a + "|" + d).lower()), None)
def tap(t):
    n = find(t)
    if not n: print("NOT FOUND", t, [(a or d)[:30] for a, d, _ in nodes() if a or d]); return False
    b = n[2]; sh(f"input tap {(b[0]+b[2])//2} {(b[1]+b[3])//2}"); time.sleep(2); return True
def shot(n):
    open(f"{OUT}/{n}.png", "wb").write(sp.run(["adb", "exec-out", "screencap", "-p"], capture_output=True).stdout); print("shot", n, flush=True)
def show(t): n = find(t); print("  see", repr(t), "->", n and (n[0][:90] or n[1], n[2]), flush=True); return n
def ctl(q): print(urllib.request.urlopen("http://127.0.0.1:8787/ctl?" + q).read().decode(), flush=True)
def stack(): print("  open:", re.findall(r"Hist #?\s*\d+: ActivityRecord\{\S+ \S+ (app\.noscroll/\S+)", sh("dumpsys activity activities")))
def launch(): sh("monkey -p app.noscroll -c android.intent.category.LAUNCHER 1"); time.sleep(9)

print("API", sh("getprop ro.build.version.sdk").strip(), sh("wm size").strip(), sh("wm density").strip())
for k in ("window_animation_scale", "transition_animation_scale", "animator_duration_scale"): sh(f"settings put global {k} 0")
print(sp.run(["adb", "install", "-r", APK], capture_output=True, text=True).stdout.strip())
ctl("claimed=0"); launch(); shot("1-signin"); show("Report a Bug"); stack()
tap("Report a Bug"); shot("2-report"); show("Send Report"); show("Also sent")
tap("What did you do"); time.sleep(2); sh("input text The%sfeed%scame%sback%safter%sa%smessage"); time.sleep(2); shot("3-keyboard"); show("Send Report")
print("  keyboard", re.findall(r"mInputShown=\w+", sh("dumpsys input_method"))[:1])
sh("settings put system accelerometer_rotation 0"); sh("settings put system user_rotation 1"); time.sleep(4); shot("4-turned"); show("The feed came")
sh("settings put system user_rotation 0"); time.sleep(4); show("The feed came")
if "mInputShown=true" in sh("dumpsys input_method"): sh("input keyevent 4"); time.sleep(1)
ctl("mode=limit"); tap("Send Report"); time.sleep(2); shot("5-failure"); show("Too many"); show("The feed came")
sh("input keyevent 4"); time.sleep(2); show("Sign in with publik"); stack()
tap("Report a Bug"); show("The feed came")
ctl("mode=ok"); tap("Send Report"); time.sleep(3); shot("6-sent"); show("Report sent"); tap("Done"); stack()
# the menu of the app's icon, from the list of all apps
sh("am force-stop app.noscroll"); sh("input keyevent 3"); time.sleep(3)
w, h = [int(v) for v in re.findall(r"(\d+)x(\d+)", sh("wm size"))[-1]]
sh(f"input swipe {w//2} {int(h*.8)} {w//2} {int(h*.2)} 300"); time.sleep(3)
n = find("NoScroll")
for _ in range(4):
    if n: break
    sh(f"input swipe {w//2} {int(h*.75)} {w//2} {int(h*.35)} 300"); time.sleep(2); n = find("NoScroll")
if n:
    b = n[2]; x, y = (b[0]+b[2])//2, (b[1]+b[3])//2; sh(f"input swipe {x} {y} {x} {y} 1500"); time.sleep(2); shot("7-iconmenu"); show("Report a Bug")
    tap("Report a Bug"); time.sleep(2); shot("8-from-icon"); show("What went wrong"); stack()
else: print("NOT FOUND the icon"); shot("7-noicon")
for e in ("false", "true"):
    sh("am start -n app.noscroll/.AttachTest --ez edge " + e); time.sleep(3); shot("9-attach-edge-" + e); show("Report a Bug"); sh("input keyevent 4"); time.sleep(1)
sh("am force-stop app.noscroll"); ctl("claimed=1"); launch(); time.sleep(12); shot("10-main"); show("Switch to"); show("Report a Bug"); show("Block the apps")
tap("Switch to"); time.sleep(12); shot("11-youtube"); show("Switch to"); show("Report a Bug")
tap("Block the apps"); time.sleep(2); shot("12-status"); show("What is blocked"); show("Report a Bug"); tap("Report a Bug"); show("Pages:"); sh("input keyevent 4"); time.sleep(2); show("What is blocked")
print("== keyboard only"); ctl("mode=ok"); tap("Report a Bug")
def focus():
    sh("uiautomator dump /sdcard/w.xml")
    for m in re.finditer(r"<node [^>]*>", sh("cat /sdcard/w.xml")):
        if 'focused="true"' in m[0]: return re.search(r' text="([^"]*)"', m[0])[1][:40] + "|" + re.search(r'content-desc="([^"]*)"', m[0])[1]
way = []
for i in range(9):
    sh("input keyevent 61"); time.sleep(.6); f = focus(); way.append(f)
    if f and "did you do" in f: sh("input text Only%swith%sa%skeyboard")
    if f and f.startswith("Send Report"): shot("13-keyboard-only"); sh("input keyevent 66"); time.sleep(3); show("Report sent"); break
print("  TAB goes to:", way)
print("crashes:", len(re.findall("FATAL EXCEPTION", sh("logcat -d -b crash"))))
