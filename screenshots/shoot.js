// Render the README screenshots.
//
//   npm i -D playwright && npx playwright install chromium
//   node shoot.js mock.html ./out
//
// Screenshots every element with class "shot" in the given HTML file,
// naming each PNG after its data-name attribute, at 3x device scale on a
// transparent background. Inter / Inter Display must be installed locally.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

(async () => {
  const input = process.argv[2] || 'mock.html';
  const outDir = process.argv[3] || './out';
  fs.mkdirSync(outDir, { recursive: true });

  const browser = await chromium.launch();
  const page = await browser.newPage({ deviceScaleFactor: 3 });
  await page.goto('file://' + path.resolve(input), { waitUntil: 'networkidle' });
  // hide the on-screen dev labels so README shots are clean phone-only frames
  await page.addStyleTag({ content: '.caption{display:none!important}' });
  await page.waitForTimeout(300); // let webfonts settle

  for (const el of await page.$$('.shot')) {
    const id = await el.getAttribute('data-name');
    await el.screenshot({ omitBackground: true, path: path.join(outDir, id + '.png') });
    console.log('wrote', id + '.png');
  }

  await browser.close();
})().catch(e => { console.error('ERR', e.message); process.exit(1); });
