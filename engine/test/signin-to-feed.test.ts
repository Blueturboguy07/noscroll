/**
 * Reported fault: the Instagram home feed shows although "Block Feed" is on. The engine started on the
 * sign-in address never registered its sweep, so the feed reached without a reload was never removed.
 */

import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { start, stop } from '../src/engine.js';
import type { RuleBundle } from '../src/types.js';

const ig = JSON.parse(readFileSync(join(import.meta.dirname, '..', '..', 'rules/instagram.json'), 'utf8')) as RuleBundle;

describe('Instagram after sign-in', () => {
  it('blocks the home feed when the app started on the sign-in page', async () => {
    stop();
    window.happyDOM?.setURL?.('https://www.instagram.com/accounts/login/');
    document.body.innerHTML = "<form><input type='password'></form>";
    start({ bundle: ig, settings: { 'instagram.feed': true }, telemetry: false });
    history.pushState({}, '', '/');
    document.body.innerHTML = '<main><article><p>a post</p></article></main>';
    await new Promise((r) => setTimeout(r, 400));
    expect(document.querySelector('main article')).toBeNull();
  });
});
