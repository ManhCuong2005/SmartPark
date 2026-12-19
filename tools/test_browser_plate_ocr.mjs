// Integration smoke test with synthetic plates, not an accuracy benchmark.
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createServer} from 'node:http';
import {chromium} from '../admin-web/node_modules/playwright/index.mjs';

const script = await readFile(new URL('../web/plate_ocr.js', import.meta.url));
const server = createServer((request, response) => {
 if (request.url === '/plate_ocr.js') {
  response.writeHead(200, {'Content-Type': 'application/javascript'}); response.end(script);
 } else {
  response.writeHead(200, {'Content-Type': 'text/html'});
  response.end('<!doctype html><html><head><meta charset="utf-8"></head><body><script src="/plate_ocr.js"></script></body></html>');
 }
});
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
let browser;
try {
 browser = await chromium.launch({channel: 'chrome', headless: true});
 const page = await browser.newPage();
 page.setDefaultTimeout(60000);
 await page.goto(`http://127.0.0.1:${server.address().port}`);
 const results = await page.evaluate(async () => {
  await SmartParkOCR.prepare();
  const output = [];
  for (const [name, texts, mirrored, fontSize = 86] of [
   ['single row', ['43A-123.45'], false],
   ['motorcycle', ['59-X1', '123.45'], false],
   ['front webcam', ['43A-123.45'], true],
   ['plate on car', ['43A-123.45'], false],
   ['small plate on car', ['43A-123.45'], false, 36],
   ['yellow plate on car', ['43A-123.45'], false],
   ['motorcycle plate on car', ['59-X1', '123.45'], false, 60],
   ['phone motorcycle', ['27-B1', '258.88'], false, 32],
   ['phone mirrored', ['37-K2', '456.78'], true, 32],
   ['phone narrow', ['27-B1', '258.88'], true, 32],
   ['outside guide', ['43A-123.45'], false, 72],
   ['clutter around plate on car', ['43A-123.45'], false, 60],
   ['tilted plate on car', ['43A-123.45'], false, 64],
   ['dim tilted plate on car', ['43A-123.45'], false, 64],
   ['blank frame', [], false],
  ]) {
   const canvas = document.createElement('canvas'); canvas.width = 1280; canvas.height = 720;
   const context = canvas.getContext('2d');
   context.fillStyle = 'white'; context.fillRect(0, 0, 1280, 720);
   if (name.includes('plate on car')) {
    const dim = name.startsWith('dim');
    context.fillStyle=dim ? '#25282c' : '#6a777e'; context.fillRect(0,0,1280,720);
    if (name.includes('tilted')) {
     context.translate(640,360); context.rotate(dim ? -.15 : .19); context.translate(-640,-360);
    }
    const factor=fontSize/86;
    const twoRows=texts.length===2;
    context.fillStyle=dim?'#878787':name.startsWith('yellow')?'#ffdf3a':'white';
    context.fillRect(640-320*factor,twoRows?250:390-110*factor,640*factor,twoRows?210:160*factor);
    if(name.startsWith('clutter')){
     context.fillStyle='white'; context.font='bold 30px Arial'; context.textAlign='center';
     context.fillText('SMARTPARK 2026',640,220); context.fillText('PARKING AREA',640,490);
    }
   }
   if (mirrored) { context.translate(1280, 0); context.scale(-1, 1); }
   if (name.startsWith('phone')) {
     // Simulate a two-line plate shown on a phone, with a bright bar and a dark outline.
     context.fillStyle = '#84a4a6'; context.fillRect(0,0,1280,720);
     context.translate(640,360); context.scale(1280/352,720/198);
     context.transform(1,.06,.05,1,0,9);
     context.fillStyle = '#1f1921'; context.fillRect(-54,-74,108,180);
     context.fillStyle = '#fff'; context.fillRect(-49,-66,98,14);
     context.fillRect(-48,-31,96,62);
     context.strokeStyle='#382843'; context.lineWidth=1.8; context.strokeRect(-45,-29,90,58);
     context.scale(name==='phone narrow' ? .57 : .72,1);
     context.fillStyle='#231933'; context.font='bold 31px Arial'; context.textAlign='center';
     context.fillText(texts[0],0,-3); context.fillText(texts[1],0,24);
   } else {
   context.fillStyle = 'black'; context.font = `bold ${fontSize}px Arial`; context.textAlign = 'center';
   texts.forEach((text, i) => context.fillText(text, 640, name === 'outside guide' ? 120 : texts.length === 1 ? 390 : 320 + i * 110));
   }
   const blob = await new Promise(resolve => canvas.toBlob(resolve, 'image/jpeg'));
   const start = performance.now();
   const result = JSON.parse(await SmartParkOCR.read(new Uint8Array(await blob.arrayBuffer()), mirrored));
   output.push({name, milliseconds: Math.round(performance.now() - start), ...result});
  }
  await SmartParkOCR.close();
  return output;
 });
 for (const result of results) {
  if (result.name === 'blank frame') { assert.equal(result.usable, false); continue; }
  assert.equal(result.usable, true);
  const expected = {'phone motorcycle':'27B125888','phone mirrored':'37K245678','phone narrow':'27B125888'};
  const plate = expected[result.name] ?? (result.name.startsWith('motorcycle') ? '59X112345' : '43A12345');
  assert.ok(result.texts.some(text => text.replace(/[^A-Z0-9]/g, '') === plate), result.name);
  if (result.name === 'outside guide') continue;
  assert.equal(result.lines.map(line => line.text).join('').replace(/[^A-Z0-9]/g, ''), plate, result.name);
  assert.ok(result.lines.every(line => line.left >= .1 && line.right <= .9 && line.top >= .25 && line.bottom <= .75));
  if (result.name.includes('tilted')) {
   const line = result.lines[0];
   assert.ok(line.characterHeight > .035 && line.characterHeight < .08);
   assert.ok(line.bottom - line.top > line.characterHeight * 1.5, 'restore tilted bounds in preview');
  }
 }
 console.log(JSON.stringify(results));
 console.log('PASS browser OCR: one row, two rows, phone with narrow lettering, mirrored webcam, dim and tilted plates, blank-frame rejection');
} finally {
 await browser?.close();
 await new Promise(resolve => server.close(resolve));
}
