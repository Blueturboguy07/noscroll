/**
 * NoScroll engine — the interpreter for a rule bundle.
 *
 * Runs identically inside WKWebView (iOS) and Android WebView. Injected at
 * documentStart. Everything platform-specific lives in the native shells.
 *
 * Order of operations matters:
 *   1. auth check      — if this is a login/challenge surface, do NOTHING at all
 *   2. CSS first       — hide locked surfaces before first paint (no Reel flash)
 *   3. route rules     — rewrite/block, including SPA pushState navigation
 *   4. DOM sweep       — remove nodes for real
 *   5. observe         : decide again on every change: sign-in page or not, and what to remove
 */

import { extendAuthAllowList, isAuthSurface, resetAuthAllowList } from './authguard.js';
import { configureBridge, send } from './bridge.js';
import { detach, stopWatchingBoxes } from './detach.js';
import { clearSweeps, registerSweep, startObserver, stopObserver, sweepNow } from './observer.js';
import { configureProbe, flush, record } from './probe.js';
import { compile, installRouteHooks, isItem, itemId, matchesAny, onRouteChange, rewrite, withoutName } from './routes.js';
import { disableIsolation, enableIsolation } from './gestures.js';
import type {
  DomRemoveSurface,
  EngineConfig,
  IsolateSurface,
  RouteAllowOnlySurface,
  RouteBlockSurface,
  RouteRewriteSurface,
  RuleBundle,
  Service,
  StyleSurface,
  Surface,
} from './types.js';

export const ENGINE_VERSION = 1;

const STYLE_ID = 'noscroll-css';

let cfg: EngineConfig | null = null;
let serviceName = '';
let service: Service | null = null;
let inert = false;
let passwordField: Element | null = null;
/** The one item that is open now, and the way back from it. */
let open: { id: string | null; tab: boolean; leave: () => void } | null = null;
/** The address before this one, without the name of an owner, or null. */
let lastPage: string | null = null;
/** The page that a step back from the one item brought, until the next address, or null. */
let steppedBackTo: string | null = null;
/** The addresses of the Reels that the Reels tab showed. With Block Reels on: of all Reels that no friend sent. */
const onReelsTab = new Set<string>();

/**
 * The last one of them is also in the storage of the site, for a page that loads again in the middle of the tab. iOS can
 * end the page or the app in the background, and then only the address comes back: WebKit loses history.state there.
 */
const LAST_ON_TAB = 'noscroll-reels-tab';

function lastOnTab(page?: string): string | null {
  try {
    if (page) localStorage.setItem(LAST_ON_TAB, page);
    return localStorage.getItem(LAST_ON_TAB);
  } catch {
    return null; // the site may not store anything here
  }
}

function forgetLastOnTab(): void {
  try {
    localStorage.removeItem(LAST_ON_TAB);
  } catch {
    /* the site may not store anything here */
  }
}

/** The page at the address that the browser loaded, before the site changed it, or null. */
function loadedPage(): string | null {
  const loaded = performance.getEntriesByType('navigation')[0]?.name;
  return loaded?.startsWith(location.origin) ? withoutName(new URL(loaded).pathname) : null;
}

function matchesService(svc: Service): boolean {
  for (const pattern of svc.match) {
    // "*://*.instagram.com/*" -> hostname test
    const m = /^\*:\/\/(?:\*\.)?([^/]+)\/\*$/.exec(pattern);
    if (!m) continue;
    const host = m[1].toLowerCase();
    const h = location.hostname.toLowerCase();
    if (h === host || h.endsWith('.' + host)) return true;
  }
  return false;
}

function pickService(bundle: RuleBundle): [string, Service] | null {
  for (const [name, svc] of Object.entries(bundle.services)) {
    if (matchesService(svc)) return [name, svc];
  }
  return null;
}

function surfaceId(name: string): string {
  return `${serviceName}.${name}`;
}

/** Locked surfaces ignore user settings entirely — that is what "locked" means. */
function isEnabled(name: string, s: Surface): boolean {
  if (s.locked) return true;
  const explicit = cfg?.settings[surfaceId(name)];
  if (typeof explicit === 'boolean') return explicit;
  return s.defaultEnabled ?? false;
}

/** "Block Reels": the Reels tab and all below it. */
const REELS_BLOCK = 'reels-route';

/** The home page, Explore and the tab itself show Reels that no friend sent. */
const SHOWS_REELS = /^\/(?:$|(?:explore|reels)(?:\/|$))/i;

/**
 * True at the address of one Reel below the tab (/reels/<id>/) while the tab is blocked. A friend can send such an
 * address: then that Reel opens alone, as at /reel/<id>/, and also with "One video at a time" off. The tab shows its
 * Reels at the same addresses, and there they stay blocked: see onReelsTab.
 */
function isReelOfBlockedTab(page: string): boolean {
  const block = service?.surfaces[REELS_BLOCK];
  if (!service || block?.kind !== 'route-block' || !isEnabled(REELS_BLOCK, block)) return false;
  return (
    itemId(page) !== null &&
    matchesAny(page, compile((block as RouteBlockSurface).patterns)) &&
    Object.values(service.surfaces).some((s) => hasTab(s) && matchesAny(page, compile(s.patterns)))
  );
}

const hasTab = (s: Surface): s is IsolateSurface => s.kind === 'isolate' && (s as IsolateSurface).tab !== undefined;

/** "One video at a time" is on for this page. */
const playsAlone = (name: string, s: Surface, page: string): boolean =>
  isEnabled(name, s) || (hasTab(s) && isReelOfBlockedTab(page));

const REEL_LINK = "a[href^='/reels/']";
/** A photo post with music carries a link to "/reels/audio/...". That is a label on the post, not a Reel. */
const REEL_LINK_NOT_MUSIC = "a[href^='/reels/']:not([href^='/reels/audio/'])";
/** A hashtag in a comment links to "/explore/tags/...". It is a word of the comment, not the Explore tab. */
const EXPLORE_LINK = "a[href^='/explore/']";
const EXPLORE_LINK_NOT_HASHTAG = "a[href^='/explore/']:not([href^='/explore/tags/']):not([href*='q=%23'])";

/** A rule that picks a box by what is inside it. */
const isBox = (selector: string): boolean => selector.includes(':has(');
const hasBoxRule = (s: Surface): number =>
  Number(s.kind === 'dom-remove' && (s as DomRemoveSurface).selectors.some(isBox));

/** Nothing inside a post is removed or hidden: its links and labels are part of it. */
const OUTSIDE_POSTS = ":not(article *):not([role='article'] *)";

/**
 * A rule for a box inside the feed never takes the posts with it. The rule for the row of Reels is
 * "section:has(a Reels link)", and on Instagram the feed is a section too, so the whole feed disappeared.
 * Only the Block Feed switches may remove posts. A post that links to a Reel is still a post, so such a
 * link never takes a post. A switch that is about something in posts says so in its rule (insidePosts).
 *
 * In a chat of Instagram a link to one Reel is from a friend, and no row of Reels. With it the rule for the row took the
 * whole chat. Only the link to the tab goes there.
 */
function selectorsOf(name: string, rule: DomRemoveSurface): string[] {
  if (name === 'feed' || name === 'home-feed') return rule.selectors;
  const inChat = location.pathname.startsWith('/direct/');
  return rule.selectors
    .filter((sel) => !(sel.startsWith('article:has(') && sel.includes(REEL_LINK)))
    .map((sel) => (inChat ? sel.replace(/\[href\^='\/reels\/?'\]/g, "[href='/reels/']") : sel))
    .map((selector) => {
      const sel = selector.replace(EXPLORE_LINK, EXPLORE_LINK_NOT_HASHTAG);
      const own = isBox(sel) ? `${sel.replace(REEL_LINK, REEL_LINK_NOT_MUSIC)}:not(:has(article))` : sel;
      return rule.insidePosts ? own : own + OUTSIDE_POSTS;
    });
}

/**
 * A rule for some addresses counts at these addresses only: Block Feed hides the feed, not one post. "^/$" is the
 * home page, also with a query behind it ("/?variant=following") and at its second address on Facebook.
 */
function isHere(rule: DomRemoveSurface): boolean {
  if (!rule.onlyOnRoutes) return true;
  const routes = compile(rule.onlyOnRoutes);
  const page = location.pathname.replace(/^\/home\.php$/, '/');
  return matchesAny(page, routes) || matchesAny(location.pathname + location.search, routes);
}

/* ------------------------------------------------------------------ CSS */

/**
 * CSS-first. Without this a Reel is painted and then removed, and the flicker is
 * exactly what makes a blocker feel broken. Injected at documentStart, before
 * the app has rendered anything.
 */
function buildCss(): string {
  if (!service) return '';
  const chunks: string[] = [];
  const page = withoutName(location.pathname);
  for (const [name, s] of Object.entries(service.surfaces)) {
    if (!playsAlone(name, s, page)) continue;
    if (s.kind === 'dom-remove') {
      if (!isHere(s as DomRemoveSurface)) continue;
      // One CSS rule each: a browser drops a whole list when it cannot read one selector in it.
      for (const sel of selectorsOf(name, s as DomRemoveSurface)) {
        if (sel.trim()) chunks.push(`${sel} { display: none !important; }`);
      }
    } else if (s.kind === 'style') {
      chunks.push((s as StyleSurface).css);
    } else if (s.kind === 'isolate') {
      const r = s as IsolateSurface;
      if (!r.hide || !matchesAny(page, compile([...r.patterns, ...(r.tab ?? [])]))) continue;
      for (const sel of r.hide) chunks.push(`${sel} { display: none !important; }`);
    }
  }
  return chunks.join('\n');
}

/**
 * At document-start — which is exactly when both shells inject us — `document`
 * has NO documentElement and NO head yet. Both are null. Touching either one
 * throws, and because that happens on the engine's first action, the whole
 * engine dies silently and nothing is ever blocked.
 *
 * This cannot be caught by the golden-DOM tests: a test DOM always has a
 * documentElement. It was found by the live probe against instagram.com, which
 * is the reason that probe exists.
 */
function whenRootExists(fn: () => void): void {
  if (document.documentElement) {
    fn();
    return;
  }
  const boot = new MutationObserver(() => {
    if (!document.documentElement) return;
    boot.disconnect();
    fn();
  });
  boot.observe(document, { childList: true, subtree: true });
}

function applyCss(): void {
  const host = document.head ?? document.documentElement;
  if (!host) {
    whenRootExists(applyCss);
    return;
  }
  const css = buildCss();
  let el = document.getElementById(STYLE_ID) as HTMLStyleElement | null;
  if (!el) {
    el = document.createElement('style');
    el.id = STYLE_ID;
    el.textContent = css;
    host.appendChild(el);
    return;
  }
  if (el.textContent !== css) el.textContent = css;
}

function removeCss(): void {
  document.getElementById(STYLE_ID)?.remove();
}

/* ------------------------------------------------------------- DOM sweep */

/**
 * Cheap signed-out detection. A login link on the page is the reliable tell on
 * both Instagram and YouTube, and it needs no cookie access (session cookies are
 * httpOnly and invisible to us by design).
 */
function isSignedOut(): boolean {
  const hints = service?.signedOutWhen;
  if (!hints || hints.length === 0) return false;
  for (const sel of hints) {
    try {
      if (document.querySelector(sel)) return true;
    } catch {
      /* a malformed hint must not break probing */
    }
  }
  return false;
}

/**
 * A page with a password field is a sign-in page, whatever its address: Facebook, for one, serves its
 * login form at "/" to a signed-out visitor. Only the presence of the field is checked; nothing in it is
 * read. The field counts for as long as it is on the page, so "show password" does not end the pause.
 */
function hasSignInForm(): boolean {
  try {
    passwordField = document.querySelector("input[type='password']") ?? passwordField;
  } catch {
    return false;
  }
  return passwordField?.isConnected === true;
}

/**
 * Pause on a sign-in page (no CSS, no removals, no isolation), block everywhere else. Called on every
 * change of address and of the page, so the pause ends when the sign-in page does.
 */
function updatePause(): void {
  const signInAddress = isAuthSurface(location);
  const paused = signInAddress || hasSignInForm();
  // A sign-in address ends only with a new address, which the route hooks see: nothing is watched there.
  // Elsewhere the page is watched also while paused, because a form can go and leave the address as it was.
  if (signInAddress) stopObserver();
  else startObserver();
  if (paused === inert) return;
  inert = paused;
  send({ type: 'auth-surface', active: paused });
  if (paused) {
    removeCss();
    disableIsolation();
    open = null;
    lastPage = null;
    steppedBackTo = null;
  } else {
    applyCss();
  }
}

function rejustify(parent: Element | null): void {
  if (!parent) return;
  const style = getComputedStyle(parent);
  if (style.display === 'flex' || style.display === 'inline-flex') {
    (parent as HTMLElement).style.justifyContent = 'space-around';
  }
}

function sweepDom(): void {
  if (!service) return;
  const wasPaused = inert;
  // Before anything is removed: a login form that is drawn late makes this a sign-in page.
  updatePause();
  if (inert) return;
  const path = location.pathname + location.search;
  // The pause has just ended without a change of address, so the address rules have not run here.
  if (wasPaused) {
    handleRoute(path);
    return;
  }

  // Boxes go first: a link rule that cut the link out of a row of Reels would leave the row behind, empty.
  const surfaces = Object.entries(service.surfaces).sort(([, a], [, b]) => hasBoxRule(b) - hasBoxRule(a));
  for (const [name, s] of surfaces) {
    if (s.kind !== 'dom-remove') continue;
    if (!isEnabled(name, s)) continue;
    const rule = s as DomRemoveSurface;

    if (!isHere(rule)) continue;

    let count = 0;
    for (const sel of selectorsOf(name, rule)) {
      let nodes: NodeListOf<Element>;
      try {
        nodes = document.querySelectorAll(sel);
      } catch {
        // An invalid selector in a bundle must not take down the sweep.
        continue;
      }
      for (const n of nodes) {
        count++;
        const parent = n.parentElement;
        if (rule.suppression === 'hide') {
          (n as HTMLElement).style.setProperty('display', 'none', 'important');
        } else {
          detach(n, isBox(sel));
        }
        // Removing one nav icon otherwise misaligns the rest and leaves a dead
        // tap zone where the icon used to be.
        if (rule.afterRemove === 'rejustify') rejustify(parent);
      }
    }
    record(surfaceId(name), rule.probe, count);
    if (count > 0) send({ type: 'blocked', ruleId: surfaceId(name), count });
  }
}

/* ------------------------------------------------------------- routing */

/** Another page loads, and until it comes, the player on the screen stays on its Reel. */
function holdPlayer(id: string | null): void {
  open = { id, tab: true, leave: () => {} };
  enableIsolation({ tab: true, onAdvance: open.leave });
}

function handleRoute(path: string, replaced = false, popped = false): void {
  if (!service) return;

  // Re-check on EVERY route change: an SPA can navigate from a feed into a
  // login challenge without a page load, and the engine must go inert.
  updatePause();
  if (inert) return;
  applyCss(); // the CSS of the new address, before the page draws it

  // The player went on to the next item: then it puts the address of that item in the place of the old one. A
  // person who opens another post makes a new step in the history.
  const id = itemId(path);
  const item = withoutName(path);
  const page = item.split('?')[0];
  const before = lastPage;
  const idBefore = before === null ? null : itemId(before);
  lastPage = page;
  const wentOn = replaced && id !== null && idBefore !== null && id !== idBefore;

  // The player can still be on the screen for a moment after a step back. A second quick swipe moves it on, and it puts
  // the address of the next Reel in the place of the chat. No friend sent that one: the chat comes back.
  const chat = replaced && id !== null ? steppedBackTo : null;
  steppedBackTo = popped && open && !open.tab && id === null ? page : null;
  const block = service.surfaces[REELS_BLOCK];
  if (chat !== null && block && isEnabled(REELS_BLOCK, block)) {
    send({ type: 'route', path, blocked: true });
    location.replace(chat);
    holdPlayer(id);
    return;
  }

  const alone = isReelOfBlockedTab(page);
  if (alone) {
    // Only the page before tells who showed this Reel. After a step back or a new load, it is as it was before.
    if (before !== null && before !== page && !popped) {
      if (idBefore === null ? SHOWS_REELS.test(before) : idBefore !== id || onReelsTab.has(before)) {
        onReelsTab.add(page);
        lastOnTab(page);
      } else {
        onReelsTab.delete(page);
        if (lastOnTab() === page) forgetLastOnTab();
      }
    }
  } else if (id !== null && replaced && (open ? open.tab : /^\/reels\//.test(page))) {
    // Instagram opens the Reels tab at /reels/ and puts the address of each Reel in the place of the one before.
    onReelsTab.add(page);
  }
  const isTab = onReelsTab.has(page);
  if (replaced && open && !open.tab && id !== null && id !== open.id) {
    open.leave();
    return;
  }

  // 1. rewrites: an address changes to another address
  for (const [name, s] of Object.entries(service.surfaces)) {
    if (s.kind !== 'route-rewrite' || !isEnabled(name, s)) continue;
    const r = s as RouteRewriteSurface;
    const next = rewrite(path, r.pattern, r.replacement);
    if (next) {
      send({ type: 'route', path, blocked: true });
      location.replace(next);
      return;
    }
  }

  // 2. hard blocks.
  // Belt and braces: even though the engine is already inert on auth surfaces,
  // re-check the path here so a mistake in a future bundle (an over-broad
  // catch-all like DMs-Only, say) can never redirect a user away from a login
  // or security-challenge page.
  for (const [name, s] of Object.entries(service.surfaces)) {
    if (s.kind !== 'route-block' || !isEnabled(name, s)) continue;
    const r = s as RouteBlockSurface;
    if (isAuthSurface({ hostname: location.hostname, pathname: path.split('?')[0] })) break;
    if (name === REELS_BLOCK && alone && !isTab) continue;
    if (matchesAny(path, compile(r.patterns))) {
      send({ type: 'route', path, blocked: true });
      location.replace(r.redirect);
      // The home page can be slow. Until it comes, the tab is on the screen, and it led from Reel to Reel.
      if (name === REELS_BLOCK) holdPlayer(id);
      return;
    }
  }

  // 3. allow-only ("DMs Only" and friends). The auth check above already
  //    returned, so an auth surface can never reach this loop.
  for (const [name, s] of Object.entries(service.surfaces)) {
    if (s.kind !== 'route-allow-only' || !isEnabled(name, s)) continue;
    const r = s as RouteAllowOnlySurface;
    if (isAuthSurface({ hostname: location.hostname, pathname: path.split('?')[0] })) break;
    if (!matchesAny(item, compile(r.allow)) || (r.oneItem && wentOn)) {
      send({ type: 'route', path, blocked: true });
      location.replace(r.redirect);
      return;
    }
  }

  // 4. isolation: one item plays, nothing advances
  let isolate: IsolateSurface | null = null;
  let lockPage = false;
  let tab = false;
  for (const [name, s] of Object.entries(service.surfaces)) {
    if (s.kind !== 'isolate' || !playsAlone(name, s, page)) continue;
    const r = s as IsolateSurface;
    const isStart = matchesAny(path, compile(r.tab ?? []));
    if (isStart || matchesAny(item, compile(r.patterns))) {
      isolate = r;
      tab = isStart || isTab;
      lockPage = isStart || isItem(item, compile(r.patterns));
      break;
    }
  }
  if (isolate) {
    const target = isolate;
    if (isTab) lastOnTab(page);
    const leave = () => {
      // The person opened the tab, and there is no chat to go back to: the Reel stays.
      if (tab) return;
      if (target.onAdvance === 'redirect' && target.redirect) location.assign(target.redirect);
      else if (alone && history.length < 2) location.replace((service?.surfaces[REELS_BLOCK] as RouteBlockSurface).redirect);
      else history.back();
    };
    open = { id, tab, leave };
    // A page below a Reel of the tab, as its comments, scrolls.
    enableIsolation({ lockPage, leadsOn: target.leadsOn, tab: tab && lockPage, onAdvance: leave });
  } else {
    open = null;
    disableIsolation();
  }

  send({ type: 'route', path, blocked: false });
  // Synchronous first pass: CSS has already hidden the locked surfaces, but the
  // nodes must actually come out before the user can interact with them. rAF
  // batching then handles every subsequent mutation.
  sweepDom();
  sweepNow();
  setTimeout(() => flush(isSignedOut()), 2500);
}

/* ---------------------------------------------------------------- start */

export function start(config: EngineConfig): boolean {
  cfg = config;
  resetAuthAllowList();
  configureBridge(config.telemetry);
  configureProbe(config.bundle.version);

  if (config.bundle.minEngine > ENGINE_VERSION) return false;

  const picked = pickService(config.bundle);
  if (!picked) return false;
  [serviceName, service] = picked;

  extendAuthAllowList(service.authAllowList);
  // Registered before the sign-in check: a page that starts as a sign-in page and becomes the feed
  // without a reload needs the sweep too.
  clearSweeps();
  registerSweep(sweepDom);

  inert = isAuthSurface(location);
  installRouteHooks();
  onRouteChange(handleRoute);
  if (inert) {
    // Nothing is injected, nothing is observed, nothing is read. See authguard.ts.
    send({ type: 'auth-surface', active: true });
    return true;
  }

  const now = withoutName(location.pathname);
  const last = lastOnTab();
  // Block Reels sent the person away from that Reel, and the person is on another page now: a friend can send it.
  const block = service.surfaces[REELS_BLOCK];
  if (last && last !== now && block && isEnabled(REELS_BLOCK, block)) forgetLastOnTab();
  else if (last) onReelsTab.add(last);
  // On Android the page can be faster than the engine, and then the tab has the address of a Reel already.
  const loaded = loadedPage();
  if (loaded !== now) lastPage = loaded;
  applyCss();
  handleRoute(location.pathname + location.search);
  send({ type: 'ready', bundleVersion: config.bundle.version, service: serviceName });
  return true;
}

export function stop(): void {
  stopObserver();
  disableIsolation();
  removeCss();
  clearSweeps();
  stopWatchingBoxes();
  passwordField = null;
  open = null;
  lastPage = null;
  steppedBackTo = null;
  onReelsTab.clear();
  cfg = null;
  service = null;
  serviceName = '';
  inert = false;
}

/** Test/debug surface. */
export const __internal = { sweepDom, handleRoute, buildCss, isEnabled, isInert: () => inert };
