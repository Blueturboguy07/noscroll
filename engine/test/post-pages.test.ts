/**
 * Two reported faults on the page of a post.
 * 1. With Block Feed on, a post opened from a message was blank: the CSS hid every "main article", also away from
 *    the home page, although the rule counts on the home page only.
 * 2. Hashtags disappeared in the comments: the rule for the Explore tab took each link to /explore/.
 */

import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import { start, stop } from '../src/engine.js';
import type { RuleBundle } from '../src/types.js';

const rules = (service: string): RuleBundle =>
  JSON.parse(readFileSync(join(import.meta.dirname, '..', '..', `rules/${service}.json`), 'utf8')) as RuleBundle;

const POST = "<main><article id='post'><p>one post</p></article></main>";
const FEED = "<main><article id='feed'><p>a post of the feed</p></article></main>";

function open(url: string, html: string, settings = {}, service = 'instagram'): void {
  stop();
  window.happyDOM?.setURL?.(url);
  document.body.innerHTML = html;
  start({ bundle: rules(service), settings, telemetry: false });
}

/** The page changes its address and draws the new page. The CSS decides alone until the next sweep. */
function go(path: string, html: string): void {
  history.pushState({}, '', path);
  document.body.innerHTML = html;
}

const shows = (id: string): boolean => {
  const el = document.getElementById(id);
  return el !== null && getComputedStyle(el).display !== 'none';
};

afterEach(stop);

describe('Block Feed and one post', () => {
  const on = { 'instagram.feed': true };

  it('a post opened from a message shows', () => {
    open('https://www.instagram.com/direct/t/123/', '<main><p>a chat</p></main>', on);
    go('/p/Cabc123/', POST);
    expect(shows('post')).toBe(true);
  });

  it('a post that is loaded shows', () => {
    open('https://www.instagram.com/p/Cabc123/?img_index=1', POST, on);
    expect(shows('post')).toBe(true);
  });

  it.each(['/', '/?variant=following'])('the feed at %s stays hidden, before and after a post', (home) => {
    open(`https://www.instagram.com${home}`, FEED, on);
    expect(shows('feed')).toBe(false);
    go('/p/Cabc123/', POST);
    go(home, FEED);
    expect(shows('feed')).toBe(false);
  });

  it('the feed of Facebook at its second home address stays hidden', () => {
    open('https://m.facebook.com/home.php', "<div role='feed' id='feed'></div>", { 'facebook.feed': true }, 'facebook');
    expect(shows('feed')).toBe(false);
  });
});

describe('Block Explore and hashtags', () => {
  const COMMENT = "<p>nice <a role='link' id='tag' href='/explore/tags/art/'>#art</a></p>";
  const TAB = "<div><a role='link' id='tab' href='/explore/'>Explore</a></div>";

  it.each([
    ['a page of comments', `<main>${COMMENT}</main>`],
    ['a sheet of comments over a post', `${POST}<div role='dialog'>${COMMENT}</div>`],
  ])('a hashtag stays in %s, the Explore tab goes', (_name, html) => {
    open('https://www.instagram.com/p/Cabc123/comments/', html + TAB);
    expect(shows('tag')).toBe(true);
    expect(shows('tab')).toBe(false);
  });
});
