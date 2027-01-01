/**
 * Route interception for single-page apps.
 *
 * Instagram and YouTube are SPAs. Clicking a post changes the URL via
 * history.pushState with NO HTTP navigation, which means the native layer's
 * WKNavigationDelegate.decidePolicyFor / WebViewClient.shouldOverrideUrlLoading
 * never fires. Native URL interception alone therefore cannot see most navigation
 * inside these apps — this shim is what makes route rules work at all.
 */

/** `replaced`: the page put the new address in the place of the old one, so there is no step back to the old one. */
export type RouteListener = (path: string, replaced: boolean) => void;

const listeners = new Set<RouteListener>();
let installed = false;
let lastPath = '';

/** A field in the state of a step of the history: see noteStep. */
const NOTE = 'noscroll';
let noted = '';
let writeState: History['replaceState'] = () => {};

function currentPath(): string {
  return location.pathname + location.search;
}

function emit(replaced = false): void {
  const p = currentPath();
  if (p === lastPath) return;
  lastPath = p;
  for (const fn of listeners) {
    try {
      fn(p, replaced);
    } catch {
      /* one bad listener must not stop the others */
    }
  }
}

/**
 * A note on the step of the history that is open now: this page is a part of the Reels tab. The step keeps it when the
 * page loads again, also after iOS ended the page or the app. The state of the page stays in it, with one more field.
 */
export function noteStep(page: string): void {
  noted = page;
  writeNote();
}

/** The page is in the note too, because a site can copy the state of one step into the next one. */
export const isNoted = (page: string): boolean => history.state?.[NOTE] === page;

function writeNote(): void {
  const state: unknown = history.state;
  if (noted !== location.pathname || isNoted(noted)) return;
  if (state !== null && Object.prototype.toString.call(state) !== '[object Object]') return;
  try {
    writeState.call(history, { ...(state as object), [NOTE]: noted }, '');
  } catch {
    /* a browser allows only so many changes of the history in a short time */
  }
}

export function onRouteChange(fn: RouteListener): () => void {
  listeners.add(fn);
  return () => listeners.delete(fn);
}

export function installRouteHooks(): void {
  if (installed) return;
  installed = true;
  lastPath = currentPath();

  const origPush = history.pushState;
  const origReplace = history.replaceState;
  writeState = origReplace;

  history.pushState = function (this: History, ...args: Parameters<History['pushState']>) {
    const r = origPush.apply(this, args);
    emit();
    return r;
  };

  history.replaceState = function (this: History, ...args: Parameters<History['replaceState']>) {
    const r = origReplace.apply(this, args);
    emit(true);
    writeNote(); // the page wrote its own state over it
    return r;
  };

  addEventListener('popstate', () => emit());
  addEventListener('hashchange', () => emit());

  // Belt and braces: some frameworks mutate history via internal paths we
  // haven't patched. A cheap poll catches those without a MutationObserver.
  setInterval(emit, 400);
}

/** Compile a bundle's string patterns once. */
export function compile(patterns: string[]): RegExp[] {
  const out: RegExp[] = [];
  for (const p of patterns) {
    try {
      out.push(new RegExp(p, 'i'));
    } catch {
      /* skip malformed pattern rather than breaking the whole bundle */
    }
  }
  return out;
}

export function matchesAny(path: string, res: RegExp[]): boolean {
  return res.some((r) => r.test(path));
}

/**
 * True when `path` is the address of an item (/p/<id>/), not of a page below it. The comments of a post
 * (/p/<id>/comments/) and the people who liked it have such an address, and such a page may scroll.
 */
export function isItem(path: string, res: RegExp[]): boolean {
  const p = path.split('?')[0];
  return res.some((r) => {
    const m = r.exec(p);
    return m !== null && /^\/?$/.test(p.slice(m.index + m[0].length));
  });
}

/**
 * Instagram also writes the name of the owner before an item: /<name>/reel/<id>/ is the same item as /reel/<id>/.
 * On TikTok the name (/@<name>/video/<id>) is a part of the address, and it stays.
 */
export function withoutName(path: string): string {
  return path.replace(/^\/[^/@]+(?=\/(?:p|reel|tv|feature|video)\/[^/?]+)/, '');
}

/** The id in the address of a post, a Reel or a video of Instagram or TikTok, or null. */
export function itemId(path: string): string | null {
  return /^(?:\/@[^/]*)?\/(?:p|reels?|tv|feature|video|photo)\/([^/?]+)/.exec(withoutName(path))?.[1] ?? null;
}

/**
 * Apply a rewrite: an address that matches `pattern` changes to `replacement`
 * (capture groups as $1, $2...). No shipped rule uses it now: the Shorts tab of
 * m.youtube.com opens /shorts/ with no video id, so YouTube uses a route block.
 */
export function rewrite(path: string, pattern: string, replacement: string): string | null {
  let re: RegExp;
  try {
    re = new RegExp(pattern, 'i');
  } catch {
    return null;
  }
  if (!re.test(path)) return null;
  const next = path.replace(re, replacement);
  return next === path ? null : next;
}
