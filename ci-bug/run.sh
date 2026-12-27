#!/bin/bash
# run.sh build | run.sh test <device type name> <iOS-26> <ways>. Pictures and logs: out/.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"; cd "$root"; out="$root/out"; mkdir -p "$out"
app() { # folder name hooks sdk
  xcodebuild -project "$1/ios/NoScroll.xcodeproj" -target NoScroll -configuration Release -sdk "$4" -arch arm64 ONLY_ACTIVE_ARCH=NO \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" PUBLIK_GATE_MODE=required PUBLIK_TEST_HOOKS="$3" \
    SYMROOT="$root/b/$2" OBJROOT="$root/b/$2/obj" build >"$out/build-$2.log" 2>&1 || { grep -E 'error: ' "$out/build-$2.log" | sort -u | head -30; exit 1; }
}
if [ "$1" = build ]; then
  xcodebuild -version
  app . phone NO iphoneos # the real release code: no hooks, no log lines
  A=b/phone/Release-iphoneos/NoScroll.app
  for f in "$A/NoScroll" "$A/PlugIns/NoScrollWidget.appex/NoScrollWidget"; do echo "LINK $f"; otool -L "$f" | grep -E "SwiftUI" || true; if otool -L "$f" | grep SwiftUICore; then echo "SWIFTUICORE LINE in $f"; exit 1; fi; done
  strings -a "$A/NoScroll" | grep -E "api/report|PUBLIK_REPORT_URL" | sed 's/^/STRING /' || true
  /usr/libexec/PlistBuddy -c "Print :UIApplicationShortcutItems" -c "Print :CFBundleShortVersionString" -c "Print :CFBundleVersion" "$A/Info.plist"
  python3 ci-bug/log.py; app . new YES iphonesimulator
  for k in new; do otool -L "b/$k/Release-iphonesimulator/NoScroll.app/NoScroll" | grep SwiftUI | sed "s/^/$k /"; tar -C "b/$k/Release-iphonesimulator" -cf "$k.tar" NoScroll.app; done
  exit
fi
type="$2"; ios="$3"; tag="${ios}-$(echo "$type" | tr -c 'A-Za-z0-9\n' '-' | tr -s -)"
for k in new before; do if [ -f "$k.tar" ]; then mkdir -p "b/$k"; tar -C "b/$k" -xf "$k.tar"; fi; done
grep -q "publikhq.com" /etc/hosts || echo "127.0.0.1 publikhq.com www.publikhq.com" | sudo tee -a /etc/hosts >/dev/null # never the real publik
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
r=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print([x["identifier"] for x in json.load(sys.stdin)["runtimes"] if sys.argv[1] in x["identifier"] and x["isAvailable"]][-1])' "$ios")
phone=$(xcrun simctl create "bug $tag" "$type" "$r"); echo "PHONE $type $r $phone"
xcrun simctl boot "$phone"; xcrun simctl bootstatus "$phone" -b >/dev/null
for v in PUBLIK_API_BASE_URL=http://127.0.0.1:8787/api/v1 PUBLIK_APP_TOKEN=pat_ci_fake DO_NOT_TRACK=1 PUBLIK_REPORT_URL=http://127.0.0.1:8791/api/report; do xcrun simctl spawn "$phone" launchctl setenv "${v%%=*}" "${v#*=}"; done
(cd ci-bug && xcodegen generate -q)
[ -d b/test ] || xcodebuild build-for-testing -project ci-bug/Bug.xcodeproj -scheme BugTests -destination "id=$phone" -derivedDataPath b/test >"$out/build-test.log" 2>&1 || { grep -E "error:" "$out/build-test.log" | head; exit 1; }
xcrun simctl addmedia "$phone" docs/img/hero.jpg ci-bug/tall.png || true
bad=0; pids=""
servers() { [ -z "$pids" ] || { kill $pids 2>/dev/null || true; wait $pids 2>/dev/null || true; }; mkdir -p "$out/$tag-$way"; python3 .github/scripts/fake-publik.py 8787 >"$out/$tag-$way/fake.log" 2>&1 & pids=$!; node ci-bug/server.mjs "$out/$tag-$way" >"$out/$tag-$way/server.log" 2>&1 & pids="$pids $!"; sleep 3; curl -s -m 60 -F appSlug=warm-up http://127.0.0.1:8791/api/report || true; echo; }
run() { # tests...
  local only=() n; for n in "$@"; do only+=("-only-testing:BugTests/BugTest/$n"); done
  local s; s="$(date '+%Y-%m-%d %H:%M:%S')"
  TEST_RUNNER_WAY=$way TEST_RUNNER_SHOTS_DIR="$out/$tag-$way" xcodebuild test-without-building -project ci-bug/Bug.xcodeproj -scheme BugTests -destination "id=$phone" -derivedDataPath b/test -parallel-testing-enabled NO "${only[@]}" >>"$out/$tag-$way/test.log" 2>&1 || bad=1
  grep -hE "^BUG|error: -\[" "$out/$tag-$way/test.log" | cut -c1-420 | tail -n +"$((${seen:-0} + 1))" || true; seen=$(grep -hcE "^BUG|error: -\[" "$out/$tag-$way/test.log" || true)
  xcrun simctl spawn "$phone" log show --start "$s" --predicate 'process == "NoScroll" AND eventMessage CONTAINS "BUGLOG"' --style compact 2>/dev/null | grep BUGLOG | sed -E 's/^([0-9-]+ [0-9:.]+).*BUGLOG/\1 BUGLOG/' | cut -c1-700 | tee -a "$out/$tag-$way/app.log" || true
}
for way in $4; do
  seen=0; xcrun simctl uninstall "$phone" app.noscroll || true; servers; echo "=== $tag $way"
  case $way in
    fresh) xcrun simctl install "$phone" b/new/NoScroll.app; run test1IconBeforeTheFirstStart test2Walk test3Report test4IconOpenApp test5IconClosedApp test6IconAfterSwipe ;;
    icon) xcrun simctl install "$phone" b/new/NoScroll.app; run test1IconBeforeTheFirstStart test3Report test4IconOpenApp test5IconClosedApp ;;
    kept) xcrun simctl install "$phone" b/new/NoScroll.app; run testKc_linkWhileThePageIsOpen; run testKa_start; pkill -9 -x NoScroll; sleep 2; run testKb_icon
      xcrun simctl uninstall "$phone" app.noscroll; xcrun simctl install "$phone" b/old/NoScroll.app; run testUa_old; pkill -9 -x NoScroll; sleep 1; xcrun simctl install "$phone" b/new/NoScroll.app; run testKb_icon ;;
    report) xcrun simctl install "$phone" b/new/NoScroll.app; run test3Report ;;
    keys) xcrun simctl install "$phone" b/new/NoScroll.app; run testKeys ;;
    before) xcrun simctl install "$phone" b/before/NoScroll.app; was=$bad; run testKeys; bad=$was ;; # the app before the repair: WRONG lines are the repeat of the fault
    touch) xcrun simctl install "$phone" b/new/NoScroll.app; run testTouch ;;
    walk) xcrun simctl install "$phone" b/new/NoScroll.app; run test2Walk test3Report ;;
    update) for t in testUb_iconIsTheFirstStart testUc_normalStartThenIcon; do
        xcrun simctl uninstall "$phone" app.noscroll || true; xcrun simctl install "$phone" b/old/NoScroll.app; run testUa_old
        xcrun simctl install "$phone" b/new/NoScroll.app; run $t; done ;;
  esac
done
kill $pids 2>/dev/null || true
cp ~/Library/Logs/DiagnosticReports/NoScroll-*.ips "$out/" 2>/dev/null && { echo CRASHED; bad=1; } || true
xcrun simctl shutdown "$phone"; exit $bad
