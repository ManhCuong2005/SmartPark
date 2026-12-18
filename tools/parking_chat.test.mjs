import assert from 'node:assert/strict';
import { test } from 'node:test';

let handler;
const env = {
  GEMINI_API_KEY: 'test-key',
  SUPABASE_URL: 'https://db.example.invalid',
  SUPABASE_ANON_KEY: 'test-publishable',
};
globalThis.Deno = {
  env: { get: (name) => env[name] },
  serve: (callback) => { handler = callback; },
};
await import('../supabase/functions/parking-chat/index.ts');

test('chat authenticates, maps Gemini output to a real lot and validates Vietnamese time', async (t) => {
  const lot = { id: '20000000-0000-0000-0000-000000000001', name: 'Bãi A', area: 'Đà Nẵng', car_rate: 10000, motorcycle_rate: 5000 };
  const otherLot = { ...lot, id: 'other', name: 'Bãi B', area: 'Hội An' };
  const dragonBridge = { ...lot, id: 'dragon-bridge', name: '[DEMO] SmartPark Cầu Rồng', area: 'Khu vực đường Trần Hưng Đạo, Sơn Trà' };
  const beginning = new Date(Date.now() + 86400_000 + 7 * 3600_000).toISOString().slice(0, 10);
  const conversation = [
    { role: 'user', text: 'Đặt ô tô ở Bãi A' },
    { role: 'model', text: 'Bạn đến và rời bãi lúc mấy giờ?' },
    { role: 'user', text: 'Ngày mai 8h đến 10h' },
  ];
  const output = {
    intent: 'booking', lot: 0, kind: 'car',
    start: `${beginning}T08:00`, end: `${beginning}T10:00`,
  };
  let authenticated = true;
  let geminiStatus = 200;
  let calls = 0;
  let models = [];
  t.mock.method(globalThis, 'fetch', async (url, options) => {
    if (url.startsWith(env.SUPABASE_URL)) {
      assert.equal(options.headers.authorization, 'Bearer customer-token');
      if (url.endsWith('/auth/v1/user')) {
        return Response.json({}, { status: authenticated ? 200 : 401 });
      }
      assert.match(url, /parking_lots\?select=id,name,area,car_rate,motorcycle_rate&enabled=eq.true/);
      return Response.json([lot, otherLot, dragonBridge]);
    }
    calls++;
    assert.match(url, /generativelanguage\.googleapis\.com.*:generateContent$/);
    models.push(new URL(url).pathname.split('/').pop().split(':')[0]);
    assert.equal(options.method, 'POST');
    assert.equal(options.headers['x-goog-api-key'], env.GEMINI_API_KEY);
    const request = JSON.parse(options.body);
    assert.deepEqual(request.contents, conversation.map(({ role, text }) => ({
      role, parts: [{ text }],
    })));
    assert.match(request.systemInstruction.parts[0].text, /Bãi A/);
    assert.ok(!options.body.includes(lot.id));
    return Response.json({
      candidates: [{ content: { parts: [{ text: JSON.stringify(output) }] } }],
    }, {
      status: geminiStatus === 503 && models.at(-1) === 'gemini-3.1-flash-lite'
        ? 200 : geminiStatus,
    });
  });
  const request = (messages = conversation) => new Request('https://edge.example.invalid', {
    method: 'POST',
    headers: { authorization: 'Bearer customer-token' },
    body: JSON.stringify({ messages }),
  });
  const ask = async (text) => {
    const response = await handler(request([{ role: 'user', text }]));
    assert.equal(response.status, 200);
    return response.json();
  };

  const valid = await handler(request());
  assert.equal(valid.status, 200);
  const booking = {
    intent: 'booking', lot, kind: 'car', current: false,
    start: `${beginning}T01:00:00.000Z`, end: `${beginning}T03:00:00.000Z`,
  };
  assert.deepEqual(await valid.json(), booking);
  output.start = '2027-02-30T08:00';
  const badDate = await handler(request());
  assert.match((await badDate.json()).reply, /giờ vào và giờ ra hợp lệ/);
  output.lot = 100;
  const badLot = await handler(request());
  assert.match((await badLot.json()).reply, /Bạn muốn xem bãi nào/);

  Object.assign(output, { intent: 'answer', reply: 'Bạn muốn tìm bãi ở khu vực nào?' });
  models = [];
  geminiStatus = 503;
  const recovered = await handler(request());
  assert.equal(recovered.status, 200);
  assert.deepEqual(await recovered.json(), { reply: output.reply });
  assert.deepEqual(models, ['gemini-3.5-flash-lite', 'gemini-3.1-flash-lite']);

  geminiStatus = 429;
  const busy = await handler(request());
  assert.equal(busy.status, 200);
  assert.deepEqual(await busy.json(), booking);

  delete env.GEMINI_API_KEY;
  assert.match((await ask('xin chào')).reply, /Chào bạn/);
  const inArea = await ask('Tìm bãi ở Hội An');
  assert.match(inArea.reply, /Bãi B/);
  assert.doesNotMatch(inArea.reply, /Bãi A/);
  assert.equal((await ask('Bãi A ở Hội An còn chỗ không?')).intent, undefined);
  assert.match((await ask('Giá xe máy Bãi A')).reply, /5\.000 đ\/giờ/);
  const current = await ask('Bai A con cho xe may khong?');
  assert.equal(current.current, true);
  assert.equal(current.intent, 'availability');
  assert.equal(current.kind, 'motorcycle');
  assert.equal(current.lot.id, lot.id);
  assert.equal(Date.parse(current.end) - Date.parse(current.start), 60_000);
  for (const question of ['cầu rồng đồ còn chỗ ko', 'cau rong con cho ko']) {
    const bridge = await ask(question);
    assert.equal(bridge.intent, 'availability');
    assert.equal(bridge.current, true);
    assert.equal(bridge.lot.id, dragonBridge.id);
  }
  assert.match((await ask('Bãi A còn chỗ chiều mai không?')).reply, /Bạn muốn xem Bãi A lúc nào/);
  assert.match((await ask('Bãi A còn chỗ lúc 8 không?')).reply, /Bạn muốn xem Bãi A lúc nào/);
  assert.match((await ask('Bãi A ngày mai 8h tối đến 10h tối')).reply, /Bạn muốn xem Bãi A lúc nào/);
  const scheduled = await ask('Bãi A ngày mai 08:00 đến 10:00 còn chỗ ô tô không?');
  assert.deepEqual(scheduled, {
    intent: 'availability', lot, kind: 'car', current: false,
    start: `${beginning}T01:00:00.000Z`, end: `${beginning}T03:00:00.000Z`,
  });
  authenticated = false;
  const unauthorized = await handler(request());
  assert.equal(unauthorized.status, 401);
  assert.equal(calls, 6);
});
