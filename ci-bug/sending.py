"""python3 sending.py APK OUT NAME: what a person can change while the report is sent."""
import sys
APK, OUT, NAME = sys.argv[1:4]; sys.argv = [sys.argv[0], APK, OUT]
exec(open("ci-bug/drive.py").read().split('print("API"')[0])
def state(when):
    sh("uiautomator dump /sdcard/w.xml")
    for m in re.finditer(r"<node [^>]*>", sh("cat /sdcard/w.xml")):
        g = lambda k: (re.search(r'\b' + k + r'="([^"]*)"', m[0]) or [0, ""])[1]
        if "EditText" in g("class") or g("content-desc") == "Add Screenshot" or g("text").startswith("Send"):
            print(f"  {NAME} {when}: {g('content-desc') or g('text')!r} enabled={g('enabled')}", flush=True)
sh("am force-stop app.noscroll"); sh("pm uninstall app.noscroll")
print(sp.run(["adb", "install", APK], capture_output=True, text=True).stdout.strip())
ctl("claimed=0&mode=slow"); launch(); tap("Report a Bug"); tap("What did you do"); sh("input text Before%ssend%stext")
if "mInputShown=true" in sh("dumpsys input_method"): sh("input keyevent 4"); time.sleep(1)
state("before"); tap("Send Report"); state("sending"); shot(NAME + "-sending")
tap("Before send"); sh("input text LOSTWORDS"); time.sleep(1); print(" ", NAME, "typed while sending is in the field:", bool(find("LOSTWORDS")))
tap("Add Screenshot"); stack(); shot(NAME + "-after-add")
