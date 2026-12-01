// Production sign-in proof for publik NoScroll on iOS (a Simulator on a macOS runner; .github/workflows/prod-signin-proof.yml).
// The app is built with the App Store build's settings (Release, gate required, App Store build, the real publik app
// token, https://publikhq.com) plus the test hooks (PUBLIK_TEST_HOOKS). The proof drives the app's real gate and its
// real sign-in view against PRODUCTION publik:
//   1. the gate shows "Sign in with publik"; the PUBLIK_TEST_PRESS hook presses that button (the button's own action);
//   2. the app shows https://publikhq.com/embed/claim/<code> in its own web view (PublikSignInController);
//   3. through the PUBLIK_PROOF hook (PublikGateView.swift) this script runs small scripts in that web view: it types the
//      email, presses "Email me a code", prints CODE_REQUESTED <time>, reads the code from the proof channel, types it and
//      presses "Sign in";
//   4. the page links the device and moves to /embed/done; the view closes; the app reads GET /wallet and passes its
//      gate; its first screen (onboarding) prints its layout line (the PUBLIK_LAYOUT_PROBE hook) and the app exits.
// Checks print as OK/FAIL lines; any FAIL exits 1. It never prints the email, the code, a key or the claim code.
// Dry run (PROOF_EMAIL empty): it types the fake address proof-dry-run@example.invalid and prints
// "DRY_RUN_STOP before requesting a code" BEFORE it presses "Email me a code": no email is sent.
// The code channel (as in the desktop proof): repos/<repo>/contents/otp.enc?ref=proof-channel holds
// base64(iv 12 bytes | tag 16 bytes | ciphertext), AES-256-GCM, key = PROOF_KEY (hex, 32 bytes). A file that was there
// before the code was asked for is old and is not used.
//   usage: node prod-signin-proof.cjs <NoScroll.app>
//   env: PROOF_EMAIL, PROOF_KEY, GH_TOKEN, GITHUB_REPOSITORY, CODE_WAIT_MINUTES (8), CHANNEL_REF (proof-channel), SHOTS_DIR
'use strict';
const { spawn, spawnSync } = require('node:child_process');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const APP = process.argv[2];
const BUNDLE = 'app.noscroll';
const ORIGIN = 'https://publikhq.com';
const env = process.env;
const REPO = env.GITHUB_REPOSITORY || 'Blueturboguy07/noscroll';
const CHANNEL_REF = env.CHANNEL_REF || 'proof-channel';
const WAIT_MIN = Math.max(1, Math.min(60, Number(env.CODE_WAIT_MINUTES) || 8));
const SHOTS = env.SHOTS_DIR || '';
const REAL_EMAIL = (env.PROOF_EMAIL || '').trim();
const DRY = REAL_EMAIL === '';
const EMAIL = DRY ? 'proof-dry-run@example.invalid' : REAL_EMAIL;
const PROOF_KEY = (env.PROOF_KEY || '').trim();

// ---------- output: never a secret ----------
const secrets = new Set();
function mask(value) {
  if (!value || secrets.has(value)) return;
  secrets.add(value);
  console.log(`::add-mask::${value}`);
}
if (!DRY) mask(REAL_EMAIL);
if (PROOF_KEY) mask(PROOF_KEY);
function scrub(text) {
  let t = String(text ?? '');
  for (const s of secrets) t = t.split(s).join('***');
  return t
    .replace(/[^\s@"'<>()]+@[^\s@"'<>()]+/g, '<email>')
    .replace(/\b(pk|pat)_[A-Za-z0-9_-]+/g, '$1_***')
    .replace(/\/embed\/claim\/(?!<code>)[A-Za-z0-9-]+/g, '/embed/claim/<code>');
}
let fails = 0;
function check(name, ok, detail = '') {
  console.log(`${ok ? 'OK  ' : 'FAIL'} ${name}${detail ? ` (${scrub(detail)})` : ''}`);
  if (!ok) fails++;
  return ok;
}
const info = (text) => console.log(`INFO ${scrub(text)}`);
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// Child processes get no secret (simctl passes only SIMCTL_CHILD_* to the app, but nothing else needs them either).
const childEnv = { ...env };
for (const k of ['PROOF_EMAIL', 'PROOF_KEY', 'GH_TOKEN', 'GITHUB_TOKEN', 'PUBLIK_APP_TOKEN']) delete childEnv[k];
const sh = (cmd, args, opts = {}) => spawnSync(cmd, args, { encoding: 'utf8', env: childEnv, maxBuffer: 64 * 1024 * 1024, ...opts });

// ---------- the Simulator ----------
let UDID = '';
function pickSimulator() {
  const devices = JSON.parse(sh('xcrun', ['simctl', 'list', 'devices', 'available', '-j']).stdout).devices;
  for (const runtime of Object.keys(devices).sort().reverse()) {
    if (!runtime.includes('.iOS-')) continue;
    const d = devices[runtime].find((x) => x.name.startsWith('iPhone'));
    if (d) return { udid: d.udid, name: d.name, runtime: runtime.replace(/^.*SimRuntime\./, '') };
  }
  throw new Error('no iPhone Simulator on this runner');
}
/** Running jobs of the Simulator's launchd (launchctl list: PID, status, label); only those with a PID. */
function runningJobs() {
  const r = sh('xcrun', ['simctl', 'spawn', UDID, 'launchctl', 'list']);
  if (r.status !== 0) return null;
  return r.stdout.split('\n').map((l) => l.trim().split(/\s+/)).filter((c) => /^\d+$/.test(c[0])).map((c) => c.slice(2).join(' '));
}
const SAFARI = /mobilesafari|SafariViewService/i;
const APP_JOB = /UIKitApplication:app\.noscroll\[/;
function screenshot(name) {
  if (!SHOTS) return;
  fs.mkdirSync(SHOTS, { recursive: true });
  const r = sh('xcrun', ['simctl', 'io', UDID, 'screenshot', '--type=png', path.join(SHOTS, name)]);
  info(`screenshot ${name}: ${r.status === 0 ? 'saved' : 'failed'}`);
}

// ---------- the app and its PUBLIK_PROOF hook ----------
const work = fs.mkdtempSync(path.join(os.tmpdir(), 'prod-signin-proof-'));
const CONSOLE = path.join(work, 'app-console.txt');
let launch = null;
let container = '';
function appContainer() {
  if (!container) {
    const r = sh('xcrun', ['simctl', 'get_app_container', UDID, BUNDLE, 'data']);
    if (r.status === 0 && r.stdout.trim()) container = r.stdout.trim();
  }
  return container;
}
const proofDir = () => (appContainer() ? path.join(appContainer(), 'tmp', 'publik-proof') : '');
/** The hook's events.log, without the time stamps. */
function events() {
  const d = proofDir();
  if (!d) return [];
  try {
    return fs.readFileSync(path.join(d, 'events.log'), 'utf8').split('\n').filter(Boolean).map((l) => l.replace(/^\S+ /, ''));
  } catch {
    return [];
  }
}
async function waitEvent(re, ms) {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(300)) {
    const e = events().find((x) => re.test(x));
    if (e) return e;
  }
  return null;
}
const consoleText = () => { try { return fs.readFileSync(CONSOLE, 'utf8'); } catch { return ''; } };
const layoutLine = () => (consoleText().match(/noscroll-layout: [^\r\n]*/) || [''])[0];

function stopApp() {
  if (launch) { try { launch.kill('SIGKILL'); } catch { /* gone */ } launch = null; }
  sh('xcrun', ['simctl', 'terminate', UDID, BUNDLE]);
}
/** A fresh install, launched with the hooks; waits for the gate's first screen. */
async function launchAndWaitForGate(ms) {
  stopApp();
  sh('xcrun', ['simctl', 'uninstall', UDID, BUNDLE]);
  const inst = sh('xcrun', ['simctl', 'install', UDID, APP]);
  if (inst.status !== 0) throw new Error(`simctl install failed: ${inst.stderr.slice(0, 300)}`);
  container = '';
  cmdN = 0; // a new install: the app counts its commands from 1 again
  fs.writeFileSync(CONSOLE, '');
  const launchEnv = {
    ...childEnv,
    SIMCTL_CHILD_PUBLIK_PROOF: '1', // the PUBLIK_PROOF hook: events and the commands below
    SIMCTL_CHILD_PUBLIK_TEST_PRESS: 'sign_in', // the gate presses "Sign in with publik" once (the button's own action)
    SIMCTL_CHILD_PUBLIK_LAYOUT_PROBE: '1', // the first screen after the gate prints its layout line, then the app exits
    SIMCTL_CHILD_DO_NOT_TRACK: '1', // a CI run is not a user: no usage counting
  };
  // `script` gives simctl a terminal, so the app's output reaches the file line by line (as in ios-gate-layout-test.sh).
  launch = spawn('script', ['-q', '-t', '0', CONSOLE, 'xcrun', 'simctl', 'launch', '--console-pty', UDID, BUNDLE], { env: launchEnv, stdio: 'ignore' });
  const started = Date.now();
  const gate = await waitEvent(/^gate-screen /, ms);
  info(gate ? `the gate's first screen after ${Math.round((Date.now() - started) / 1000)} s` : `no gate screen after ${Math.round(ms / 1000)} s`);
  return gate;
}

/** Runs `js` (the body of an async function that returns a JSON string) in the sign-in web view; the parsed answer. */
let cmdN = 0;
async function inPage(js, ms = 15000) {
  const d = proofDir();
  if (!d || !fs.existsSync(d)) return { error: 'no proof folder' };
  const n = ++cmdN;
  const tmp = path.join(d, `.cmd-${n}.tmp`);
  fs.writeFileSync(tmp, js);
  fs.renameSync(tmp, path.join(d, `cmd-${n}.js`)); // the app reads only cmd-<n>.js: it never sees half a file
  const res = path.join(d, `res-${n}.json`);
  for (const end = Date.now() + ms; Date.now() < end; await sleep(200)) {
    if (fs.existsSync(res)) {
      try { return JSON.parse(fs.readFileSync(res, 'utf8')); } catch { return { error: 'the answer is not JSON' }; }
    }
  }
  return { error: 'no answer (timeout)' };
}

// ---------- scripts that run in the page (they return booleans, the host and the path; never a value or the page text) ----------
function probePage() {
  const q = (s) => document.querySelector(s);
  const text = (document.body && document.body.innerText) || '';
  const status = Array.from(document.querySelectorAll('[role=alert],[role=status]')).map((e) => (e.innerText || '').trim()).filter(Boolean).join(' | ');
  return JSON.stringify({
    scheme: location.protocol,
    host: location.host,
    path: location.pathname.replace(/^\/embed\/claim\/[^/]+/, '/embed/claim/<code>'),
    top: window.top === window.self,
    safariUA: /Safari\//.test(navigator.userAgent),
    ready: document.readyState,
    email: !!q('#embed-email'),
    otp: !!q('#embed-otp'),
    submit: !!q('form button[type=submit]'),
    submitLabel: ((q('form button[type=submit]') || {}).innerText || '').trim().slice(0, 40),
    plan: !!q('[data-embed-paywall],[data-plan-price],[data-trial-banner],#publik-embed-card') || /\bplans?\b|\btrial\b/i.test(text),
    price: /\$\s*\d/.test(text),
    done: !!q('[data-embed-done]'),
    heading: ((q('h1') && q('h1').innerText) || '').trim().slice(0, 80),
    status: status.slice(0, 200),
  });
}
const PROBE = `return (${probePage.toString()})();`;

function setField(id, value) {
  const el = document.getElementById(id);
  if (!el) return JSON.stringify({ ok: false, why: 'no field' });
  el.focus();
  Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, value);
  el.dispatchEvent(new Event('input', { bubbles: true }));
  el.dispatchEvent(new Event('change', { bubbles: true }));
  return new Promise((resolve) => setTimeout(() => resolve(JSON.stringify({ ok: el.value === value, disabled: el.disabled })), 400));
}
const SET = (id, value) => `return await (${setField.toString()})(${JSON.stringify(id)}, ${JSON.stringify(value)});`;

function pressSubmit() {
  const b = document.querySelector('form button[type=submit]');
  if (!b) return JSON.stringify({ ok: false, why: 'no submit button' });
  if (b.disabled) return JSON.stringify({ ok: false, why: 'the submit button is disabled' });
  b.click();
  return JSON.stringify({ ok: true, label: (b.innerText || '').trim().slice(0, 40) });
}
const SUBMIT = `return (${pressSubmit.toString()})();`;

async function probeUntil(pred, ms) {
  let last = null;
  for (const end = Date.now() + ms; Date.now() < end; await sleep(500)) {
    const p = await inPage(PROBE, 8000);
    if (!p.error) { last = p; if (pred(p)) return { hit: true, p }; }
  }
  return { hit: false, p: last };
}
const pageSays = (p) => (p ? `host ${p.host}, path ${p.path}, heading "${p.heading}"${p.status ? `, status "${p.status}"` : ''}` : 'no answer from the page');

// ---------- the code channel ----------
function channelFile() {
  const r = spawnSync('gh', ['api', `repos/${REPO}/contents/otp.enc?ref=${CHANNEL_REF}`], { encoding: 'utf8', env: { ...childEnv, GH_TOKEN: env.GH_TOKEN || '' } });
  if (r.status !== 0) return { missing: /Not Found|404/.test(r.stderr || ''), error: !/Not Found|404/.test(r.stderr || '') };
  try {
    const j = JSON.parse(r.stdout);
    return { sha: j.sha, content: j.content || '' };
  } catch {
    return { error: true };
  }
}
function decrypt(content) {
  const key = Buffer.from(PROOF_KEY, 'hex');
  const raw = Buffer.from(Buffer.from(content.replace(/\s/g, ''), 'base64').toString('utf8').trim(), 'base64');
  const d = crypto.createDecipheriv('aes-256-gcm', key, raw.subarray(0, 12));
  d.setAuthTag(raw.subarray(12, 28));
  return Buffer.concat([d.update(raw.subarray(28)), d.final()]).toString('utf8').trim();
}
async function readCode(oldSha) {
  for (const end = Date.now() + WAIT_MIN * 60_000; Date.now() < end; await sleep(5000)) {
    const f = channelFile();
    if (!f.content || f.sha === oldSha) continue;
    try { return decrypt(f.content); } catch { /* not for this key yet */ }
  }
  return null;
}

// ---------- the wallet of this install ----------
async function walletState() {
  const file = path.join(appContainer(), 'Library', 'Application Support', 'publik', 'apps', 'noscroll.json');
  let key = '';
  try { key = JSON.parse(fs.readFileSync(file, 'utf8')).key || ''; } catch { return { error: 'no key file' }; }
  if (!key.startsWith('pk_')) return { error: 'the key file has no pk_ key' };
  mask(key);
  try {
    const r = await fetch(`${ORIGIN}/api/v1/wallet`, { headers: { Authorization: `Bearer ${key}` } });
    const b = await r.json().catch(() => ({}));
    return { status: r.status, claim: b.claim_state };
  } catch (e) {
    return { error: e.message };
  }
}

// ---------- checks shared by the dry run and the real run ----------
function browserChecks(safariBefore, safariAfter, appSeen) {
  check('the process check sees the app itself while it runs (UIKitApplication:app.noscroll in launchctl list)', appSeen);
  const started = safariAfter.filter((j) => !safariBefore.includes(j));
  check('no MobileSafari or SafariViewService process started', started.length === 0, `before ${safariBefore.length}, after ${safariAfter.length}${started.length ? `: ${started.join(', ')}` : ''}`);
  const ev = events();
  check('the app never went to the background (no other app or browser came to the front)', !ev.some((e) => e === 'app-background'), `${ev.filter((e) => e === 'app-resign-active').length} resign-active event(s)`);
  check('no SFSafariViewController was on screen during the sign-in', !ev.some((e) => e === 'safari-sheet-on-screen'));
  const pages = ev.filter((e) => /^nav-(request|finish) /.test(e)).map((e) => e.split(' ')[1]);
  const off = pages.filter((u) => !u.startsWith(`${ORIGIN}/`));
  check('every page of the sign-in view was on https://publikhq.com', pages.length > 0 && off.length === 0, `${pages.length} page event(s)${off.length ? `; not publik: ${off.join(', ')}` : ''}`);
  const windows = ev.filter((e) => e.startsWith('nav-new-window '));
  if (windows.length) info(`new-window requests: ${windows.join('; ')}`);
}
/** The Simulator's log since the app was installed: no openURL from the app, and no launch or open of MobileSafari itself
 *  (com.apple.mobilesafari exactly: the system starts Safari's widget extension, com.apple.mobilesafari.SafariWidgetExtension, by itself). */
function openUrlLogCheck(sinceMs) {
  const d = new Date(sinceMs - 2000);
  const pad = (n) => String(n).padStart(2, '0');
  const start = `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
  // process != "log": the log command writes its own arguments (this predicate) to the log.
  const r = sh('xcrun', ['simctl', 'spawn', UDID, 'log', 'show', '--start', start, '--style', 'compact',
    '--predicate', '(eventMessage CONTAINS "com.apple.mobilesafari" OR (process == "NoScroll" AND eventMessage CONTAINS[c] "openURL")) AND process != "log"'], { timeout: 120_000 });
  if (r.status !== 0) return info(`the Simulator log could not be read (${(r.stderr || '').trim().slice(0, 120)})`);
  const all = r.stdout.split('\n').filter((l) => /mobilesafari|openURL/i.test(l) && !/^Timestamp|^Filtering/.test(l) && !/\slog\[\d+:/.test(l));
  const safari = all.filter((l) => /com\.apple\.mobilesafari(?![\w.])/.test(l) && /open|launch|bootstrap|activat/i.test(l));
  const openUrl = all.filter((l) => /\bNoScroll\[/.test(l) && /openURL/i.test(l));
  info(`Simulator log since ${start}: ${all.length} line(s) name com.apple.mobilesafari* (Safari's widget extension is started by the system)`);
  check('the Simulator log has no openURL from the app and no launch or open of MobileSafari', safari.length === 0 && openUrl.length === 0,
    `${safari.length} MobileSafari line(s), ${openUrl.length} openURL line(s) from the app`);
  for (const l of [...safari, ...openUrl].slice(0, 5)) info(`log: ${l.slice(0, 220)}`);
}

// ---------- the proof ----------
async function main() {
  info(DRY ? 'DRY RUN: PROOF_EMAIL is empty, so a fake address is typed and no code is asked for' : 'REAL RUN: PROOF_EMAIL is set (masked)');
  check('the app bundle is there', !!APP && fs.existsSync(path.join(APP, 'NoScroll')), APP || 'no path given');
  const sim = pickSimulator();
  UDID = sim.udid;
  info(`Simulator: ${sim.name} (${sim.runtime})`);
  sh('xcrun', ['simctl', 'boot', UDID]);
  sh('xcrun', ['simctl', 'bootstatus', UDID, '-b'], { timeout: 600_000 });
  const before = runningJobs();
  if (!check('the Simulator process list can be read (simctl spawn launchctl list)', !!before && before.length > 5, `${before ? before.length : 0} running jobs`)) return;
  const safariBefore = before.filter((j) => SAFARI.test(j));
  const ch = channelFile();
  info(ch.content ? `proof channel: otp.enc is on ${CHANNEL_REF} already (blob ${String(ch.sha).slice(0, 7)}; an old file is not used)` : ch.missing ? `proof channel: no otp.enc on ${CHANNEL_REF} yet` : 'proof channel: could not be read now');

  const launchedAt = Date.now();
  let gate = await launchAndWaitForGate(8 * 60_000);
  if (!gate) {
    info(`app output: ${consoleText().replace(/[^\x20-\x7e\n]/g, '').split('\n').slice(-15).join(' / ')}`);
    info('launching once more (a fresh Simulator can be slow to start an app the first time)');
    gate = await launchAndWaitForGate(6 * 60_000);
  }
  check('the hook is on in this test build', events().some((e) => e.startsWith('PUBLIK_PROOF hook: on')));
  if (!check('the gate shows "Sign in with publik" (button sign_in)', !!gate && /^gate-screen id=sign_in buttons=sign_in$/.test(gate), gate || 'no gate screen')) return;
  screenshot('1-sign-in-sheet-opens.png');
  const press = await waitEvent(/^gate-press sign_in /, 20_000);
  check('the gate\'s "Sign in with publik" button was pressed (its own action, PUBLIK_TEST_PRESS)', !!press);
  const open = await waitEvent(/^signin-open /, 30_000);
  if (!check('the gate opened https://publikhq.com/embed/claim/<code>', open === `signin-open ${ORIGIN}/embed/claim/<code>`, open || 'no sign-in page')) return;
  const view = await waitEvent(/^signin-view /, 20_000);
  check('the page is in the app\'s own web view (PublikSignInController, web view publik-signin-web, nothing kept)',
    view === 'signin-view controller=PublikSignInController web-view=publik-signin-web persistent-store=false', view || 'no sign-in view');
  const loaded = await waitEvent(new RegExp(`^nav-finish ${ORIGIN.replace(/[.]/g, '\\.')}/embed/claim/<code>$`), 60_000);
  check('the embedded page loaded in that web view', !!loaded, loaded || 'no page load');

  const first = await probeUntil((p) => p.email, 90_000);
  const p = first.p;
  check('the page host is publikhq.com', !!p && p.host === 'publikhq.com' && p.scheme === 'https:', pageSays(p));
  check('the page path starts with /embed/claim/', !!p && p.path.startsWith('/embed/claim/'), p ? p.path : '');
  check('the page is the top page of the app\'s web view (no frame around it)', !!p && p.top === true);
  check('the web view is not Safari (no "Safari/" in its user agent)', !!p && p.safariUA === false);
  if (!check('the email field (#embed-email) is on the page', first.hit, pageSays(p))) return;
  info(`page before sign-in: plan ${p.plan}, price ${p.price}`);
  screenshot('2-email-page.png');

  const typed = await inPage(SET('embed-email', EMAIL));
  if (!check(`the email field was typed (${DRY ? 'the fake dry-run address' : 'PROOF_EMAIL, masked'})`, typed.ok === true, typed.error || typed.why || '')) return;
  const ready = await inPage(PROBE);
  check('the submit button is there ("Email me a code")', ready.submit === true && /Email me a code/i.test(ready.submitLabel), ready.submitLabel || ready.error || '');
  const mid = runningJobs() || [];
  const appSeen = mid.some((j) => APP_JOB.test(j));
  const safariMid = mid.filter((j) => SAFARI.test(j));

  if (DRY) {
    screenshot('3-email-typed-dry-run.png');
    const w = await walletState();
    check('this install\'s key can be read without printing it; GET /api/v1/wallet answers, not claimed yet', w.status === 200 && !!w.claim && w.claim !== 'claimed', w.error || `HTTP ${w.status}, claim_state ${w.claim}`);
    browserChecks(safariBefore, safariMid, appSeen);
    openUrlLogCheck(launchedAt);
    console.log('DRY_RUN_STOP before requesting a code');
    return;
  }

  // ---- the real sign-in ----
  if (!check('PROOF_KEY is set (hex, 32 bytes)', /^[0-9a-fA-F]{64}$/.test(PROOF_KEY))) return;
  const oldSha = channelFile().sha || null;
  const sent = await inPage(SUBMIT);
  if (!check('"Email me a code" was pressed', sent.ok === true, sent.why || sent.error || '')) return;
  const codeStep = await probeUntil((q) => q.otp || /too many|not sent|not reachable|not open/i.test(q.status), 60_000);
  if (!check('publik asked for the code: the code field (#embed-otp) is on the page', codeStep.hit && codeStep.p.otp, pageSays(codeStep.p))) return;
  console.log(`CODE_REQUESTED ${new Date().toISOString()}`);
  info(`waiting up to ${WAIT_MIN} min for otp.enc on ${CHANNEL_REF}`);
  const code = await readCode(oldSha);
  if (code) mask(code);
  if (!check('the code arrived on the proof channel and was decrypted', !!code && /^\d{6,10}$/.test(code.replace(/\s/g, '')), code ? 'not 6 to 10 digits' : `nothing new in ${WAIT_MIN} min`)) return;

  fs.writeFileSync(path.join(proofDir(), 'at-done.js'), PROBE); // the app reads the done page with it before it closes the view
  const typedCode = await inPage(SET('embed-otp', code.replace(/\s/g, '')));
  if (!check('the code field was typed (masked)', typedCode.ok === true, typedCode.why || typedCode.error || '')) return;
  const signIn = await inPage(SUBMIT);
  if (!check('"Sign in" was pressed', signIn.ok === true, signIn.why || signIn.error || '')) return;

  const after = [];
  let refused = null;
  for (const end = Date.now() + 120_000; Date.now() < end; await sleep(400)) {
    if (events().some((e) => /^signin-end /.test(e))) break;
    const q = await inPage(PROBE, 4000);
    if (q.error) continue;
    after.push(q);
    if (q.otp && /not correct|too old|all the digits|not open any more|too many/i.test(q.status)) { refused = q; break; }
  }
  if (!check('publik accepted the code', !refused, refused ? refused.status : '')) return;
  const passed = await waitEvent(/^gate-passed /, 60_000);
  if (passed) screenshot('4-after-gate.png');
  for (const end = Date.now() + 30_000; Date.now() < end && !layoutLine(); ) await sleep(500);

  const ev = events();
  let done = null;
  try { done = JSON.parse(fs.readFileSync(path.join(proofDir(), 'res-done.json'), 'utf8')); } catch { /* none */ }
  const seen = [...after, ...(done && !done.error ? [done] : [])];
  check('after sign-in no plan is on the page (no paywall, no plan or trial words)', seen.length > 0 && !seen.some((q) => q.plan), `${seen.length} page reading(s)`);
  check('after sign-in no price is on the page ("$" and a digit)', seen.length > 0 && !seen.some((q) => q.price), `${seen.length} page reading(s)`);
  check('the page reached /embed/done in the app\'s web view', ev.includes(`nav-finish ${ORIGIN}/embed/done`) && !!done && done.host === 'publikhq.com' && done.path.startsWith('/embed/done') && done.done === true,
    done ? (done.error ? done.error : `host ${done.host}, path ${done.path}, heading "${done.heading}"`) : 'the done page was not read');
  check('the sign-in view closed by itself at /embed/done ("done")', ev.includes('signin-end done'), ev.filter((e) => e.startsWith('signin-end')).join(', '));
  check('the app passed its gate (gate required)', passed === 'gate-passed mode=required', passed || 'no gate-passed event');
  const layout = layoutLine();
  check('the app\'s own first screen is shown (onboarding)', layout.startsWith('noscroll-layout: onboarding '), layout || 'no layout line');
  const w = await walletState();
  check('GET /api/v1/wallet for this install says "claimed"', w.status === 200 && w.claim === 'claimed', w.error || `HTTP ${w.status}, claim_state ${w.claim}`);
  const lastJobs = runningJobs() || [];
  browserChecks(safariBefore, [...new Set([...safariMid, ...lastJobs.filter((j) => SAFARI.test(j))])], appSeen);
  openUrlLogCheck(launchedAt);
}

main()
  .catch((e) => check('the proof ran to the end', false, e && e.message ? e.message : String(e)))
  .finally(() => {
    if (fails) {
      const out = consoleText().replace(/[^\x20-\x7e\n]/g, '').split('\n').filter(Boolean).slice(-25);
      if (out.length) { console.log('--- app output (last lines, scrubbed) ---'); for (const l of out) console.log(scrub(l)); }
      const ev = events();
      if (ev.length) { console.log('--- proof events ---'); for (const e of ev) console.log(scrub(e)); }
    }
    stopApp();
    console.log(fails ? `RESULT: ${fails} check(s) failed` : DRY ? 'RESULT: dry run passed up to DRY_RUN_STOP' : 'RESULT: all checks passed');
    process.exit(fails ? 1 : 0);
  });
