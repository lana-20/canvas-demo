#!/usr/bin/env node
'use strict';
// Playwright side of the canvas comparison. Run determinism.sh for the vibium
// side, then diff-frames.py over both sets to compare them.
//
//   node compare-playwright.js
//   AUT_URL=https://example.com/app CANVAS_SEL='#board' node compare-playwright.js
//
// Needs playwright resolvable and a Chromium available. Set PLAYWRIGHT_PKG and
// CHROME_BIN to override discovery.
const fs = require('fs');
const path = require('path');


function resolvePlaywright() {
  if (process.env.PLAYWRIGHT_PKG) return require(process.env.PLAYWRIGHT_PKG);
  try { return require('playwright'); } catch (_) {}
  // npx keeps unpacked copies; take the newest that actually has the package
  const npx = path.join(process.env.HOME, '.npm', '_npx');
  if (fs.existsSync(npx)) {
    const found = fs.readdirSync(npx)
      .map(d => path.join(npx, d, 'node_modules', 'playwright'))
      .filter(p => fs.existsSync(p));
    if (found.length) return require(found[found.length - 1]);
  }
  throw new Error('playwright not found — set PLAYWRIGHT_PKG to its package path');
}
const { chromium } = resolvePlaywright();

function resolveChrome() {
  if (process.env.CHROME_BIN) return process.env.CHROME_BIN;
  const cache = path.join(process.env.HOME, 'Library', 'Caches', 'ms-playwright');
  if (fs.existsSync(cache)) {
    const builds = fs.readdirSync(cache).filter(d => /^chromium-\d+$/.test(d))
      .sort((a, b) => parseInt(a.split('-')[1]) - parseInt(b.split('-')[1]));
    for (const b of builds.reverse()) {
      const bin = path.join(cache, b, 'chrome-mac-x64',
        'Google Chrome for Testing.app', 'Contents', 'MacOS', 'Google Chrome for Testing');
      if (fs.existsSync(bin)) return bin;
    }
  }
  return undefined;   // let playwright use its own default
}

const CHROME_BIN = resolveChrome();
const URL = process.env.AUT_URL || 'https://testtrack.org/canvas-demo';
const SEL = process.env.CANVAS_SEL || '#terrain-map-canvas';
const OUT = path.join(__dirname, 'frames');
const N = parseInt(process.env.N || '5', 10);
fs.mkdirSync(OUT, { recursive: true });

const t0 = Date.now();
const log = (...a) => console.log(...a);

// the ecosystem's canonical recipe, verbatim
const NAIVE = `(() => {
  const c = document.querySelector('${SEL}');
  const r = c.getBoundingClientRect();
  return { originX: r.left, originY: r.top, scaleX: c.width / r.width, scaleY: c.height / r.height };
})()`;

// border and padding subtracted from BOTH origin and extent
const CORRECT = `(() => {
  const c = document.querySelector('${SEL}');
  const r = c.getBoundingClientRect(), s = getComputedStyle(c);
  const n = v => parseFloat(v) || 0;
  const bl = n(s.borderLeftWidth) + n(s.paddingLeft);
  const bt = n(s.borderTopWidth) + n(s.paddingTop);
  const cw = r.width  - bl - n(s.borderRightWidth)  - n(s.paddingRight);
  const ch = r.height - bt - n(s.borderBottomWidth) - n(s.paddingBottom);
  return { originX: r.left + bl, originY: r.top + bt, scaleX: c.width / cw, scaleY: c.height / ch };
})()`;

const readout = `(() => {
  const m = document.body.innerText.match(/Grid Position:\\s*\\(([^)]*)\\)/);
  return m ? m[1] : null;
})()`;

const grabCanvas = `(() => document.querySelector('${SEL}').toDataURL().slice(22))()`;

const buckets = `(() => {
  const c = document.querySelector('${SEL}');
  const d = c.getContext('2d').getImageData(0,0,c.width,c.height).data;
  let green=0, red=0, linkBlue=0, gridCyan=0;
  for (let i=0;i<d.length;i+=4) {
    const r=d[i],g=d[i+1],b=d[i+2];
    if (r<40&&g<40&&b<40) continue;
    if (g>150&&r<120&&b<120) green++;
    else if (r>150&&g<120&&b<120) red++;
    else if (b>140&&g>90&&g<200&&r<90) linkBlue++;
    else if (b>40&&g>40&&r<60) gridCyan++;
  }
  return {green,red,linkBlue,gridCyan};
})()`;

(async () => {
  const browser = await chromium.launch({
    ...(CHROME_BIN ? { executablePath: CHROME_BIN } : {}),
    args: ['--no-sandbox', '--use-mock-keychain', '--disable-dev-shm-usage'],
  });

  // ── A · coordinate mapping ────────────────────────────────────────────────
  const ctx = await browser.newContext({ viewport: { width: 1200, height: 1182 }, deviceScaleFactor: 2 });
  const page = await ctx.newPage();
  await page.goto(URL, { waitUntil: 'load' });
  await page.locator(SEL).scrollIntoViewIfNeeded();
  await page.waitForTimeout(800);

  const naive = await page.evaluate(NAIVE);
  const correct = await page.evaluate(CORRECT);
  log('A_NAIVE ' + JSON.stringify(naive));
  log('A_CORRECT ' + JSON.stringify(correct));

  // click canvas pixel (100,100) using the CORRECTED mapping
  const vx = Math.round(correct.originX + 100 / correct.scaleX);
  const vy = Math.round(correct.originY + 100 / correct.scaleY);
  await page.mouse.click(vx, vy);
  await page.waitForTimeout(900);
  log('A_CLICK viewport=' + vx + ',' + vy + ' readout=' + JSON.stringify(await page.evaluate(readout)));

  // what the naive recipe would have produced for the same target pixel
  const nvx = Math.round(naive.originX + 100 / naive.scaleX);
  const nvy = Math.round(naive.originY + 100 / naive.scaleY);
  log('A_NAIVE_WOULD_CLICK ' + nvx + ',' + nvy + ' (delta ' + (nvx - vx) + ',' + (nvy - vy) + ')');
  await ctx.close();

  // ── B · snapshot stability WITHOUT seeding ────────────────────────────────
  for (let i = 0; i < N; i++) {
    const c = await browser.newContext({ viewport: { width: 1200, height: 1182 }, deviceScaleFactor: 2 });
    const p = await c.newPage();
    await p.goto(URL, { waitUntil: 'load' });
    await p.locator(SEL).scrollIntoViewIfNeeded();
    await p.waitForTimeout(700);
    await p.locator('#deploy-fleet-btn').click();
    await p.waitForTimeout(700);
    fs.writeFileSync(path.join(OUT, `pw-unseeded-${i}.png`), Buffer.from(await p.evaluate(grabCanvas), 'base64'));
    if (i === 0) log('B_BUCKETS ' + JSON.stringify(await p.evaluate(buckets)));
    await c.close();
  }
  log('B_DONE captured ' + N + ' unseeded frames');

  // ── C · snapshot stability WITH Math.random seeded via addInitScript ───────
  for (let i = 0; i < N; i++) {
    const c = await browser.newContext({ viewport: { width: 1200, height: 1182 }, deviceScaleFactor: 2 });
    // runs before ANY page script — this is the capability under test
    await c.addInitScript(() => {
      let s = 42;
      Math.random = () => { s = (s * 1664525 + 1013904223) % 4294967296; return s / 4294967296; };
    });
    const p = await c.newPage();
    await p.goto(URL, { waitUntil: 'load' });
    await p.locator(SEL).scrollIntoViewIfNeeded();
    await p.waitForTimeout(700);
    await p.locator('#deploy-fleet-btn').click();
    await p.waitForTimeout(700);
    fs.writeFileSync(path.join(OUT, `pw-seeded-${i}.png`), Buffer.from(await p.evaluate(grabCanvas), 'base64'));
    await c.close();
  }
  log('C_DONE captured ' + N + ' seeded frames');

  // ── D · delta assertion stability (the bucketing claim) ───────────────────
  const c2 = await browser.newContext({ viewport: { width: 1200, height: 1182 }, deviceScaleFactor: 2 });
  const p2 = await c2.newPage();
  await p2.goto(URL, { waitUntil: 'load' });
  await p2.locator(SEL).scrollIntoViewIfNeeded();
  await p2.waitForTimeout(700);
  const deltas = [];
  for (let i = 0; i < N; i++) {
    await p2.locator('#deploy-fleet-btn').click();
    await p2.waitForTimeout(500);
    await p2.locator('#comm-network-btn').click();
    await p2.waitForTimeout(500);
    const before = (await p2.evaluate(buckets)).linkBlue;
    await p2.evaluate(`(() => {
      const c = document.querySelector('${SEL}'), r = c.getBoundingClientRect();
      c.dispatchEvent(new MouseEvent('click', {bubbles:true, clientX:r.left+300, clientY:r.top+200}));
    })()`);
    await p2.waitForTimeout(600);
    const after = (await p2.evaluate(buckets)).linkBlue;
    deltas.push([before, after]);
  }
  log('D_DELTAS ' + JSON.stringify(deltas));
  await c2.close();

  await browser.close();
  log('ELAPSED_MS ' + (Date.now() - t0));
})().catch(e => { console.error('FATAL', e.message); process.exit(1); });
