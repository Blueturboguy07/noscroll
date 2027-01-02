/**
 * Reported fault: "Once you've received a reel you can just continue to scroll." Three ways led on from a Reel in a
 * message (seen on www.instagram.com and read in its scripts, December 2026):
 * 1. The player follows the pointer events. They come also when the touch is stopped, so each swipe went back AND
 *    moved the player to the next Reel, and the person saw that one.
 * 2. Instagram builds the address of a Reel with the name of its owner: /<name>/reel/<id>/. NoScroll knew only
 *    /reel/<id>/, so nothing stopped the person there.
 * 3. When the player goes to the next Reel, it puts the new address in the place of the old one (replaceState).
 *    NoScroll took that for a new Reel that somebody opened.
 */

import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { __internal, start, stop } from '../src/engine.js';
import type { RuleBundle } from '../src/types.js';

const rules = JSON.parse(
  readFileSync(join(import.meta.dirname, '..', '..', 'rules/instagram.json'), 'utf8'),
) as RuleBundle;

const CHAT = '<main><p>a chat</p></main>';
const PLAYER = "<main><video></video><video></video><p id='name'>friend</p></main>";
const POST = '<main><article><video></video></article></main>';
const COMMENTS = "<div role='dialog'><div id='list' style='overflow-y: auto'><p id='comment'>a comment</p></div></div>";

let back: ReturnType<typeof vi.spyOn>;
let leave: ReturnType<typeof vi.spyOn>;

/** A person taps the Reel in the chat: the page changes its address and draws the player. */
function open(path: string, html = PLAYER, settings = {}): void {
  stop();
  window.happyDOM?.setURL?.('https://www.instagram.com/direct/inbox/');
  document.body.innerHTML = CHAT;
  start({ bundle: rules, settings, telemetry: false });
  history.pushState({}, '', '/direct/t/123/');
  document.body.innerHTML = html;
  history.pushState({}, '', path);
}

/** True when the page gets the gesture. */
const fire = (target: string, e: Event): boolean => document.querySelector(target)!.dispatchEvent(e);

function swipe(target: string, from = 500, to = 440): boolean {
  const touch = (type: string, clientY: number) =>
    fire(target, Object.assign(new Event(type, { bubbles: true, cancelable: true }), { touches: [{ clientX: 100, clientY }] }));
  touch('touchstart', from);
  return touch('touchmove', to);
}

beforeEach(() => {
  back = vi.spyOn(history, 'back').mockImplementation(() => {});
  leave = vi.spyOn(location, 'replace').mockImplementation(() => {});
});

afterEach(() => {
  vi.restoreAllMocks();
  stop();
  localStorage.clear();
});

describe.each(['/reel/Cabc123/', '/friend.name/reel/Cabc123/', '/friend.name/reel/Cabc123/?igsh=x', '/friend.name/p/Cabc123/'])(
  'A Reel from a message at %s',
  (path) => {
    it.each([
      ['a swipe', () => swipe('video')],
      ['a quick flick', () => swipe('video', 500, 200)],
      ['a swipe on the name', () => swipe('#name')],
      ['the wheel', () => fire('video', new WheelEvent('wheel', { deltaY: 100, bubbles: true, cancelable: true }))],
      ['a key', () => fire('video', new KeyboardEvent('keydown', { key: 'ArrowDown', bubbles: true, cancelable: true }))],
    ])('%s goes back to the chat', (_name, gesture) => {
      open(path);
      expect(gesture()).toBe(false);
      expect(back).toHaveBeenCalledTimes(1);
    });

    it('its comments scroll, and a tap reaches the page', () => {
      open(path, PLAYER + COMMENTS);
      Object.defineProperties(document.getElementById('list')!, { scrollHeight: { value: 1000 }, clientHeight: { value: 400 } });
      expect(swipe('#comment')).toBe(true);
      expect(fire('#name', new MouseEvent('click', { bubbles: true, cancelable: true }))).toBe(true);
      expect(back).not.toHaveBeenCalled();
    });

    it('it opens also with DMs Only', () => {
      open(path, PLAYER, { 'instagram.dms-only': true });
      expect(leave).not.toHaveBeenCalled();
    });
  },
);

describe('The player gets no swipe to the next Reel', () => {
  /** What the player hears while a finger goes from 500 to `end`, in the order of a browser. */
  function heard(target: string, end: number, x = 100): string[] {
    const got: string[] = [];
    for (const type of ['pointermove', 'pointerup', 'pointercancel']) {
      document.querySelector('main')!.addEventListener(type, () => got.push(type));
    }
    const pointer = (type: string, clientX: number, clientY: number) =>
      fire(target, new PointerEvent(type, { bubbles: true, cancelable: true, pointerType: 'touch', clientX, clientY }));
    const touch = (type: string, clientX: number, clientY: number) =>
      fire(target, Object.assign(new Event(type, { bubbles: true, cancelable: true }), { touches: [{ clientX, clientY }] }));
    pointer('pointerdown', 100, 500);
    touch('touchstart', 100, 500);
    for (const part of [0.5, 1]) {
      pointer('pointermove', 100 + (x - 100) * part, 500 + (end - 500) * part);
      touch('touchmove', 100 + (x - 100) * part, 500 + (end - 500) * part);
    }
    pointer('pointerup', x, end);
    return got;
  }

  it.each([['up', 200], ['down', 800]])('a swipe %s: the player hears a short move, and that it is over', (_name, end) => {
    open('/reel/Cabc123/');
    expect(heard('video', end)).toEqual(['pointermove', 'pointercancel']);
    expect(back).toHaveBeenCalledTimes(1);
  });

  // The player takes a press that ends with no move for a tap: each swipe on the Reels tab turned the sound on or off.
  it.each([['up', 200, 490], ['down', 800, 510]])('a swipe %s is no tap, and the move is too short for the next Reel', (_name, end, y) => {
    open('/reel/Cabc123/');
    const moves: number[] = [];
    document.querySelector('main')!.addEventListener('pointermove', (e) => moves.push((e as PointerEvent).clientY));
    heard('video', end);
    expect(moves).toEqual([y]);
  });

  it('the page before is no Reel: the rest of the swipe moves nothing', () => {
    back.mockImplementation(() => history.replaceState({}, '', '/direct/t/123/')); // the chat is back at once
    open('/reel/Cabc123/');
    const got = heard('video', 200);
    expect(got.slice(0, 2)).toEqual(['pointermove', 'pointercancel']);
    expect(got.filter((type) => type === 'pointercancel')).toHaveLength(1);
  });

  it('a tap with a little movement stays a tap', () => {
    open('/reel/Cabc123/');
    expect(heard('video', 496)).toEqual(['pointerup']);
    expect(back).not.toHaveBeenCalled();
  });

  it('a finger to the side still moves the bar of the video', () => {
    open('/reel/Cabc123/');
    expect(heard('video', 505, 300)).toEqual(['pointermove', 'pointermove', 'pointerup']);
    expect(back).not.toHaveBeenCalled();
  });

  // The title of a sheet does not scroll, so the browser does not take the finger, and the player behind it got the
  // whole swipe when the sheet is a part of the player. A finger that goes down can close the sheet.
  describe('the title of a sheet that is a part of the player', () => {
    const TITLE = COMMENTS.replace('<div id', "<h1 id='title'>Comments</h1><div id");
    const sheet = (html = TITLE) => {
      open('/reel/Cabc123/');
      document.querySelector('main')!.insertAdjacentHTML('beforeend', html);
      const list = document.getElementById('list');
      if (list) Object.defineProperties(list, { scrollHeight: { value: 1000 }, clientHeight: { value: 400 } });
    };

    it('a swipe up: the player hears a short move, and that it is over', () => {
      sheet();
      expect(heard('#title', 200)).toEqual(['pointermove', 'pointercancel']);
      expect(back).not.toHaveBeenCalled();
    });

    it('over a post there is no next item: the sheet hears all of it', () => {
      open('/p/Cabc123/', POST);
      document.querySelector('main')!.insertAdjacentHTML('beforeend', TITLE);
      expect(heard('#title', 200)).toEqual(['pointermove', 'pointermove', 'pointerup']);
    });

    it('two comments with nothing to scroll: as the title', () => {
      sheet("<div role='dialog'><p id='title'>a comment</p></div>");
      expect(heard('#title', 200)).toEqual(['pointermove', 'pointercancel']);
    });

    it.each([['a swipe down', 800, 100], ['a tap', 500, 100], ['a finger to the side', 495, 300]])(
      '%s: the sheet hears all of it',
      (_name, end, x) => {
        sheet();
        expect(heard('#title', end, x)).toEqual(['pointermove', 'pointermove', 'pointerup']);
        expect(back).not.toHaveBeenCalled();
      },
    );
  });

  it('a list of comments still hears the finger', () => {
    open('/reel/Cabc123/', PLAYER);
    document.querySelector('main')!.insertAdjacentHTML('beforeend', COMMENTS);
    expect(heard('#comment', 440)).toContain('pointermove');
  });
});

describe('The address says that the player went on', () => {
  // The end of the video, a button "next", a swipe before the video is there: no gesture says it, the address does.
  it.each([
    ['/reel/Cabc123/', '/reel/Cnext99/'],
    ['/friend.name/reel/Cabc123/', '/reel/Cnext99/'],
    ['/friend.name/reel/Cabc123/', '/other.name/reel/Cnext99/'],
  ])('from %s to %s goes back to the chat', (path, next) => {
    open(path);
    history.replaceState(history.state, '', next);
    expect(back).toHaveBeenCalledTimes(1);
  });

  it.each([
    ['the short address of the same Reel', '/friend.name/reel/Cabc123/', '/reel/Cabc123/'],
    ['the next photo of the same post', '/p/Cabc123/', '/p/Cabc123/?img_index=2'],
    ['the comments of the same Reel', '/reel/Cabc123/', '/reel/Cabc123/comments/'],
  ])('%s is no next Reel', (_name, path, same) => {
    open(path);
    history.replaceState(history.state, '', same);
    expect(back).not.toHaveBeenCalled();
  });

  it('a person can open another post from a post, and the profile of the owner', () => {
    open('/p/Cabc123/', POST);
    history.pushState({}, '', '/p/Cother1/');
    history.pushState({}, '', '/friend.name/');
    history.replaceState({}, '', '/friend.name/?hl=en');
    history.pushState({}, '', '/friend.name/reel/Cthird1/');
    expect(back).not.toHaveBeenCalled();
    expect(leave).not.toHaveBeenCalled();
  });
});

describe('The other addresses of one video', () => {
  const swipes = (path: string, settings = {}): number => {
    open(path, PLAYER, settings);
    swipe('video');
    return back.mock.calls.length;
  };

  it.each(['/tv/Cabc123/', '/friend.name/tv/Cabc123/', '/feature/Cabc123/', '/video/Cabc123/'])(
    '%s: a swipe goes back to the chat, and so does the next video',
    (path) => {
      expect(swipes(path)).toBe(1);
      history.replaceState(history.state, '', path.replace('Cabc123', 'Cnext99'));
      expect(back).toHaveBeenCalledTimes(2);
    },
  );

  // Block Reels off. With that switch on: "A Reel of a friend at /reels/<id>/, with Block Reels on".
  const REELS_ON = { 'instagram.reels-route': false, 'instagram.reels-tab': false };

  it('/reels/<id>/ with Block Reels off: a swipe goes back to the chat', () => {
    expect(swipes('/reels/Cabc123/', REELS_ON)).toBe(1);
    expect(swipes('/reels/Cabc123/', { ...REELS_ON, 'instagram.isolated-player': false })).toBe(1); // no second one
    expect(swipes('/reels/audio/123/', REELS_ON)).toBe(1); // a list of Reels with one sound is no Reel
  });

  // With DMs Only on, such a link opened the inbox, and only /reel/<id>/ and /p/<id>/ opened the video.
  describe('with DMs Only on', () => {
    const DMS_ONLY = { 'instagram.dms-only': true };
    const opens = (path: string, settings = {}): boolean => {
      open(path, PLAYER, { ...DMS_ONLY, ...settings });
      return leave.mock.calls.length === 0;
    };

    it.each(['/tv/Cabc123/', '/friend.name/tv/Cabc123/', '/feature/Cabc123/', '/video/Cabc123/?igsh=x'])(
      '%s opens, and a swipe goes back to the chat',
      (path) => {
        expect(opens(path)).toBe(true);
        swipe('video');
        expect(back).toHaveBeenCalledTimes(1);
      },
    );

    it('/reels/<id>/ opens when Block Reels is off, and a swipe goes back to the chat', () => {
      expect(opens('/reels/Cabc123/', REELS_ON)).toBe(true);
      swipe('video');
      expect(back).toHaveBeenCalledTimes(1);
    });

    it.each(['/', '/reels/', '/reels/audio/123/', '/explore/', '/friend.name/', '/tv/', '/video/'])(
      '%s still goes to the inbox',
      (path) => {
        expect(opens(path, { ...REELS_ON, 'instagram.explore-route': false })).toBe(false);
        expect(leave).toHaveBeenCalledWith('/direct/inbox/');
      },
    );

    // "One video at a time" is off: nothing stops the swipe, and the address of the next video comes.
    it.each(['/reel/Cabc123/', '/reels/Cabc123/', '/tv/Cabc123/'])('from %s the player does not get to the next video', (path) => {
      expect(opens(path, { ...REELS_ON, 'instagram.isolated-player': false })).toBe(true);
      history.replaceState(history.state, '', `${path}?img_index=2`);
      expect(leave).not.toHaveBeenCalled();
      history.replaceState(history.state, '', path.replace('Cabc123', 'Cnext99'));
      expect(leave).toHaveBeenCalledWith('/direct/inbox/');
    });
  });

  it('a list of Reels with one sound scrolls, also when its address changes', () => {
    open('/reels/audio/123/', '<main><p>one sound</p></main>', REELS_ON);
    history.replaceState(history.state, '', '/reels/audio/123/?hl=en');
    expect(swipe('main')).toBe(true);
    expect(back).not.toHaveBeenCalled();
  });
});

// Instagram opens the tab at /reels/ and then puts the address of the Reel on the screen in its place.
describe('The Reels tab, for a person who switched Block Reels off', () => {
  const REELS_ON = { 'instagram.reels-route': false, 'instagram.reels-tab': false };

  /** The tab with its first Reel. */
  function openTab(settings = {}): void {
    open('/reels/', PLAYER, { ...REELS_ON, ...settings });
    history.replaceState(history.state, '', '/reels/Cone111/');
  }

  const wheel = (deltaY: number) => fire('video', new WheelEvent('wheel', { deltaY, bubbles: true, cancelable: true }));
  const key = (name: string) => fire('video', new KeyboardEvent('keydown', { key: name, bubbles: true, cancelable: true }));
  const GESTURES: Array<[string, () => boolean]> = [
    ['a swipe up', () => swipe('video')],
    ['a quick flick', () => swipe('video', 500, 200)],
    ['a swipe down', () => swipe('video', 200, 500)],
    ['a swipe on the name', () => swipe('#name')],
    ['the wheel', () => wheel(100)],
    ['the arrow key', () => key('ArrowDown')],
    ['the space bar', () => key(' ')],
    ['the End key', () => key('End')], // on an iPad the tab is a list that scrolls, and this went to its end
  ];

  it.each(GESTURES)('%s stays on the first Reel, each time, and does not leave the tab', (_name, gesture) => {
    openTab();
    for (let i = 0; i < 3; i++) expect(gesture()).toBe(false);
    expect(back).not.toHaveBeenCalled();
  });

  it.each(['/reels/', '/reels', '/reels/?next=x'])('the same at %s, before the address of the first Reel comes', (path) => {
    open(path, PLAYER, REELS_ON);
    expect(swipe('video')).toBe(false);
    document.body.innerHTML = '<main><p id="wait">no Reel yet</p></main>';
    expect(swipe('#wait')).toBe(false);
    expect(back).not.toHaveBeenCalled();
  });

  // On an iPad, Instagram shows two arrows beside the Reel: the one before and the next one.
  it('the arrows to the other Reels are hidden, and they come back with the switch off', () => {
    const arrows = () => {
      document.querySelector('main')!.insertAdjacentHTML('beforeend', "<div role='toolbar'><button>next</button></div>");
      return getComputedStyle(document.querySelector("[role='toolbar']")!).display !== 'none';
    };
    open('/reels/', PLAYER, REELS_ON);
    expect(arrows()).toBe(false);
    openTab();
    expect(arrows()).toBe(false);
    open('/reels/Csent11/', PLAYER, REELS_ON);
    expect(arrows()).toBe(false);
    openTab({ 'instagram.isolated-player': false });
    expect(arrows()).toBe(true);
    open('/friend.name/', PLAYER, REELS_ON);
    expect(arrows()).toBe(true);
  });

  it('the player hears a short move, and that the swipe is over', () => {
    openTab();
    const got: string[] = [];
    for (const type of ['pointermove', 'pointerup', 'pointercancel']) {
      document.querySelector('main')!.addEventListener(type, () => got.push(type));
    }
    const pointer = (type: string, clientY: number) =>
      fire('video', new PointerEvent(type, { bubbles: true, cancelable: true, pointerType: 'touch', clientX: 100, clientY }));
    swipe('video', 500, 495);
    for (const y of [400, 200]) pointer('pointermove', y);
    pointer('pointerup', 200);
    expect(got).toEqual(['pointermove', 'pointercancel']);
  });

  it('at its end the Reel starts again', () => {
    openTab();
    document.querySelector('video')!.dispatchEvent(new Event('timeupdate')); // it plays
    expect(document.querySelector('video')!.loop).toBe(true);
  });

  it('an address that changes with no gesture does not leave the tab, and the next swipe stays too', () => {
    openTab();
    history.replaceState(history.state, '', '/reels/Ctwo222/');
    expect(swipe('video')).toBe(false);
    expect(back).not.toHaveBeenCalled();
  });

  it('its comments scroll, and a tap reaches the page', () => {
    openTab();
    document.querySelector('main')!.insertAdjacentHTML('beforeend', COMMENTS);
    Object.defineProperties(document.getElementById('list')!, { scrollHeight: { value: 1000 }, clientHeight: { value: 400 } });
    expect(swipe('#comment')).toBe(true);
    expect(fire('#name', new MouseEvent('click', { bubbles: true, cancelable: true }))).toBe(true);
  });

  it('a page of comments at an address of its own scrolls, and does not leave the tab', () => {
    openTab();
    document.body.innerHTML = "<main><p id='comment'>a comment</p></main>";
    history.replaceState(history.state, '', '/reels/Cone111/comments/');
    expect(swipe('#comment')).toBe(true);
    expect(back).not.toHaveBeenCalled();
    document.body.innerHTML = PLAYER;
    history.replaceState(history.state, '', '/reels/Cone111/');
    expect(swipe('video')).toBe(false);
    expect(back).not.toHaveBeenCalled();
  });

  it('the way back to the tab, from a profile that was opened there', () => {
    openTab();
    history.pushState({}, '', '/friend.name/');
    history.pushState({}, '', '/reels/Cone111/');
    expect(swipe('video')).toBe(false);
    expect(back).not.toHaveBeenCalled();
  });

  // iOS ends the page or the app in the background, and then the same address loads again. WebKit brings back no
  // history.state then (seen in WKWebView.interactionState), so nothing in the step of the history can tell.
  describe('the page loads again in the middle of the tab', () => {
    const loadAgain = () => {
      stop();
      Object.getPrototypeOf(history).replaceState.call(history, null, ''); // not through the engine
      start({ bundle: rules, settings: REELS_ON, telemetry: false });
    };

    it.each(GESTURES)('%s stays on the Reel, and does not leave the tab', (_name, gesture) => {
      openTab();
      loadAgain();
      expect(gesture()).toBe(false);
      expect(back).not.toHaveBeenCalled();
    });

    it('also after another Reel took its place, and after a second time', () => {
      openTab();
      history.replaceState({}, '', '/reels/Ctwo222/');
      loadAgain();
      loadAgain();
      swipe('video');
      expect(back).not.toHaveBeenCalled();
    });

    it('the state of the page stays as the page wrote it', () => {
      openTab();
      history.replaceState({ page: 1 }, '', '/reels/Ctwo222/');
      expect(history.state).toEqual({ page: 1 });
    });

    it('a Reel in a chat that loads again still goes back', () => {
      openTab();
      history.pushState({}, '', '/direct/t/123/');
      history.pushState({}, '', '/reels/Csent11/');
      loadAgain();
      swipe('video');
      expect(back).toHaveBeenCalledTimes(1);
    });

    it('a site that may not store anything: the tab works', () => {
      vi.spyOn(window, 'localStorage', 'get').mockImplementation(() => {
        throw new DOMException('no storage', 'SecurityError');
      });
      openTab();
      expect(swipe('video')).toBe(false);
      expect(back).not.toHaveBeenCalled();
    });
  });

  it('the same Reel, sent in a chat, goes back', () => {
    openTab();
    history.pushState({}, '', '/direct/t/123/');
    history.pushState({}, '', '/reel/Cone111/');
    swipe('video');
    expect(back).toHaveBeenCalledTimes(1);
  });

  it('a Reel in a chat still goes back, also right after the tab, and the tab stays right after that Reel', () => {
    openTab();
    history.pushState({}, '', '/reel/Csent11/');
    swipe('video');
    expect(back).toHaveBeenCalledTimes(1);
    history.pushState({}, '', '/reels/');
    history.replaceState({}, '', '/reels/Cnew333/');
    swipe('video');
    expect(back).toHaveBeenCalledTimes(1);
  });

  it('it scrolls as before when "One video at a time" is off', () => {
    openTab({ 'instagram.isolated-player': false });
    for (const id of ['Cone111', 'Ctwo222', 'Cthree3']) {
      history.replaceState(history.state, '', `/reels/${id}/`);
      for (const [, gesture] of GESTURES) expect(gesture()).toBe(true);
    }
    expect(back).not.toHaveBeenCalled();
  });
});

// A friend can send a Reel as /reels/<id>/ too. Block Reels sent it to the home page, because the Reels tab shows its Reels
// at the same addresses: it opens at /reels/, and then the address of a Reel takes the place of that one.
describe('A Reel of a friend at /reels/<id>/, with Block Reels on', () => {
  const SENT = '/reels/Cabc123/';
  const ONE_VIDEO_OFF = { 'instagram.isolated-player': false };
  const DMS_ONLY = { 'instagram.dms-only': true };

  /** A step back or forward. */
  const pop = (path: string): void => {
    Object.getPrototypeOf(history).replaceState.call(history, null, '', path); // not through the engine
    dispatchEvent(new PopStateEvent('popstate'));
  };

  /** The page loads: a link that opens with a load, a new load, or iOS that ended the app. Only the address is left. */
  function load(path: string, settings = {}): void {
    stop();
    pop(path);
    document.body.innerHTML = PLAYER;
    start({ bundle: rules, settings, telemetry: false });
  }
  const arrowsAreHidden = (): boolean => {
    document.querySelector('main')!.insertAdjacentHTML('beforeend', "<div role='toolbar'><button>next</button></div>");
    return getComputedStyle(document.querySelector("[role='toolbar']")!).display === 'none';
  };

  describe.each([
    ['the normal switches', {}],
    ['"One video at a time" off', ONE_VIDEO_OFF],
    ['DMs Only on', DMS_ONLY],
    ['DMs Only on and "One video at a time" off', { ...DMS_ONLY, ...ONE_VIDEO_OFF }],
  ])('%s', (_name, settings) => {
    it.each([SENT, '/reels/Cabc123', '/reels/Cabc123/?igsh=x'])('%s opens from a chat, and after a load', (path) => {
      open(path, PLAYER, settings);
      load(path, settings);
      expect(leave).not.toHaveBeenCalled();
      expect(back).not.toHaveBeenCalled();
    });

    it.each([
      ['a swipe', () => swipe('video')],
      ['the wheel', () => fire('video', new WheelEvent('wheel', { deltaY: 100, bubbles: true, cancelable: true }))],
      ['a key', () => fire('video', new KeyboardEvent('keydown', { key: 'ArrowDown', bubbles: true, cancelable: true }))],
    ])('%s goes back to the chat', (_gesture, gesture) => {
      open(SENT, PLAYER, settings);
      expect(gesture()).toBe(false);
      expect(back).toHaveBeenCalledTimes(1);
      expect(leave).not.toHaveBeenCalled();
    });

    // Also a link to a Reel that is gone: Instagram shows another Reel then, and puts its address there.
    it('the next Reel goes back to the chat, and it does not open when the page loads again or comes back', () => {
      open(SENT, PLAYER, settings);
      history.replaceState({}, '', '/reels/Cnext99/');
      expect(back).toHaveBeenCalledTimes(1);
      pop('/direct/t/123/');
      pop('/reels/Cnext99/');
      expect(leave).toHaveBeenCalledWith('/');
      leave.mockClear();
      load('/reels/Cnext99/', settings);
      expect(leave).toHaveBeenCalledWith('/');
    });

    it('with no step before it: the next Reel and a swipe go to the home page', () => {
      vi.spyOn(history, 'length', 'get').mockReturnValue(1);
      load(SENT, settings);
      swipe('video');
      expect(leave.mock.calls).toEqual([['/']]);
      history.replaceState({}, '', '/reels/Cnext99/');
      expect(leave.mock.calls).toEqual([['/'], ['/']]);
      expect(back).not.toHaveBeenCalled();
    });

    it('the arrows to the other Reels are hidden', () => {
      open(SENT, PLAYER, settings);
      expect(arrowsAreHidden()).toBe(true);
    });

    it.each(['/reels/', '/reels', '/reels/?next=x', '/reels/audio/123/', '/reels/video/123/'])('%s stays blocked', (path) => {
      open(path, PLAYER, settings);
      expect(leave).toHaveBeenCalledWith('/');
      leave.mockClear();
      load(path, settings);
      expect(leave).toHaveBeenCalledWith('/');
    });

    it('the Reels of the tab stay blocked: the block is slow, a new load, iOS ended the app', () => {
      open('/reels/', PLAYER, settings);
      for (const id of ['Cone111', 'Ctwo222']) {
        leave.mockClear();
        history.replaceState({}, '', `/reels/${id}/`);
        expect(leave).toHaveBeenCalledWith('/');
        expect(swipe('video')).toBe(false); // the tab is still on the screen, and it stays on its Reel
      }
      expect(back).not.toHaveBeenCalled();
      leave.mockClear();
      load('/reels/Ctwo222/', settings);
      expect(leave).toHaveBeenCalledWith('/');
    });

    it('the tab that loads stays blocked too, and so does the way back to its Reel', () => {
      load('/reels/', settings);
      history.replaceState({}, '', '/reels/Cone111/');
      expect(leave).toHaveBeenCalledTimes(2);
      pop('/direct/t/123/');
      pop('/reels/Cone111/');
      expect(leave).toHaveBeenCalledTimes(3);
      expect(back).not.toHaveBeenCalled();
    });

    it('the tab from a sent Reel stays blocked', () => {
      open(SENT, PLAYER, settings);
      history.pushState({}, '', '/reels/');
      expect(leave).toHaveBeenCalledWith('/');
      history.replaceState({}, '', '/reels/Cone111/');
      leave.mockClear();
      load('/reels/Cone111/', settings);
      expect(leave).toHaveBeenCalledWith('/');
    });
  });

  it.each(['/', '/?variant=following', '/explore/', '/explore/search/', '/p/Cother1/', '/reel/Cother1/', SENT])(
    'a Reel that opens from %s stays blocked: it is in a row of Reels or leads on',
    (from) => {
      open(from, PLAYER, { 'instagram.explore-route': false });
      history.pushState({}, '', '/reels/Cone111/');
      expect(leave).toHaveBeenCalledWith('/');
    },
  );

  it('two links, one after the other, and the way back to a sent Reel', () => {
    open(SENT);
    pop('/direct/t/123/');
    history.pushState({}, '', '/reels/Csecond/');
    history.pushState({}, '', '/');
    pop('/reels/Csecond/');
    expect(leave).not.toHaveBeenCalled();
    swipe('video');
    expect(back).toHaveBeenCalledTimes(1);
  });

  // The player can still be on the screen after the step back. A second quick swipe moved it on, and the next Reel took the
  // place of the chat.
  it.each([[SENT, {}], [SENT, DMS_ONLY], ['/reel/Cabc123/', {}]])('from %s, two quick swipes: the chat comes back', (path, settings) => {
    open(path, PLAYER, settings);
    swipe('video');
    pop('/direct/t/123/');
    history.replaceState({}, '', path.replace('Cabc123', 'Cnext99'));
    expect(leave.mock.calls).toEqual([['/direct/t/123/']]);
    expect(swipe('video')).toBe(false); // until the chat is there, the player stays on that Reel
    expect(back).toHaveBeenCalledTimes(1);
  });

  it('after a step back, the chat changes its address, and the next link opens', () => {
    open(SENT);
    pop('/direct/t/123/');
    history.replaceState({}, '', '/direct/t/123/?x=1');
    history.pushState({}, '', '/reels/Csecond/');
    history.replaceState({}, '', '/reels/Csecond/?igsh=x');
    expect(leave).not.toHaveBeenCalled();
    expect(back).not.toHaveBeenCalled();
  });

  it('a friend sends the Reel that was the next one before: it opens, and it comes back when the page loads again', () => {
    open(SENT);
    history.replaceState({}, '', '/reels/Cnext99/');
    pop('/direct/t/123/');
    history.pushState({}, '', '/reels/Cnext99/');
    load('/reels/Cnext99/');
    expect(leave).not.toHaveBeenCalled();
  });

  it('a Reel that the tab showed before opens when a friend sends it', () => {
    open('/reels/');
    history.replaceState({}, '', '/reels/Cone111/');
    leave.mockClear();
    history.replaceState({}, '', '/direct/t/123/');
    history.pushState({}, '', '/reels/Cone111/');
    load('/direct/t/123/');
    load('/reels/Cone111/');
    expect(leave).not.toHaveBeenCalled();
  });

  // The rule for the row of Reels took the whole chat with it: see probe/feed.spec.ts, this test page cannot read it.
  it('the link stays in the chat, and the link to the tab does not', () => {
    open('/direct/t/123/', "<div><a role='link' href='/reels/Cabc123/' id='sent'>a Reel</a></div><nav><a role='link' href='/reels/' id='tab'>Reels</a></nav>");
    __internal.sweepDom();
    expect(document.getElementById('sent')).not.toBeNull();
    expect(document.getElementById('tab')).toBeNull();
    history.pushState({}, '', '/');
    document.body.innerHTML = "<div><a role='link' href='/reels/Cabc123/' id='row'>a Reel</a></div>";
    __internal.sweepDom();
    expect(document.getElementById('row')).toBeNull();
  });

  it('its comments open and scroll', () => {
    open(SENT, PLAYER + COMMENTS);
    Object.defineProperties(document.getElementById('list')!, { scrollHeight: { value: 1000 }, clientHeight: { value: 400 } });
    expect(swipe('#comment')).toBe(true);
    history.pushState({}, '', '/reels/Cabc123/comments/');
    history.pushState({}, '', SENT);
    expect(leave).not.toHaveBeenCalled();
    expect(back).not.toHaveBeenCalled();
  });

  // At document-start Chrome has no root element yet, and the isolation cannot write its style: the block comes first.
  it.each(['/reels/', '/reels/audio/123/'])('%s is blocked before the page has a root element', (path) => {
    stop();
    pop(path);
    const none = { value: null, configurable: true };
    Object.defineProperties(document, { documentElement: none, head: none });
    try {
      start({ bundle: rules, settings: {}, telemetry: false });
    } catch {
      /* only the block counts here */
    } finally {
      Reflect.deleteProperty(document, 'documentElement');
      Reflect.deleteProperty(document, 'head');
    }
    expect(leave).toHaveBeenCalledWith('/');
  });

  // On Android the engine starts a moment after the page. The address of the load tells where the page began.
  it('the tab was faster than the engine: blocked', () => {
    vi.spyOn(performance, 'getEntriesByType').mockReturnValue([{ name: 'https://www.instagram.com/reels/' }] as never);
    load('/reels/Cone111/');
    expect(leave).toHaveBeenCalledWith('/');
  });
});
