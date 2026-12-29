/**
 * Gesture suppression for the isolated player.
 *
 * The signature feature: a friend sends you a reel in a DM. You can watch THAT
 * video. You cannot scroll to the next one. That is the difference between a
 * 30-second check-in and a 30-minute spiral.
 *
 * Every advance path must be made inert, not just vertical touch:
 *   - touch swipe          - wheel / trackpad
 *   - arrow keys, space, PageDown/PageUp, j/k
 *   - CSS scroll-snap paging
 *   - autoplay-next timers and <link rel=prefetch> of the next item
 *
 * On an advance attempt we REDIRECT BACK to the thread rather than silently
 * eating the gesture. A dead gesture reads as a broken app; a redirect reads as
 * intentional.
 *
 * A gesture that stays with the item is no advance attempt: its comments scroll,
 * a long post scrolls, and a person can type a comment. See judge().
 */

export interface IsolateOptions {
  onAdvance: () => void;
  /** px of movement before a touch counts as an advance attempt */
  threshold?: number;
}

const ADVANCE_KEYS = new Set([
  'ArrowDown',
  'ArrowUp',
  'PageDown',
  'PageUp',
  ' ',
  'Spacebar',
  'j',
  'k',
]);

const UP_KEYS = new Set(['ArrowUp', 'PageUp', 'k']);

/** A sheet over the item: its comments, the share list, a menu. */
const SHEET = "[role='dialog'], [aria-modal='true']";
const TEXT_FIELD = "input, textarea, select, [role='textbox'], [contenteditable]:not([contenteditable='false'])";

let teardown: Array<() => void> = [];
let active = false;

function stop(e: Event): void {
  e.preventDefault();
  e.stopPropagation();
}

const isScroller = (el: Element): boolean =>
  el.scrollHeight > el.clientHeight && /auto|scroll/.test(getComputedStyle(el).overflowY);

/** An area that scrolls and holds no more than one post has no next item. A video outside a post is a player of Reels. */
function hasNoNext(area: Element): boolean {
  const posts = area.querySelectorAll('article');
  return posts.length < 2 && [...area.querySelectorAll('video')].every((v) => posts[0]?.contains(v));
}

/**
 * What a gesture on `target` does. `down`: the content below comes into view.
 *   scroll   it moves a sheet, or an area that has no next item: the page of one post, a list of comments
 *   hold     a sheet or a list is at its end, and the gesture would now move the player of Reels behind it
 *   advance  it is an attempt to get to the next item
 */
function judge(target: Element | null, down: boolean): 'scroll' | 'hold' | 'advance' {
  let nearest: Element | null = null;
  let moved: Element = document.documentElement;
  for (let a = target; a && a !== document.body && a !== document.documentElement; a = a.parentElement) {
    if (!isScroller(a)) continue;
    nearest ??= a;
    const room = down ? a.scrollHeight - a.clientHeight - a.scrollTop : a.scrollTop;
    if (room > 1) {
      moved = a;
      break;
    }
  }
  const sheet = target?.closest(SHEET);
  if (sheet?.contains(moved) || hasNoNext(moved)) return 'scroll';
  return sheet || (nearest && hasNoNext(nearest)) ? 'hold' : 'advance';
}

export function isIsolationActive(): boolean {
  return active;
}

export function enableIsolation(opts: IsolateOptions): void {
  if (active) return;
  active = true;
  const threshold = opts.threshold ?? 24;
  let startX = 0;
  let startY = 0;
  let fired = false;

  const fire = () => {
    if (fired) return;
    fired = true;
    // Debounce: one advance attempt should produce one navigation, not twenty.
    setTimeout(() => {
      fired = false;
    }, 800);
    opts.onAdvance();
  };

  /** True when the gesture stays with the item: NoScroll lets it go, or only holds it at the end of a sheet. */
  const stays = (e: Event, down: boolean, upright = true): boolean => {
    const what = judge(e.target instanceof Element ? e.target : null, down);
    if (what === 'hold' && upright && e.cancelable) e.preventDefault();
    return what !== 'advance';
  };

  const onTouchStart = (e: TouchEvent) => {
    startX = e.touches[0]?.clientX ?? 0;
    startY = e.touches[0]?.clientY ?? 0;
    fired = false;
  };
  const onTouchMove = (e: TouchEvent) => {
    const y = e.touches[0]?.clientY ?? 0;
    const x = e.touches[0]?.clientX ?? 0;
    // Not cancelable: the page scrolls already, so this gesture was let go.
    if (!e.cancelable || stays(e, y < startY, Math.abs(y - startY) > Math.abs(x - startX))) return;
    if (Math.abs(y - startY) > threshold) {
      stop(e);
      fire();
    } else {
      stop(e);
    }
  };
  const onWheel = (e: WheelEvent) => {
    if (stays(e, e.deltaY > 0, e.deltaY !== 0)) return;
    stop(e);
    if (Math.abs(e.deltaY) > 4) fire();
  };
  const onKey = (e: KeyboardEvent) => {
    if (!ADVANCE_KEYS.has(e.key)) return;
    if (e.target instanceof Element && e.target.closest(TEXT_FIELD)) return;
    if (stays(e, !UP_KEYS.has(e.key))) return;
    stop(e);
    fire();
  };

  const add = <K extends keyof DocumentEventMap>(
    type: K,
    fn: (e: DocumentEventMap[K]) => void,
  ) => {
    const wrapped = fn as EventListener;
    document.addEventListener(type, wrapped, { capture: true, passive: false });
    teardown.push(() => document.removeEventListener(type, wrapped, { capture: true }));
  };

  add('touchstart', onTouchStart);
  add('touchmove', onTouchMove);
  add('wheel', onWheel);
  add('keydown', onKey);

  // Kill scroll-snap paging, and overflow scrolling at the document level. A post is as long as it is, and the
  // photos in it may snap.
  const style = document.createElement('style');
  style.setAttribute('data-noscroll', 'isolation');
  style.textContent = `
    html:not(:has(article)), html:not(:has(article)) body { overflow: hidden !important; overscroll-behavior: none !important; }
    :not(article *) { scroll-snap-type: none !important; }
  `;
  document.documentElement.appendChild(style);
  teardown.push(() => style.remove());

  // Drop prefetch/preload hints for the next item.
  const killPrefetch = () => {
    document
      .querySelectorAll('link[rel="prefetch"],link[rel="preload"][as="video"],link[rel="next"]')
      .forEach((n) => n.remove());
  };
  killPrefetch();
  const iv = setInterval(killPrefetch, 1000);
  teardown.push(() => clearInterval(iv));
}

export function disableIsolation(): void {
  if (!active) return;
  active = false;
  for (const fn of teardown) {
    try {
      fn();
    } catch {
      /* teardown must always complete */
    }
  }
  teardown = [];
}
