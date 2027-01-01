/**
 * Reported fault: a video of TikTok that a friend sent leads on to other videos. Seen on www.tiktok.com with a phone
 * profile and no account (December 2026), at /@<name>/video/<id>:
 * 1. A swipe, the wheel or a key moves the page down to "You may like", a long list of other videos.
 * 2. At the end of the video, other videos start in its place, and the address stays the same.
 * The only <article> on that page is the text of the video, and a photo post has no <video>.
 */

import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { start, stop } from '../src/engine.js';
import type { RuleBundle } from '../src/types.js';

const rules = JSON.parse(readFileSync(join(import.meta.dirname, '..', '..', 'rules/tiktok.json'), 'utf8')) as RuleBundle;

const TEXT = "<article><p id='text'>the text of the video</p></article>";
const BELOW = "<section id='below'><a href='/@other/video/7999'>You may like</a></section>";
const VIDEO = `<main><video></video>${TEXT}${BELOW}</main>`;
const PHOTOS = `<main><img><audio></audio>${TEXT}${BELOW}</main>`;
const COMMENTS = "<div id='list' style='overflow-y: auto'><p id='comment'>a comment</p></div>";

let back: ReturnType<typeof vi.spyOn>;
let leave: ReturnType<typeof vi.spyOn>;

function open(path: string, html: string, settings = {}): void {
  stop();
  window.happyDOM?.setURL?.('https://www.tiktok.com/following');
  document.body.innerHTML = '<main><p>a chat</p></main>';
  start({ bundle: rules, settings, telemetry: false });
  history.pushState({}, '', '/messages');
  document.body.innerHTML = html;
  history.pushState({}, '', path);
}

/** True when the page gets the gesture. */
const fire = (target: string, e: Event): boolean => document.querySelector(target)!.dispatchEvent(e);

/** A finger moves from (200, 500) by so many pixels. */
function swipe(target: string, x: number, y: number): boolean {
  const touch = (type: string, clientX: number, clientY: number) =>
    fire(target, Object.assign(new Event(type, { bubbles: true, cancelable: true }), { touches: [{ clientX, clientY }] }));
  touch('touchstart', 200, 500);
  return touch('touchmove', 200 + x, 500 + y);
}

const wheel = (target: string) => fire(target, new WheelEvent('wheel', { deltaY: 100, bubbles: true, cancelable: true }));
const key = (target: string, name: string) =>
  fire(target, new KeyboardEvent('keydown', { key: name, bubbles: true, cancelable: true }));

beforeEach(() => {
  back = vi.spyOn(history, 'back').mockImplementation(() => {});
  leave = vi.spyOn(location, 'replace').mockImplementation(() => {});
});

afterEach(() => {
  vi.restoreAllMocks();
  stop();
});

describe.each([
  ['a video', '/@friend.name/video/7106594312292453675', VIDEO, 'video'],
  ['a video from a share link', '/@/video/7106594312292453675?_r=1&_t=x', VIDEO, 'video'],
  ['a photo post', '/@friend.name/photo/7106594312292453675', PHOTOS, 'img'],
])('%s that a friend sent (%s)', (_name, path, html, item) => {
  it.each([
    ['a swipe', () => swipe(item, 0, -60)],
    ['a quick flick', () => swipe(item, 0, -300)],
    ['a swipe on the text', () => swipe('#text', 0, -60)],
    ['a swipe on the videos below', () => swipe('#below', 0, -60)],
    ['the wheel', () => wheel(item)],
    ['the arrow key', () => key(item, 'ArrowDown')],
    ['the space bar', () => key(item, ' ')],
  ])('%s goes back to the chat', (_gesture, gesture) => {
    open(path, html);
    expect(gesture()).toBe(false);
    expect(back).toHaveBeenCalledTimes(1);
  });

  it('a finger to the side stays with the page: the next photo, the bar of the video', () => {
    open(path, html);
    expect(swipe(item, 150, 40)).toBe(true);
    expect(back).not.toHaveBeenCalled();
  });

  it('its comments scroll, and a tap reaches the page', () => {
    open(path, html + COMMENTS);
    Object.defineProperties(document.getElementById('list')!, { scrollHeight: { value: 1000 }, clientHeight: { value: 400 } });
    expect(swipe('#comment', 0, -60)).toBe(true);
    expect(fire('#text', new MouseEvent('click', { bubbles: true, cancelable: true }))).toBe(true);
    expect(back).not.toHaveBeenCalled();
  });

  it('it opens also with DMs Only', () => {
    open(path, html, { 'tiktok.dms-only': true });
    expect(leave).not.toHaveBeenCalled();
  });

  it('nothing is held when the switch "One video at a time" is off', () => {
    open(path, html, { 'tiktok.isolated-player': false });
    expect(swipe(item, 0, -300)).toBe(true);
    expect(back).not.toHaveBeenCalled();
  });
});

// The rows "You may like" began on the first screen, below the player: a swipe did not reach the rest, but a tap did.
// The bar "Search" lies over the lower edge of the video and names a search for more videos.
describe('The videos below', () => {
  const LISTS = `<div data-e2e='recommend-list-tab-container'>You may like</div>
    <ul data-e2e='recommend-list'><li><a href='/@other/video/7999'>other</a></li></ul>
    <div data-e2e='bottom-banner'>Watch on TikTok</div>
    <footer data-e2e='search-after-view-banner'>Search · water frog</footer>`;
  const shown = (path: string, settings = {}): string[] => {
    open(path, VIDEO + LISTS, settings);
    return [...document.querySelectorAll('[data-e2e], video, #text')]
      .filter((e) => getComputedStyle(e).display !== 'none')
      .map((e) => e.getAttribute('data-e2e') ?? e.localName);
  };
  const ALL = ['video', 'p', 'recommend-list-tab-container', 'recommend-list', 'bottom-banner', 'search-after-view-banner'];

  it.each(['/@friend.name/video/7106594312292453675', '/@/video/7106594312292453675?_r=1', '/@friend.name/photo/7106594312292453675'])(
    'are hidden at %s, and the video and its text stay',
    (path) => {
      expect(shown(path)).toEqual(['video', 'p']);
    },
  );

  it('are hidden no more on the page after it', () => {
    expect(shown('/@friend.name/video/7106594312292453675')).toEqual(['video', 'p']);
    history.pushState({}, '', '/@friend.name');
    expect(getComputedStyle(document.querySelector("[data-e2e='recommend-list']")!).display).not.toBe('none');
  });

  it('stay when the switch "One video at a time" is off', () => {
    expect(shown('/@friend.name/video/7106594312292453675', { 'tiktok.isolated-player': false })).toEqual(ALL);
  });
});

describe('The end of the video', () => {
  /** True when the browser starts it again at its end: then the player hears no end, and starts no other video. */
  const startsAgain = (selector: string): boolean => {
    document.querySelector(selector)!.dispatchEvent(new Event('timeupdate')); // it plays
    return (document.querySelector(selector) as HTMLMediaElement).loop;
  };

  it.each([
    ['the video', '/@friend.name/video/7106594312292453675', VIDEO, 'video'],
    ['the music of a photo post', '/@friend.name/photo/7106594312292453675', PHOTOS, 'audio'],
  ])('%s starts again', (_name, path, html, item) => {
    open(path, html);
    expect(startsAgain(item)).toBe(true);
    expect(back).not.toHaveBeenCalled();
  });

  it('on other pages the end stays the end', () => {
    open('/@friend.name', VIDEO);
    expect(startsAgain('video')).toBe(false);
  });
});

describe('The address says that the player went on', () => {
  it('to the next video: back to the chat', () => {
    open('/@friend.name/video/7106594312292453675', VIDEO);
    history.replaceState(history.state, '', '/@other/video/7999');
    expect(back).toHaveBeenCalledTimes(1);
  });

  it.each([
    ['the same video with another name', '/@new.name/video/7106594312292453675'],
    ['the same post as a video', '/@friend.name/video/7106594312292453675?lang=en'],
  ])('%s is no next video', (_name, same) => {
    open('/@friend.name/photo/7106594312292453675', PHOTOS);
    history.replaceState(history.state, '', same);
    expect(back).not.toHaveBeenCalled();
  });
});
