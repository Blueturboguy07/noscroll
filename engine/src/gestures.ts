/**
 * Gesture suppression for the isolated player.
 *
 * The signature feature: a friend sends you a reel in a DM. You can watch THAT
 * video. You cannot scroll to the next one. That is the difference between a
 * 30-second check-in and a 30-minute spiral.
 *
 * Every advance path must be made inert, not just vertical touch:
 *   - touch swipe          - wheel / trackpad
 *   - arrow keys, space, PageDown/PageUp, End/Home, j/k
 *   - CSS scroll-snap paging
 *   - autoplay-next timers and <link rel=prefetch> of the next item
 *
 * On an advance attempt we REDIRECT BACK to the thread rather than silently
 * eating the gesture. A dead gesture reads as a broken app; a redirect reads as
 * intentional.
 *
 * The Reels tab is not like that. The person opened it, and there is no thread to go
 * back to: a step back at the first swipe throws the person out of the tab. So the Reel
 * stays where it is.
 *
 * A gesture that stays with the item is no advance attempt: its comments scroll,
 * a long post scrolls, and a person can type a comment. See judge().
 */

export interface IsolateOptions {
  onAdvance: () => void;
  /** The address of the item itself: the page around the player does not scroll. Not so on a page of comments. */
  lockPage?: boolean;
  /** The page of the item leads on to other items by itself: IsolateSurface.leadsOn. */
  leadsOn?: boolean;
  /** The Reels tab: IsolateSurface.tab. It leads on too. */
  tab?: boolean;
  /** px of movement before a touch counts as an advance attempt */
  threshold?: number;
}

const ADVANCE_KEYS = new Set([
  'ArrowDown',
  'ArrowUp',
  'PageDown',
  'PageUp',
  'End',
  'Home',
  ' ',
  'Spacebar',
  'j',
  'k',
]);

const UP_KEYS = new Set(['ArrowUp', 'PageUp', 'Home', 'k']);

/** A sheet over the item: its comments, the share list, a menu. */
const SHEET = "[role='dialog'], [aria-modal='true']";
const TEXT_FIELD = "input, textarea, select, [role='textbox'], [contenteditable]:not([contenteditable='false'])";

let teardown: Array<() => void> = [];
let active = false;
let leadsOn = false;
let tab = false;
let advance: () => void = () => {};
let lock: HTMLStyleElement | null = null;

function stop(e: Event): void {
  e.preventDefault();
  e.stopPropagation();
}

const isScroller = (el: Element): boolean =>
  el.scrollHeight > el.clientHeight && /auto|scroll/.test(getComputedStyle(el).overflowY);

/** The site can keep the page before this one, hidden. */
const isShown = (el: Element | null): boolean => el?.checkVisibility?.() ?? true;

/** An area that scrolls and holds no more than one post has no next item. A video outside a post is a player of Reels. */
function hasNoNext(area: Element): boolean {
  if ((leadsOn || tab) && area === document.documentElement) return false;
  return (
    [...area.querySelectorAll('article')].filter(isShown).length < 2 &&
    [...area.querySelectorAll('video')].every((v) => v.closest('article') || !isShown(v.parentElement))
  );
}

/** The sheet around `target`. It lies over an item; a player of Reels can be in a dialog itself, and that is no sheet. */
function sheetOf(target: Element | null): Element | null {
  const dialog = target?.closest(SHEET);
  return dialog && [...document.querySelectorAll('article, video')].some((i) => !dialog.contains(i)) ? dialog : null;
}

/** A part of a sheet that does not scroll: its title, or two comments. */
function isStillSheet(target: Element | null): boolean {
  const sheet = sheetOf(target);
  return sheet !== null && !scrollersOf(target).some((a) => sheet.contains(a));
}

/** The areas around `target` that scroll, from the inside out, without the page itself. */
function scrollersOf(target: Element | null): HTMLElement[] {
  const all: HTMLElement[] = [];
  for (let a = target; a && a !== document.body && a !== document.documentElement; a = a.parentElement) {
    if (isScroller(a)) all.push(a as HTMLElement);
  }
  return all;
}

/**
 * The comments or the caption around the finger keep it at their end: the browser takes the gesture, and nothing
 * behind them moves. A preventDefault at the end is no way to do that: then the browser does not take the gesture,
 * and the player of Instagram (pointer events) gets the whole swipe.
 */
function contain(target: Element | null): boolean {
  if (hasNoNext(document.documentElement)) return false;
  const sheet = sheetOf(target);
  const areas = scrollersOf(target);
  const player = areas.findIndex((a) => !sheet?.contains(a) && !hasNoNext(a));
  const list = areas[(player < 0 ? areas.length : player) - 1];
  list?.style.setProperty('overscroll-behavior-y', 'contain', 'important');
  return list !== undefined;
}

/** False on a page with a player that moves by itself, not with scrolling: there the browser must take the gesture. */
function canScrollBehind(target: Element | null): boolean {
  const page = document.documentElement;
  if (scrollersOf(target).length > 0) return true;
  return page.scrollHeight > page.clientHeight && getComputedStyle(page).overflowY !== 'hidden';
}

/**
 * What a gesture on `target` does. `down`: the content below comes into view.
 *   scroll   it moves a sheet, or an area that has no next item: the page of one post, a list of comments
 *   hold     a sheet or a list is at its end, and the gesture would now move the player of Reels behind it
 *   advance  it is an attempt to get to the next item
 */
function judge(target: Element | null, down: boolean): 'scroll' | 'hold' | 'advance' {
  const areas = scrollersOf(target);
  const moved =
    areas.find((a) => (down ? a.scrollHeight - a.clientHeight - a.scrollTop : a.scrollTop) > 1) ??
    document.documentElement;
  const sheet = sheetOf(target);
  if (sheet?.contains(moved) || hasNoNext(moved)) return 'scroll';
  return sheet || (areas[0] && hasNoNext(areas[0])) ? 'hold' : 'advance';
}

export function isIsolationActive(): boolean {
  return active;
}

export function enableIsolation(opts: IsolateOptions): void {
  const setLock = () => {
    if (lock) lock.media = opts.lockPage === false ? 'not all' : '';
  };
  setLock();
  leadsOn = opts.leadsOn === true;
  tab = opts.tab === true;
  advance = opts.onAdvance;
  if (active) return;
  active = true;
  const threshold = opts.threshold ?? 24;
  let startX = 0;
  let startY = 0;
  let fired = false;
  let contained = false;
  let over = false;
  let letGo = false;
  let nudge: PointerEvent | null = null;

  const fire = () => {
    if (fired) return;
    fired = true;
    // Debounce: one advance attempt should produce one navigation, not twenty.
    setTimeout(() => {
      fired = false;
    }, 800);
    advance();
  };

  const targetOf = (e: Event): Element | null => (e.target instanceof Element ? e.target : null);

  /** True when the gesture stays with the item: NoScroll lets it go, or only holds it at the end of a sheet. */
  const stays = (e: Event, down: boolean, hold = true): boolean => {
    const what = judge(targetOf(e), down);
    if (what === 'hold' && hold && e.cancelable) e.preventDefault();
    return what !== 'advance';
  };

  const onTouchStart = (e: TouchEvent) => {
    startX = e.touches[0]?.clientX ?? 0;
    startY = e.touches[0]?.clientY ?? 0;
    fired = false;
    letGo = false;
    over = false;
    contained = contain(targetOf(e));
  };
  const onTouchMove = (e: TouchEvent) => {
    const y = e.touches[0]?.clientY ?? 0;
    const x = e.touches[0]?.clientX ?? 0;
    // The page scrolls already with this gesture. A new finger on a page that still glides is not cancelable
    // either, but nobody has looked at it: it can be on the way to the next post.
    if (letGo && !e.cancelable) return;
    // A sheet with nothing to scroll cannot keep the finger. Hold it here, when the page behind can scroll.
    const upright = Math.abs(y - startY) > Math.abs(x - startX);
    // The other photos of a post are at its side, and the player of TikTok turns them with the touch.
    if (leadsOn && !upright) return;
    letGo = stays(e, y < startY, upright && !contained && canScrollBehind(targetOf(e)));
    if (letGo) return;
    if (Math.abs(y - startY) > threshold) {
      stop(e);
      fire();
    } else {
      stop(e);
    }
  };
  // The player of Instagram follows the pointer events, and they come also when the touch is stopped. So it gets no
  // move to the next item: with it the player went on while the page went back, and the person saw the next Reel.
  // The title of a sheet does not scroll, so the browser does not take the finger from a player around the sheet. There
  // only a finger that goes up is stopped: one that goes down can close the sheet.
  // The pointercancel comes with the attempt, not when the finger goes up: the step back ends the isolation, and
  // the player can still be on the screen then. A finger to the side stays with the player: the bar of the video.
  const onPointerMove = (e: PointerEvent) => {
    if (e === nudge) return;
    const moved = Math.abs(e.clientY - startY);
    if (e.pointerType !== 'touch' || moved <= Math.abs(e.clientX - startX)) return;
    const up = e.clientY < startY;
    const what = judge(targetOf(e), up);
    if (what !== 'advance' && !(what === 'hold' && up && isStillSheet(targetOf(e)))) return;
    e.stopPropagation();
    if (moved > threshold) cancel(e);
  };
  // The player takes a press that ends with no move for a tap, and then each swipe turned the sound on or off. So it
  // hears a short move first, much too short for the next item.
  const cancel = (e: PointerEvent) => {
    if (over) return;
    over = true;
    nudge = new PointerEvent('pointermove', e);
    Object.defineProperty(nudge, 'clientY', { value: startY + (e.clientY < startY ? -10 : 10) });
    e.target?.dispatchEvent(nudge);
    e.target?.dispatchEvent(new PointerEvent('pointercancel', e));
  };
  // A quick swipe can end before the browser takes the gesture: then no pointercancel comes, and the player gets a
  // pointerup with the whole swipe. It belonged to the comments or the caption, so the player gets the pointercancel.
  const onPointerUp = (e: PointerEvent) => {
    const moved = Math.abs(e.clientY - startY);
    if (over) return e.stopPropagation();
    if (!contained || e.pointerType !== 'touch' || moved <= Math.max(threshold, Math.abs(e.clientX - startX))) return;
    stop(e);
    cancel(e);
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

  // At the end of the item the player starts the next one in its place, and the address stays the same. A video that
  // starts again has no end. The player can take the mark off again, so it comes back while the video plays.
  const onTimeUpdate = (e: Event) => {
    if ((leadsOn || tab) && e.target instanceof HTMLMediaElement) e.target.loop = true;
  };

  add('touchstart', onTouchStart);
  add('touchmove', onTouchMove);
  add('pointermove', onPointerMove);
  add('pointerup', onPointerUp);
  add('wheel', onWheel);
  add('keydown', onKey);
  add('timeupdate', onTimeUpdate);

  // Kill scroll-snap paging, and overflow scrolling at the document level. A post is as long as it is, and the
  // photos in it may snap.
  const css = (text: string): HTMLStyleElement => {
    const style = document.createElement('style');
    style.setAttribute('data-noscroll', 'isolation');
    style.textContent = text;
    document.documentElement.appendChild(style);
    teardown.push(() => style.remove());
    return style;
  };
  css(':not(article *) { scroll-snap-type: none !important; }');
  lock = css(
    'html:not(:has(article)), html:not(:has(article)) body { overflow: hidden !important; overscroll-behavior: none !important; }',
  );
  setLock();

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
  leadsOn = false;
  tab = false;
  lock = null;
}
