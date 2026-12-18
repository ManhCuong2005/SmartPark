// Run against the Flutter web server with node tools/test_web_viewport.mjs.
import {chromium, expect} from '../admin-web/node_modules/@playwright/test/index.mjs';

const browser = await chromium.launch({channel: 'chrome', headless: true});
try {
  const viewport = {width: 393, height: 852};
  const page = await browser.newPage({viewport, isMobile: true, hasTouch: true});
  const cdp = await page.context().newCDPSession(page);
  await page.goto(process.argv[2] ?? 'http://127.0.0.1:8081');
  const view = page.locator('flutter-view canvas').first();
  await view.waitFor({timeout: 90000});
  for (const deviceScaleFactor of [1, 3, 2, 1]) {
    await cdp.send('Emulation.setDeviceMetricsOverride', {
      ...viewport, deviceScaleFactor, mobile: true,
    });
    await expect.poll(() => view.evaluate(canvas => {
      const {width, height} = canvas.getBoundingClientRect();
      return [width, height, canvas.width, canvas.height];
    })).toEqual([
      viewport.width, viewport.height,
      viewport.width * deviceScaleFactor, viewport.height * deviceScaleFactor,
    ]);
    console.log(`PASS full viewport at ${deviceScaleFactor}x`);
  }
} finally {
  await browser.close();
}
