/**
 * 站点视觉与健壮性校验：无头浏览器跑多视口，截图 + 收集错误。
 *
 * 用法：
 *   node verify_site.cjs <URL> [输出目录=./shots] [视口列表=desktop,tablet,mobile]
 *
 * 例：
 *   node verify_site.cjs http://127.0.0.1:8765/index.html /tmp/shots
 *   node verify_site.cjs https://example.com /tmp/shots desktop,mobile
 *
 * 检查项（任一不通过则以非 0 退出）：
 *   - 页面 JS 报错 / console.error / 资源 4xx-5xx / 请求失败
 *   - 加载后页面自动滚动（scrollY 不为 0）—— 初始化代码里的 scrollIntoView 最常见
 *   - 横向溢出（scrollWidth - clientWidth）
 *   - 图片未加载（naturalWidth === 0；没有 src 的占位 img 不算）
 *   - 滚动揭示动画未触发（.reveal:not(.is-in)）—— 截图会拍到空白
 *   - 触控目标高度 < 32px（仅在触摸视口下检查，桌面鼠标操作不受此限）
 *
 * 关键坑：
 *   1. 站点通常开了 `html { scroll-behavior: smooth }`，自动化滚动会被平滑动画拖慢，
 *      导致 reveal 没触发就截图。因此脚本会先注入 `scroll-behavior: auto` 再滚动。
 *   2. 自动滚动检查必须在自己滚动之前做，否则分不清是页面自己滚的还是脚本滚的。
 */
const fs = require('fs');
const path = require('path');
const { execSync } = require('child_process');

function loadPlaywright() {
  const tries = ['playwright', 'playwright-core'];
  for (const name of tries) {
    try { return require(name); } catch (_) {}
  }
  // 全局 node_modules
  try {
    const root = execSync('npm root -g', { encoding: 'utf8' }).trim();
    for (const name of tries) {
      const p = path.join(root, name);
      if (fs.existsSync(p)) return require(p);
    }
  } catch (_) {}
  // npx 缓存
  try {
    const npxRoot = path.join(process.env.HOME || '', '.npm', '_npx');
    for (const d of fs.readdirSync(npxRoot)) {
      for (const name of tries) {
        const p = path.join(npxRoot, d, 'node_modules', name);
        if (fs.existsSync(p)) return require(p);
      }
    }
  } catch (_) {}
  throw new Error(
    '找不到 playwright。请先执行：npm i -g playwright  或  npx playwright install chromium'
  );
}

function findChrome() {
  if (process.env.CHROME_PATH && fs.existsSync(process.env.CHROME_PATH)) return process.env.CHROME_PATH;
  const candidates = [
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    '/Applications/Chromium.app/Contents/MacOS/Chromium',
    '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
    '/usr/bin/google-chrome',
    '/usr/bin/chromium',
    '/usr/bin/chromium-browser',
    'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
    'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe'
  ];
  for (const c of candidates) if (fs.existsSync(c)) return c;
  return undefined; // 交给 playwright 自带的 chromium
}

const VIEWPORTS = {
  desktop: { width: 1440, height: 900 },
  laptop: { width: 1280, height: 800 },
  tablet: { width: 820, height: 1100 },
  mobile: { width: 390, height: 844 },
  small: { width: 360, height: 740 }
};

(async () => {
  const url = process.argv[2];
  if (!url) { console.error('用法: node verify_site.cjs <URL> [输出目录] [视口列表]'); process.exit(2); }
  const outDir = process.argv[3] || './shots';
  const names = (process.argv[4] || 'desktop,tablet,mobile').split(',').map((s) => s.trim()).filter(Boolean);
  fs.mkdirSync(outDir, { recursive: true });

  const { chromium } = loadPlaywright();
  const executablePath = findChrome();
  const browser = await chromium.launch(executablePath ? { executablePath } : {});
  const problems = [];

  for (const name of names) {
    const vp = VIEWPORTS[name];
    if (!vp) { problems.push(`未知视口: ${name}`); continue; }
    const isMobile = vp.width < 600;
    const ctx = await browser.newContext({
      viewport: { width: vp.width, height: vp.height },
      isMobile,
      hasTouch: isMobile,
      deviceScaleFactor: 1
    });
    const page = await ctx.newPage();
    const local = [];
    page.on('pageerror', (e) => local.push(`pageerror: ${e.message}`));
    page.on('console', (m) => { if (m.type() === 'error') local.push(`console.error: ${m.text()}`); });
    page.on('requestfailed', (r) => local.push(`requestfailed: ${r.url()}`));
    page.on('response', (r) => { if (r.status() >= 400) local.push(`http ${r.status()}: ${r.url()}`); });

    // networkidle 在 CDN / 长连接下会偶发超时，改用 load + 显式等图片
    let navOk = false;
    for (const waitUntil of ['load', 'domcontentloaded']) {
      try {
        await page.goto(url, { waitUntil, timeout: 30000 });
        navOk = true;
        break;
      } catch (e) {
        local.push(`goto(${waitUntil}) 失败: ${e.message.split('\n')[0]}`);
      }
    }
    if (!navOk) { await ctx.close(); local.forEach((p) => problems.push(`[${name}] ${p}`)); continue; }

    // 自动滚动检查：必须在自己滚动之前做。
    // 初始化代码里的 scrollIntoView 会连带滚动页面视口，窄屏下尤其明显，
    // 表现为「一进站就自己跳到某个区块」。桌面端常因宽度判断不中招，所以要多视口跑。
    const yOnLoad = await page.evaluate(() => Math.round(window.scrollY));
    await page.waitForTimeout(1200);
    const yAfter = await page.evaluate(() => Math.round(window.scrollY));
    const autoScrolled = Math.max(yOnLoad, yAfter);

    // 关掉平滑滚动，否则自动化滚动追不上 reveal 动画
    await page.addStyleTag({ content: 'html{scroll-behavior:auto !important}' });
    // 逐段滚动到底，触发所有 IntersectionObserver
    await page.evaluate(async () => {
      for (let y = 0; y <= document.body.scrollHeight; y += 300) {
        window.scrollTo(0, y);
        await new Promise((r) => setTimeout(r, 60));
      }
      window.scrollTo(0, 0);
    });
    // 强制加载所有懒加载图片并等它们真正解码完，否则会被误判为「图片未加载」。
    // 区分三种状态：ok / error（真坏了）/ pending（网络慢没等到），
    // 避免把慢网络误报成资源缺失。
    const imgStates = await page.evaluate(async () => {
      const imgs = Array.from(document.images).filter((i) => i.getAttribute('src'));
      const state = new Map(imgs.map((i) => [i, i.complete ? (i.naturalWidth > 0 ? 'ok' : 'error') : 'pending']));
      imgs.forEach((i) => {
        if (state.get(i) !== 'pending') return;
        i.loading = 'eager';
        i.addEventListener('load', () => state.set(i, 'ok'), { once: true });
        i.addEventListener('error', () => state.set(i, 'error'), { once: true });
      });
      const deadline = Date.now() + 20000;
      while (Date.now() < deadline && Array.from(state.values()).includes('pending')) {
        await new Promise((r) => setTimeout(r, 250));
      }
      return imgs.map((i) => ({ src: i.getAttribute('src'), state: state.get(i) }));
    });
    await page.waitForTimeout(1000);

    const info = await page.evaluate((touch) => {
      const doc = document.documentElement;
      const small = touch
        ? Array.from(document.querySelectorAll('a,button,[role="button"]'))
            .filter((e) => {
              const r = e.getBoundingClientRect();
              return r.width > 0 && r.height > 0 && r.height < 32;
            })
            .map((e) => `${e.className || e.tagName}:${Math.round(e.getBoundingClientRect().height)}px`)
        : [];
      return {
        height: document.body.scrollHeight,
        hOverflow: doc.scrollWidth - doc.clientWidth,
        unrevealed: document.querySelectorAll('.reveal:not(.is-in)').length,
        smallTargets: small
      };
    }, isMobile);
    info.autoScrolled = autoScrolled;
    info.brokenImages = imgStates.filter((s) => s.state === 'error').map((s) => s.src);
    info.pendingImages = imgStates.filter((s) => s.state === 'pending').map((s) => s.src);

    await page.screenshot({ path: path.join(outDir, `${name}-hero.png`) });
    await page.screenshot({ path: path.join(outDir, `${name}-full.png`), fullPage: true });
    await ctx.close();

    console.log(`${name.padEnd(8)} ${JSON.stringify(info)}`);
    if (autoScrolled > 0) {
      local.push(
        `加载后页面自动滚动到 ${autoScrolled}px —— 检查初始化代码里的 scrollIntoView，` +
        `它会连带滚动页面视口；应改为只操作横向容器自身的 scrollLeft`
      );
    }
    if (info.hOverflow > 0) local.push(`横向溢出 ${info.hOverflow}px`);
    if (info.brokenImages.length) local.push(`图片加载失败: ${info.brokenImages.join(', ')}`);
    if (info.pendingImages.length) {
      // 不算致命错误：可能是网络慢。单独提示，重跑确认。
      console.log(`         ⚠️  ${info.pendingImages.length} 张图 20s 内未加载完（网络慢时会这样，重跑确认）: ${info.pendingImages.join(', ')}`);
    }
    if (info.unrevealed > 0) local.push(`${info.unrevealed} 个 .reveal 未触发（截图会是空白）`);
    if (info.smallTargets.length) local.push(`触控目标 < 32px: ${info.smallTargets.join(', ')}`);
    local.forEach((p) => problems.push(`[${name}] ${p}`));
  }

  await browser.close();
  if (problems.length) {
    console.error('\n发现问题：\n' + problems.map((p) => '  - ' + p).join('\n'));
    process.exit(1);
  }
  console.log('\n全部通过。截图在: ' + path.resolve(outDir));
})().catch((e) => { console.error(e); process.exit(2); });
