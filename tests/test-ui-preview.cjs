// Optional browser check. See docs/testing.md for the checkout-only dependency.
const assert = require('node:assert/strict');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const root = path.resolve(__dirname, '..');
const { chromium } = require(require.resolve('playwright-core', {
  paths: [__dirname, path.join(root, 'release', 'ui-tests')]
}));

async function checkMap(page) {
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  page.setDefaultTimeout(5000);
  const url = pathToFileURL(path.join(root, 'docs/ui-preview/index.html')).href;
  await page.goto(url);
  const modes = await page.evaluate(() => Object.keys(window.allamaPreview));
  const current = page.locator('#screens [aria-current="page"]');
  const terminal = page.locator('#terminal');
  const waitForRoute = route => page.waitForFunction(path =>
    document.querySelector('#screens [aria-current]')?.dataset.path === path, route);
  let visits = 0;
  for (const mode of modes) {
    await page.selectOption('#scenario', mode);
    await page.waitForFunction(id => location.hash.startsWith('#' + id + '/'), mode);
    const frames = await page.evaluate(id => window.allamaPreview[id].frames, mode);
    const paths = await page.locator('#screens a[href]').evaluateAll(links => links.map(link => link.dataset.path));
    const seen = new Set();
    for (const route of paths) {
      await page.locator('#screens a[data-path="' + route + '"]').click();
      await waitForRoute(route);
      assert.equal(await current.count(), 1);
      const parts = route.split('/');
      const key = Object.hasOwn(frames, parts.at(-1)) ? parts.at(-1) : parts.slice(-2).join('/');
      assert.equal(await terminal.textContent(), frames[key].map(span => span[1]).join(''), route);
      assert.ok(await terminal.evaluate(el => el.scrollWidth <= el.clientWidth), route);
      seen.add(key);
      visits++;
    }
    assert.deepEqual(seen, new Set(Object.keys(frames)), mode);
  }

  await page.goto(url + '#ready/home/models/profile/serverConsole');
  await waitForRoute('home/models/profile/serverConsole');
  await page.selectOption('#compare', 'offline');
  await page.waitForSelector('#comparison:visible');
  await page.reload();
  assert.match(await page.innerText('#comparison'), /не включён/);
  await page.selectOption('#scenario', 'fresh');
  await page.waitForFunction(() => location.hash === '#fresh/home/models?offline');
  await page.goBack();
  await page.waitForFunction(() => location.hash === '#ready/home/models/profile/serverConsole?offline');
  await page.fill('#filter', 'zzzzz');
  assert.ok(await page.isVisible('#empty'));
  await page.fill('#filter', 'CUDA');
  assert.ok(await current.isVisible());
  await page.fill('#filter', '');
  await page.setViewportSize({ width: 375, height: 760 });
  assert.ok(await page.evaluate(() => document.body.scrollWidth <= innerWidth));
  await page.goto(url + '#invalid/home/missing');
  await page.waitForFunction(() => location.hash === '#fresh/home');
  await waitForRoute('home');
  await page.click('#next');
  await waitForRoute('home/models');
  await page.click('#previous');
  await waitForRoute('home');
  await page.click('#toggle-sidebar');
  await page.click('#screens a[data-path="home/models"]');
  await waitForRoute('home/models');
  assert.ok(await page.isHidden('#sidebar'));
  await page.click('#toggle-sidebar');
  await page.keyboard.press('Escape');
  assert.ok(await page.isHidden('#sidebar'));

  await page.setViewportSize({ width: 1366, height: 768 });
  await page.waitForSelector('#sidebar');
  await page.click('#visibility');
  assert.equal(await page.locator('#screens [aria-disabled]:visible').count(), 0);
  await page.click('#visibility');
  assert.ok(await page.locator('#screens [aria-disabled]:visible').count() > 0);
  await page.keyboard.press('/');
  assert.ok(await page.locator('#filter').evaluate(el => el === document.activeElement));
  await page.keyboard.type('OpenCode');
  await page.keyboard.press('Enter');
  await waitForRoute('home/integrations');
  await page.keyboard.press('ArrowRight');
  await waitForRoute('home/integrations/repair');
  await page.keyboard.press('ArrowLeft');
  await waitForRoute('home/integrations');
  await page.click('#help');
  assert.ok(await page.isVisible('dialog'));
  await page.keyboard.press('Escape');
  assert.ok(await page.isHidden('dialog'));

  // Exercise copy without changing the developer's clipboard.
  await page.evaluate(() => {
    Object.defineProperty(navigator, 'clipboard', {
      value: { writeText: async text => { window.copiedText = text; } }
    });
  });
  await page.click('[aria-controls="terminal"]');
  assert.equal(await page.evaluate(() => window.copiedText), await terminal.textContent());
  await page.selectOption('#compare', 'ready');
  await page.waitForSelector('#comparison:visible');
  await page.click('#toggle-sidebar');
  const first = await terminal.boundingBox();
  const second = await page.locator('#comparison').boundingBox();
  assert.ok(second.x > first.x && second.y === first.y);
  await page.click('#close-compare');
  await page.waitForSelector('#comparison', { state: 'hidden' });
  assert.deepEqual(errors, []);
  console.log('PASS:', visits, 'screen visits, search, comparison, history and narrow layout');
}

async function main() {
  const browser = await chromium.launch({ channel: process.argv[2] || 'msedge' });
  try {
    await checkMap(await browser.newPage({ viewport: { width: 1366, height: 900 } }));
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
