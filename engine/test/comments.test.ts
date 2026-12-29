/**
 * Reported fault: "when you open comments and want to scroll the comments it disappears". The stop for the next
 * Reel took each finger on a post, a Reel or their comments as a way to the next item, and went back.
 */

import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { start, stop } from '../src/engine.js';
import type { RuleBundle } from '../src/types.js';

const rules = (service: string): RuleBundle =>
  JSON.parse(readFileSync(join(import.meta.dirname, '..', '..', `rules/${service}.json`), 'utf8')) as RuleBundle;

const LIST = "<div id='list' style='overflow-y: auto'><p id='comment'>a comment</p></div>";
const SHEET = `<div role='dialog'>${LIST}<input id='field'></div>`;
const POST = "<main><article><video></video><p id='caption'>one post</p></article></main>";
const PLAYER = "<main><div id='player' style='overflow-y: scroll'><video></video><video></video></div></main>";

let back: ReturnType<typeof vi.spyOn>;

function open(url: string, html: string, service = 'instagram'): void {
  stop();
  window.happyDOM?.setURL?.(url);
  document.body.innerHTML = html;
  size('list', 100);
  back = vi.spyOn(history, 'back').mockImplementation(() => {});
  start({ bundle: rules(service), settings: {}, telemetry: false });
}

/** The test DOM has no layout: give a box a height and a place. */
function size(id: string, scrollTop: number): void {
  const el = document.getElementById(id);
  if (!el) return;
  Object.defineProperties(el, { scrollHeight: { value: 1000 }, clientHeight: { value: 400 } });
  el.scrollTop = scrollTop;
}

/** A finger goes up by 60 px. True when the page may scroll. */
function swipe(selector: string): boolean {
  const target = document.querySelector(selector)!;
  const send = (type: string, clientY: number): boolean => {
    const e = new Event(type, { bubbles: true, cancelable: true });
    Object.assign(e, { touches: [{ clientX: 100, clientY }] });
    return target.dispatchEvent(e);
  };
  send('touchstart', 500);
  return send('touchmove', 440);
}

afterEach(() => {
  vi.restoreAllMocks();
  stop();
});

describe('Comments stay open', () => {
  it.each([
    ['a sheet over a post, with its own address', '/p/Cabc123/comments/', POST + SHEET, '#comment'],
    ['a sheet over a post', '/p/Cabc123/', POST + SHEET, '#comment'],
    ['a sheet over a Reel', '/reel/Cabc123/', PLAYER + SHEET, '#comment'],
    ['a page of comments', '/p/Cabc123/comments/', `<main>${LIST}</main>`, '#comment'],
    ['the comments of a Reel, with their own address', '/reel/Cabc123/comments/?a=b', PLAYER + SHEET, '#comment'],
    ['the page of one post', '/p/Cabc123/', POST, '#caption'],
  ])('%s scrolls', (_name, path, html, target) => {
    open(`https://www.instagram.com${path}`, html);
    expect(swipe(target)).toBe(true);
    expect(back).not.toHaveBeenCalled();
  });

  it('a person can type a comment on a post', () => {
    open('https://www.instagram.com/reel/Cabc123/', PLAYER + SHEET);
    const key = new KeyboardEvent('keydown', { key: ' ', bubbles: true, cancelable: true });
    expect(document.getElementById('field')!.dispatchEvent(key)).toBe(true);
    expect(back).not.toHaveBeenCalled();
  });

  // No other service has a stop for the next item, and no rule takes a sheet away.
  it.each([
    ['youtube', 'https://m.youtube.com/watch?v=abc'],
    ['tiktok', 'https://www.tiktok.com/@someone/video/123'],
    ['facebook', 'https://m.facebook.com/story.php?id=1'],
    ['x', 'https://x.com/someone/status/123'],
    ['reddit', 'https://www.reddit.com/r/test/comments/abc/title/'],
    ['linkedin', 'https://www.linkedin.com/feed/update/urn:li:activity:1/'],
    ['snapchat', 'https://www.snapchat.com/add/someone'],
  ])('%s has no stop on its comments', (service, url) => {
    open(url, POST + SHEET, service);
    expect(swipe('#comment')).toBe(true);
    expect(back).not.toHaveBeenCalled();
    expect(document.querySelector("[role='dialog'] #comment")).not.toBeNull();
  });
});

describe('There is still no way to the next item', () => {
  it('a swipe on a Reel goes back', () => {
    open('https://www.instagram.com/reel/Cabc123/', PLAYER);
    expect(swipe('video')).toBe(false);
    expect(back).toHaveBeenCalledTimes(1);
  });

  it('a swipe on a list of posts goes back', () => {
    open('https://www.instagram.com/p/Cabc123/', POST + POST);
    expect(swipe('#caption')).toBe(false);
    expect(back).toHaveBeenCalledTimes(1);
  });

  it('comments at their end do not move the Reel behind them', () => {
    open('https://www.instagram.com/reel/Cabc123/', PLAYER);
    document.querySelector('#player')!.insertAdjacentHTML('beforeend', SHEET);
    size('player', 0);
    size('list', 100);
    expect(swipe('#comment')).toBe(true);
    document.getElementById('list')!.scrollTop = 600;
    expect(swipe('#comment')).toBe(false);
    expect(back).not.toHaveBeenCalled();
  });
});
