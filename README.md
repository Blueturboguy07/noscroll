# NoScroll

![NoScroll — the home screen, the setup screen, and Instagram with no Reels tab](docs/img/hero.jpg)

**Use Instagram and YouTube without short-form video.** Free, open source, no paywall, no ads,
no analytics.

NoScroll removes Reels, Shorts, Explore and algorithmically suggested content — and keeps the
parts you actually opened the app for: messages, the people you follow, and posting. When a
friend sends you a reel you can watch *that* video. You just can't scroll to the next one. If you
turn "Block Reels" off, the Reels tab plays one Reel and stays on it, until you also turn "One video
at a time" off.

**A post keeps its links.** A link to a Reel, a music label or a place name is not cut out of a post,
and a post does not disappear because of what it links to. Opening such a link meets the same rules as
typing its address: with Block Reels on, `/reels/` sends you back home, and a single Reel plays on its
own, with no scrolling to the next one. A switch that is about something inside posts does act there:
"Block the video feed" on Reddit takes the video players, and the media links, out of posts.
"Hide sponsored posts" (off unless you turn it on) is the exception to the first sentence: it knows
some ads by their tracking link.

Eight services: **Instagram** and **YouTube** are probe-verified against the live sites;
**X, TikTok, Facebook, LinkedIn, Snapchat** and **Reddit** ship as beta and are labelled so in
the app. The iOS App Store build (`APP_STORE_BUILD` in `ios/Config/App.xcconfig`) ships only Instagram,
YouTube, TikTok, Facebook and LinkedIn, with no BETA label; for TikTok, Facebook and LinkedIn it shows only
the blocks that work by address. It leaves out X, Reddit and Snapchat (on a phone, Snapchat's web site only
says to use a computer).

> Status: **pre-release.** The engine, rule bundles, both native shells and the shield layers are
> written and tested, and both the iPhone and Android apps build and run. Not yet submitted to either store —
> see [What's not done](#whats-not-done).

---

## How it works

Two layers. The second is the one that matters.

**1. The wrapper.** NoScroll loads the platforms' own mobile websites in an embedded browser and
injects a small engine that hides or removes the endless surfaces. Your session cookies stay on
your device.

**2. The shield.** A wrapper on its own enforces nothing — you'd just open Safari. So NoScroll also
shields the real Instagram and YouTube apps at the OS level (iOS Screen Time / FamilyControls,
Android AccessibilityService), which makes the stripped version the way in rather than a
suggestion.

```
engine/    TypeScript → one IIFE. The entire blocking implementation.
rules/     Signed JSON rule bundles. Data, not code — updatable without an app release.
ios/       Swift. WKWebView shell + FamilyControls + three Screen Time extensions
           + a WidgetKit extension (home-screen shortcuts via noscroll://open/<service>).
android/   Kotlin. WebView shell + AccessibilityService.
probe/     Playwright smoke tests, run every 6h against live Instagram and YouTube.
tools/     Bundle signing, cross-language canonicalisation check, engine sync.
```

The engine is byte-identical on both platforms. Everything platform-specific stays in the shells.

### The app

**iOS.** First run is one screen, and its first button opens the home screen. A second button,
"See what scrolling costs you", shows the story: how much you scroll → how old you are →
**your life in weeks**, with every band and the percentage derived from your two answers (at 18,
scrolling 4.8h of a 5h daily surplus, that is 96% of your remaining free time).

Blocking works inside NoScroll only. It does not block the Instagram or YouTube apps: the home screen
says so and offers two ways to close that gap (delete the app, or set a time limit for it in Screen
Time). The app is built for iPhone; an iPad can install it and runs it in an iPhone-sized window.

Home is one service at a time, with today's usage, that service's switches, and a five-tab shell —
Sleep, everything-blocked, Home, Shield, You. A WidgetKit extension puts the same services on your
home screen, opening through NoScroll via `noscroll://open/<service>`.

**Android does not have this UI yet.** There is no onboarding narrative, no five-tab shell, and no
widget. What exists: the wrapper (Instagram and YouTube, with a button to switch between them) and
the shield, plus a Status screen showing whether the accessibility permission is granted and which
apps are shielded — reachable from a button in the wrapper, not a settings tab. Fresh installs
shield Instagram and YouTube by default the same as iOS does. Building Android up to the same
onboarding/shell UI iOS has is open work, not a bug — see the install guide, which should say so at
the point a user would otherwise expect to see it.

### Rules are data

Hardcoded CSS selectors break whenever a site changes its markup, and the feed leaks until the
next app update. NoScroll ships selectors as an **ed25519-signed JSON bundle** fetched at
runtime with a three-tier fallback — remote → cached → baked into the binary — so a cold first
launch with no network still blocks, and an upstream redesign is fixed in minutes instead of an
App Store review cycle.

Every rule declares `expectMin`. The engine counts what it actually matched and reports anomalies,
so a rotted selector raises an alert before a user notices.

**Rules are open to pull requests.** If Instagram changes something and NoScroll starts leaking,
you can fix it yourself — see [docs/RULES.md](docs/RULES.md).

---

## Build

Use pnpm 9, or 10.5 or newer. pnpm 10 and 11 block dependency build scripts by
default; `engine/pnpm-workspace.yaml` pre-approves the one dependency that needs
one (esbuild, whose postinstall links its native binary). pnpm 10.4 and older
read that approval from a different place and will still print
`[ERR_PNPM_IGNORED_BUILDS]` — upgrade pnpm rather than working around it.

```bash
# Engine — 42 tests, no device needed
cd engine && pnpm install && pnpm test && pnpm build

# Sync the built engine + rules into both app targets
./tools/sync-engine.sh          # macOS / Linux / Git Bash
npm run sync-engine             # any OS, incl. Windows PowerShell / cmd.exe — no bash needed
# or directly:
node tools/sync-engine.mjs      # same script npm run sync-engine calls
tools/sync-engine.ps1           # native PowerShell equivalent (Windows)

# iOS — pure logic tests on the host, then the app itself
cd ios/NoScrollCore && swift test
open ios/NoScroll.xcodeproj      # pick your Apple ID under Signing, then Run

# Android — unit tests + a real APK
cd android && ./gradlew :app:testDebugUnitTest :app:assembleDebug

# Live probes against real Instagram and YouTube
cd probe && pnpm install && pnpm exec playwright install chromium && pnpm probe
```

Rule bundles are signed with ed25519. The public key is committed
(`keys/rules-signing.pub.pem`, `keys/rules-signing.pub.raw`, and the same 32
bytes in `ios/NoScroll/Resources/rules-signing.pub.raw`). The private key is
only in the repo secret `RULES_SIGNING_KEY`. Change a bundle in `rules/`, push,
and the `Sign rule bundles` workflow signs every bundle, copies them into the
iOS and Android resources and commits the result. Remote bundles served from
`rules.noscroll.app` must be signed with the same key.

```bash
node tools/sign-bundle.mjs verify rules/*.json   # checks against the committed public key
swift tools/verify-canonical.swift               # Node and Swift must agree byte for byte
```

---

## Nothing is forced on

Every block is a switch you own. The core ones — Reels, Shorts, Explore,
suggested posts — arrive switched **on**, so a fresh install works with no
setup, and first-run onboarding shows you every switch once so nothing is a
surprise later. But you can turn any of them off, at any time, in Settings.

The product has an opinion. It doesn't take the choice away.

## The one rule that is not negotiable

```
The engine MUST NOT hide, remove, restyle, or observe any node on an auth surface.
```

Hard-coded in [`engine/src/authguard.ts`](engine/src/authguard.ts), not overridable by any rule
bundle, and enforced by a CI test that fails the build.

A page that is a sign-in page only because it has a password field (Facebook serves its login form at
"/") is watched for one thing, the field going away, so that blocking starts after sign-in. Nothing on
it is hidden, removed, restyled or read.

Two reasons. A hiding rule that swallows Instagram's own security interstitial bricks login with
no visible error. And Apple 5.1.1(vi) treats credential harvesting as *developer-program removal*
— refusing to look at a login page at all is what keeps NoScroll provably clear of it.

Verified against the real login page by the live probe, not just in a test DOM.

---

## Privacy

Two tiers, stated precisely, because vagueness here is what makes people call a wrapper a phishing
app:

1. **Platform session cookies never leave your device.** There is no backend, no proxy, and no
   server-side cache of anything you look at. The repo is public, so this is auditable rather than
   a promise.
2. **Rule-health telemetry is opt-in and anonymous.** It reports `{ruleId, expected, actual,
   bundleVersion}` — never a URL, never page content. See
   [`engine/src/bridge.ts`](engine/src/bridge.ts).
3. **Sign in with publik.** The app uses Sign in with publik (`PUBLIK_GATE_MODE`: `required` opens
   the app with it, `optional` puts it in Settings), and after sign-in counts its users with two
   events (`app_opened`, `active_session`) — never a URL, never page content. See
   [docs/PRIVACY.md](docs/PRIVACY.md#tier-3--sign-in-with-publik-and-usage-counting).

No analytics SDK. No ad pixel. No crash reporter carrying identifiers. No tracking on the website
or the legal pages.

Full detail: [docs/PRIVACY.md](docs/PRIVACY.md).

---

## What's not done

Honestly, because a feature list that overpromises is the thing this project is reacting to:

- **Not submitted to either store.** The iOS `com.apple.developer.family-controls` entitlement is
  gated by Apple, takes days-to-weeks, and can be denied — see [docs/ENTITLEMENT.md](docs/ENTITLEMENT.md).
  It has to be granted before the shield layer can run on a device.
- **The three Screen Time extensions are not yet targets in the Xcode project.** The app target
  builds and runs today; the shield extensions are written and typecheck against the iOS SDK, but
  adding them as targets is blocked on the entitlement above, since they cannot run without it.
- **Android rule-bundle signature verification is not implemented.** iOS verifies; Android
  currently reads bundles from assets/cache without checking the signature. Do not ship without it.
- **Android has no onboarding, five-tab shell, or widget.** See "The app" above. It has the
  wrapper, a two-service switch, shielding on by default, and a Status screen — not the iOS
  experience. Building it out is open work.
- **No notifications.** WKWebView cannot receive web push, and shielding an app suppresses that
  app's own notifications too. This is a scoped-out non-goal, not a bug.
- **Screen Time is off by default even on a device.** The Family Controls entitlement is opt-in
  (`NOSCROLL_ENTITLEMENTS`) because wiring it unconditionally breaks signing for any account
  without Apple's approval. Without it, "Grant access" explains why rather than failing with
  Apple's `Couldn't communicate with a helper application`.
- **Screen Time does not work in the iOS Simulator at all.** The frameworks are non-functional
  there, so the permission prompt can never appear; the app says so rather than failing quietly.
  Testing that flow needs a real device *and* the entitlement below.
- **Six of the eight services are beta.** Instagram and YouTube are probe-verified against the
  live sites; X, TikTok, Facebook, LinkedIn, Snapchat and Reddit have researched rules that no
  probe has confirmed yet. The app labels them BETA rather than listing eight logos as if they
  were equal.
- **Per-app usage and the app picker need the entitlement.** Usage reads "—" instead of a number
  until a DeviceActivityReport extension can run.
- **Posting Reels, stories, DM media, calls** — not available on the mobile web, so not available
  here. Post Mode temporarily lifts the shield so you can post in the real app.
- **The logged-in probe is skipped** unless you supply `PROBE_IG_STATE`. Use a dedicated probe
  account, never a personal one.

---

## Licence

AGPL-3.0-or-later. See [LICENCE](LICENSE).

Rule bundles seeded from MIT-licensed filter lists — `gijsdev/ublock-hide-yt-shorts` and
`BevizLaszlo/UBlock-Filters-for-Social-Media` — with provenance recorded per rule.

NoScroll is not affiliated with, endorsed by, or connected to Meta, Instagram, Google or YouTube.
