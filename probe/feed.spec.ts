import { expect, test, type Page } from '@playwright/test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

const read = (path: string) => readFileSync(join(import.meta.dirname, '..', path), 'utf8');
const bundle = JSON.parse(read('rules/instagram.json'));
const engine = read(process.env.NOSCROLL_ENGINE ?? 'engine/dist/noscroll.js');
const tray = '<section><div><a href="/reels/1">Reels</a></div></section>';
const feed = `<main><section><article>A</article>${tray}<article>B</article></section></main>`;

async function open(page: Page, settings = {}, login = false, rules = bundle, signIn = '<main>Sign in</main>', path = '/accounts/login/', home = feed) {
  await page.route('**/*', route => route.fulfill({
    contentType: 'text/html', body: login ? signIn : home,
  }));
  await page.addInitScript({ content: `window.__NOSCROLL_CONFIG=${JSON.stringify({ bundle: rules, settings })};\n${engine}` });
  await page.goto('https://www.instagram.com/' + (login ? path.slice(1) : ''));
}

for (const block of [false, true]) {
  for (const reels of [false, true]) {
    test(`Block Feed ${block}, Reels tray ${reels}`, async ({ page }) => {
      await open(page, { 'instagram.feed': block, 'instagram.reels-tray': reels });
      await expect(page.locator('article:visible')).toHaveText(block ? [] : ['A', 'B']);
      await expect(page.locator('section a:visible')).toHaveCount(reels ? 0 : 1);
    });
  }
}

test('login becomes home and late trays are removed', async ({ page }) => {
  await open(page, {}, true);
  await expect(page.locator('main')).toHaveText('Sign in');
  await page.evaluate(html => {
    history.pushState({}, '', '/');
    document.body.innerHTML = html;
  }, feed);
  await expect(page.locator('article:visible')).toHaveText(['A', 'B']);
  await expect(page.locator('main a')).toHaveCount(0);
  await page.locator('main > section').evaluate((el, html) => el.insertAdjacentHTML('beforeend', html), tray);
  await expect(page.locator('main a')).toHaveCount(0);
});

// The page keeps its own references to what it drew, as React does: posts and rows of Reels are moved,
// removed and put back by reference, several changes between two frames. After every batch the posts on screen
// must be exactly the page's posts, in the page's order. Fixed seeds: a failure names its seed and step.
for (const block of [false, true]) {
  test(`random page changes keep the feed (48 sequences, Block Feed ${block})`, async ({ page }) => {
    test.setTimeout(240_000);
    await open(page, { 'instagram.feed': block });
    await page.evaluate(async ({ html, block }) => {
      const frame = () => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
      for (let seed = 1; seed <= 48; seed++) {
        let state = seed;
        const pick = (n: number) => ((state = (Math.imul(state, 1664525) + 1013904223) >>> 0) >>> 8) % n;
        const main = document.querySelector('main')!;
        let list = document.createElement('section');
        let ids = 0;
        const post = () => {
          const el = document.createElement('article');
          el.textContent = `post ${ids++}`;
          return el;
        };
        const tray = () => {
          const box = document.createElement('div');
          box.innerHTML = html;
          return box.firstElementChild as HTMLElement;
        };
        // What the page believes its list holds, in order.
        let model: HTMLElement[] = [post(), tray(), post()];
        list.append(...model);
        main.replaceChildren(list);
        const posts = () => model.filter(n => n.tagName === 'ARTICLE');
        const insert = (node: HTMLElement) => {
          const at = pick(model.length + 1);
          list.insertBefore(node, model[at] ?? null);
          model.splice(at, 0, node);
        };
        const take = () => {
          const at = pick(model.length);
          return model.splice(at, 1)[0];
        };
        const history: number[] = [];
        for (let step = 0; step < 25; step++) {
          await frame();
          const visible = [...main.querySelectorAll('article')].filter(el => el.getClientRects().length);
          const want = block ? [] : posts();
          const trays = [...main.querySelectorAll('a')].filter(el => el.getClientRects().length);
          if (trays.length || visible.length !== want.length || want.some((p, i) => p !== visible[i])) {
            throw Error(`seed ${seed}, step ${step}, ops ${history.join()}: want ${want.map(p => p.textContent)} got ${visible.map(p => p.textContent)}, reels on screen ${trays.length}`);
          }
          for (let n = 1 + pick(3); n > 0; n--) {
            let op = pick(8);
            // The list always keeps one post: an empty list with only a row of Reels is its own test.
            if ((op === 2 || op === 5) && posts().length < 2) op = 0;
            history.push(op);
            if (op === 0) insert(post());
            else if (op === 1) insert(tray());
            else if (op === 2 || op === 3) { // remove, or move by remove and insert
              let node = take();
              if (op === 2 && node.tagName === 'ARTICLE' && !posts().length) { op = 3; }
              if (list.removeChild(node) !== node) throw Error('wrong removal result');
              if (op === 3) insert(node);
            } else if (op === 4) { // move without removing first
              const node = take();
              insert(node);
            } else if (op === 5) { // the oldest post goes, a new one comes
              const old = posts()[0];
              model.splice(model.indexOf(old), 1);
              list.removeChild(old);
              const next = post();
              list.append(next);
              model.push(next);
            } else if (op === 6) { // the whole list is replaced, the same elements reused
              const next = document.createElement('section');
              next.append(...model);
              list.replaceWith(next);
              list = next;
            } else { // the list is rewritten in place in a new order
              model = [...model].reverse();
              list.replaceChildren(...model);
            }
          }
        }
      }
    }, { html: tray, block });
  });
}

const settle = (page: Page) => page.evaluate(() => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))));

test('a list that shows a row of Reels before its first post still shows the posts', async ({ page }) => {
  await open(page);
  // Keep the page's own reference to its list from the moment it is drawn, as a page does.
  const list = await page.locator('main').evaluateHandle((main, html) => {
    main.innerHTML = `<section>${html}</section>`;
    return main.firstElementChild!;
  }, tray);
  await settle(page);
  await list.evaluate(el => el.insertAdjacentHTML('beforeend', '<article>A</article><article>B</article>'));
  await settle(page);
  await expect(page.locator('article:visible')).toHaveText(['A', 'B']);
});

// Instagram marks its links with role="link": the row of Reels and a Reel in the feed.
const linkTray = '<section id="tray"><h2>Suggested reels</h2><div><a role="link" href="/reels/1">one</a></div></section>';
for (const tab of [true, false]) {
  for (const reels of [true, false]) {
    test(`row of Reels with role=link links (tray rule ${reels}, Reels tab blocking ${tab})`, async ({ page }) => {
      await open(page, { 'instagram.reels-tray': reels, 'instagram.reels-tab': tab });
      await page.locator('main > section').evaluate((el, html) => el.insertAdjacentHTML('afterbegin', html), linkTray);
      await settle(page);
      await expect(page.locator('article:visible')).toHaveText(['A', 'B']);
      if (reels) await expect(page.locator('h2:visible')).toHaveCount(0);
      else await expect(page.locator('h2:visible')).toHaveCount(1);
    });
  }
}

test('one selector the browser cannot read does not let the row of Reels paint', async ({ page }) => {
  const broken = structuredClone(bundle);
  broken.services.instagram.surfaces['reels-tray'].selectors.unshift('div:nope-such-thing()');
  await open(page, {}, false, broken);
  const seen = await page.evaluate(html => {
    document.body.innerHTML = html;
    return [...document.querySelectorAll('article, a')].filter(n => n.getClientRects().length).map(n => n.textContent);
  }, feed);
  expect(seen).toEqual(['A', 'B']);
});

// Behaviour 3. The sign-in page has a password field; the feed arrives in the same document.
const form = '<main><form><input type="password"></form></main>';
for (const [name, path, order] of [
  ['address /accounts/login/, form removed, then address changes', '/accounts/login/', 'dom-first'],
  ['address /accounts/login/, address changes, then form removed', '/accounts/login/', 'address-first'],
  ['form served at /, address does not change', '/', 'none'],
] as const) {
  test(`a sign-in page that becomes the feed is blocked: ${name}`, async ({ page }) => {
    await open(page, {}, true, bundle, form, path);
    await settle(page);
    await page.evaluate(async ({ html, order }) => {
      const frame = () => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)));
      if (order === 'address-first') { history.pushState({}, '', '/'); await frame(); }
      document.body.innerHTML = html;
      if (order === 'dom-first') { await frame(); history.pushState({}, '', '/'); }
    }, { html: feed, order });
    await expect(page.locator('article:visible')).toHaveText(['A', 'B']);
    await expect(page.locator('main a:visible')).toHaveCount(0, { timeout: 3000 });
  });
}

// A friend sends a Reel with the address /reels/<id>/. The rule for the row of Reels took the whole chat for that row.
test('a chat with a link to a Reel stays, and the link too', async ({ page }) => {
  const chat = '<section><h1>Chat</h1><div><a role="link" href="/reels/Cabc123/">Reel</a></div></section><nav><a role="link" href="/reels/">Reels</a></nav>';
  await open(page, {}, true, bundle, chat, '/direct/t/1/');
  await settle(page);
  await expect(page.locator('section a:visible')).toHaveText('Reel');
  await expect(page.locator('nav a')).toHaveCount(0);
});

// A photo post that only carries a music label (/reels/audio/<id>/) is an ordinary post: it stays in all four
// positions of "Block Reels" and "Block Reels tray in feed".
const music = '<article id="p">Photo <a role="link" href="/reels/audio/77/">song</a></article>';
for (const reels of [true, false]) {
  for (const tab of [true, false]) {
    for (const when of ['at load', 'added by scrolling']) {
      test(`a photo post with a music label stays (${when}, tray rule ${reels}, Block Reels ${tab})`, async ({ page }) => {
        const settings = { 'instagram.reels-tray': reels, 'instagram.reels-tab': tab };
        if (when === 'at load') {
          await open(page, settings, false, bundle, '', '/', feed.replace('<article>B</article>', `<article>B</article>${music}`));
        } else {
          await open(page, settings);
          await settle(page);
          await page.locator('main > section').evaluate((el, h) => el.insertAdjacentHTML('beforeend', h), music);
        }
        await settle(page);
        await expect(page.locator('#p')).toBeVisible();
        await expect(page.locator('article:visible')).toHaveCount(3);
      });
    }
  }
}

test('hidden trays still support page edits and native DOM errors', async ({ page }) => {
  await open(page);
  await expect(page.locator('main a')).toHaveCount(0);
  await page.evaluate(async html => {
    const list = document.querySelector('main > section')!;
    const initial = list.childNodes.length;
    list.insertAdjacentHTML('beforeend', html);
    const child = list.lastElementChild!;
    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    if (child.isConnected) throw Error('tray remains attached');
    list.append(child);
    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    const snapshot = [...list.childNodes];
    const other = document.createElement('section');
    function missing(fn: () => void) {
      try { fn(); } catch (e) {
        if (e instanceof DOMException && e.name === 'NotFoundError') return;
        throw e;
      }
      throw Error('expected NotFoundError');
    }
    missing(() => other.removeChild(child));
    missing(() => other.insertBefore(document.createElement('article'), child));
    const post = document.createElement('article');
    if (list.insertBefore(post, child) !== post) throw Error('insert result');
    if (list.removeChild(child) !== child) throw Error('remove result');
    missing(() => list.removeChild(child));
    if (list.removeChild(post) !== post) throw Error('ordinary remove result');
    if (list.childNodes.length !== initial) throw Error('stale nodes after removal');
    // Restoring a page snapshot must not bring a deleted child's ownership back.
    list.replaceChildren(...snapshot);
    missing(() => list.removeChild(child));
  }, tray);
});

for (const login of [false, true]) {
  test(`tray is hidden before the first paint (login=${login})`, async ({ page }) => {
    await open(page, {}, login);
    if (login) await page.evaluate(() => history.pushState({}, '', '/'));
    await page.waitForFunction(() => [...document.querySelectorAll('style')].some(s => s.textContent?.includes('/reels/')), undefined, { timeout: 2000 });
    const visible = await page.evaluate(html => {
      document.body.innerHTML = html;
      return [...document.querySelectorAll('article, a')].filter(n => n.getClientRects().length).map(n => n.textContent);
    }, feed);
    expect(visible).toEqual(['A', 'B']);
  });
}

test('Block Feed removes home articles after the sweep', async ({ page }) => {
  await open(page, { 'instagram.feed': true });
  await expect(page.locator('article')).toHaveCount(0);
});

test('a very long scrolling session does not break the page\'s own edits', async ({ page }) => {
  test.setTimeout(180_000);
  await open(page);
  await page.evaluate(async html => {
    const frame = () => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)));
    const list = document.querySelector('main > section')!;
    for (let batch = 0; batch < 30; batch++) {
      list.insertAdjacentHTML('beforeend', html.repeat(1000));
      await frame();
    }
    const post = document.createElement('article');
    list.insertBefore(post, list.firstChild);
    list.removeChild(post);
  }, tray);
  await expect(page.locator('article:visible')).toHaveText(['A', 'B']);
});

// AGENTS.md: the engine is inert on any page with a password field, whatever its address.
test('a page with a password field is left alone, also after its address changes', async ({ page }) => {
  await open(page, {}, true, bundle, form, '/');
  await settle(page);
  await page.evaluate(() => history.pushState({}, '', '/explore/'));
  await page.waitForTimeout(1000);
  expect(new URL(page.url()).pathname).toBe('/explore/');
  await expect(page.locator('input[type=password]')).toBeVisible();
});
