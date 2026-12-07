/**
 * 折行检测：检查指定元素在各宽度下是否保持单行。
 *
 * 用法：
 *   node check_wrap.cjs <URL> <CSS选择器> [宽度列表=1440,1280,1180,1000,820,768,390,360]
 *
 * 例：
 *   node check_wrap.cjs http://127.0.0.1:8765/ '.now-list__t,.now-list__d'
 *
 * 背景：标题/说明文案被挤成两行是响应式里最常见的回归。
 * 行数用「元素高度 / line-height」估算，比肉眼看截图可靠。
 * 输出每行一条；anyWrap > 0 时以非 0 退出。
 */
const fs = require('fs');
const path = require('path');
const { execSync } = require('child_process');

function loadPlaywright() {
  for (const name of ['playwright', 'playwright-core']) {
    try { return require(name); } catch (_) {}
  }
  try {
    const root = execSync('npm root -g', { encoding: 'utf8' }).trim();
    for (const name of ['playwright', 'playwright-core']) {
      const p = path.join(root, name);
      if (fs.existsSync(p)) return require(p);
    }
  } catch (_) {}
  try {
    const npxRoot = path.join(process.env.HOME || '', '.npm', '_npx');
    for (const d of fs.readdirSync(npxRoot)) {
      for (const name of ['playwright', 'playwright-core']) {
        const p = path.join(npxRoot, d, 'node_modules', name);
        if (fs.existsSync(p)) return require(p);
      }
    }
  } catch (_) {}
  throw new Error('找不到 playwright');
}

function findChrome() {
  if (process.env.CHROME_PATH && fs.existsSync(process.env.CHROME_PATH)) return process.env.CHROME_PATH;
  for (const c of [
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    '/Applications/Chromium.app/Contents/MacOS/Chromium',
    '/usr/bin/google-chrome',
    '/usr/bin/chromium',
    'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe'
  ]) if (fs.existsSync(c)) return c;
  return undefined;
}

(async () => {
  const url = process.argv[2];
  const selector = process.argv[3];
  if (!url || !selector) {
    console.error('用法: node check_wrap.cjs <URL> <CSS选择器> [宽度列表]');
    process.exit(2);
  }
  const widths = (process.argv[4] || '1440,1280,1180,1000,820,768,390,360')
    .split(',').map((s) => parseInt(s, 10)).filter((n) => n > 0);

  const { chromium } = loadPlaywright();
  const executablePath = findChrome();
  const browser = await chromium.launch(executablePath ? { executablePath } : {});
  let anyWrap = 0;

  for (const w of widths) {
    const ctx = await browser.newContext({ viewport: { width: w, height: 900 } });
    const page = await ctx.newPage();
    await page.goto(url, { waitUntil: 'networkidle', timeout: 45000 });
    const rows = await page.evaluate((sel) => {
      return Array.from(document.querySelectorAll(sel)).map((el) => {
        const cs = getComputedStyle(el);
        let lh = parseFloat(cs.lineHeight);
        if (Number.isNaN(lh)) lh = parseFloat(cs.fontSize) * 1.2;
        const r = el.getBoundingClientRect();
        const lines = Math.max(1, Math.round(r.height / lh));
        return { lines, width: Math.round(r.width), text: el.textContent.trim().slice(0, 24) };
      });
    }, selector);
    const wrapped = rows.filter((r) => r.lines > 1);
    anyWrap += wrapped.length;
    console.log(
      `${String(w).padStart(5)}px  元素 ${rows.length} 个  折行 ${wrapped.length} 个` +
      (wrapped.length ? '  -> ' + wrapped.map((r) => `${r.lines}行「${r.text}」`).join(' , ') : '')
    );
    await ctx.close();
  }

  await browser.close();
  if (anyWrap) { console.error(`\n共 ${anyWrap} 处折行`); process.exit(1); }
  console.log('\n全部单行。');
})().catch((e) => { console.error(e); process.exit(2); });
