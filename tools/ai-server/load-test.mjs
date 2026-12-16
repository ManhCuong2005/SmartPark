import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import path from "node:path";
import { fileURLToPath } from "node:url";
import sharp from "sharp";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const serverScript = path.join(__dirname, "server.mjs");
const PORT = 18787;
const BASE = `http://127.0.0.1:${PORT}`;

function percentile(sorted, p) {
  if (sorted.length === 0) return 0;
  const idx = Math.min(
    sorted.length - 1,
    Math.max(0, Math.ceil((p / 100) * sorted.length) - 1),
  );
  return sorted[idx];
}

async function waitForHealth(timeoutMs = 10_000) {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    try {
      const res = await fetch(`${BASE}/health`);
      if (res.ok) return res.json();
    } catch {
      /* retry */
    }
    await new Promise((r) => setTimeout(r, 200));
  }
  throw new Error("AI server did not become healthy in time.");
}

async function createTestFrameBase64() {
  const svg = `
    <svg width="640" height="400" xmlns="http://www.w3.org/2000/svg">
      <rect width="640" height="400" fill="#1e293b"/>
      <rect x="0" y="240" width="640" height="160" fill="#334155"/>
      <rect x="170" y="130" width="300" height="150" rx="14" fill="#2563eb"/>
      <rect x="210" y="150" width="220" height="54" rx="8" fill="#93c5fd"/>
      <rect x="265" y="232" width="110" height="32" rx="4" fill="#ffffff"/>
      <text x="320" y="254" text-anchor="middle" font-size="16" font-family="sans-serif" fill="#0f172a">43A12345</text>
    </svg>`;
  const buf = await sharp(Buffer.from(svg)).jpeg({ quality: 85 }).toBuffer();
  return buf.toString("base64");
}

async function run() {
  const child = spawn(process.execPath, [serverScript], {
    env: {
      ...process.env,
      SMARTPARK_AI_PORT: String(PORT),
      SMARTPARK_AI_HOST: "127.0.0.1",
      AI_PROVIDER: "onnx",
      AI_RATE_LIMIT_MAX: "35",
      AI_RATE_LIMIT_WINDOW_MS: "60000",
      AI_MAX_CONCURRENT_INFERENCE: "2",
      AI_MAX_VISION_QUEUE: "12",
    },
    stdio: ["ignore", "pipe", "pipe"],
  });

  let stderr = "";
  child.stderr.on("data", (d) => {
    stderr += d.toString();
  });

  try {
    // 1. Health check & security metadata
    const health = await waitForHealth();
    assert.equal(health.ok, true);
    assert.equal(health.embedded_models.ready, true);
    assert.equal(health.embedded_models.plate_ocr.exists, true);
    assert.equal(typeof health.gate.rtsp_supported, "boolean");
    assert.equal(health.security.max_concurrent_inference, 2);
    assert.equal(health.security.rate_limit_max, 35);
    assert.equal(health.gate.barrier_mode, "simulation");
    console.log(
      `PASS 1/5: /health reports ONNX + OCR model (${health.embedded_models.plate_ocr.size_mb}MB), rtsp=${health.gate.rtsp_supported}`,
    );

    const imageBase64 = await createTestFrameBase64();

    // 2. Single warm-up full ALPR (YOLOv8 ONNX + local offline Plate OCR)
    const t0 = Date.now();
    const singleResp = await fetch(`${BASE}/api/gate/analyze`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ lane_name: "Làn vào 1", image_base64: imageBase64 }),
    });
    const singleJson = await singleResp.json();
    assert.equal(singleResp.status, 200);
    assert.equal(singleJson.ok, true);
    assert.equal(singleJson.models_used.length, 3);
    assert.equal(singleJson.image_size.width, 640);
    assert.equal(singleJson.detected_plate, "43A12345");
    assert.equal(Array.isArray(singleJson.detections), true);
    console.log(
      `PASS 2/5: Full ALPR (YOLOv8 ONNX + Offline OCR) read "${singleJson.detected_plate}" in ${Date.now() - t0}ms (onnx=${singleJson.inference_ms}ms, ocr=${singleJson.ocr_ms}ms)`,
    );

    // 3. Concurrent ONNX vision burst (10 parallel requests through 2-slot queue)
    const burstSize = 10;
    const burstStart = Date.now();
    const burstLatencies = [];
    const burstResults = await Promise.all(
      Array.from({ length: burstSize }, async (_, idx) => {
        const reqStart = Date.now();
        const r = await fetch(`${BASE}/api/gate/analyze`, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            lane_name: `Làn ${(idx % 2) + 1}`,
            image_base64: imageBase64,
            skip_ocr: true,
          }),
        });
        const j = await r.json();
        burstLatencies.push(Date.now() - reqStart);
        return { status: r.status, ok: j.ok, inferenceMs: j.inference_ms };
      }),
    );
    const burstElapsed = Date.now() - burstStart;
    for (const r of burstResults) {
      assert.equal(r.status, 200);
      assert.equal(r.ok, true);
    }
    burstLatencies.sort((a, b) => a - b);
    const p50 = percentile(burstLatencies, 50);
    const p95 = percentile(burstLatencies, 95);
    const throughput = ((burstSize / burstElapsed) * 1000).toFixed(2);
    console.log(
      `PASS 3/5: Concurrent ONNX burst ${burstSize}/${burstSize} OK in ${burstElapsed}ms (p50=${p50}ms, p95=${p95}ms, ${throughput} frames/s)`,
    );

    // 4. Barrier trigger (open + close) and event log retrieval
    const openResp = await fetch(`${BASE}/api/gate/trigger`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        action: "open",
        lane_name: "Làn vào 1",
        plate: "43A12345",
        reason: "Load test open",
      }),
    });
    const openJson = await openResp.json();
    assert.equal(openResp.status, 200);
    assert.equal(openJson.event.action, "open");
    assert.equal(openJson.event.plate, "43A12345");

    const eventsResp = await fetch(`${BASE}/api/gate/events`);
    const eventsJson = await eventsResp.json();
    assert.equal(eventsResp.status, 200);
    assert.equal(eventsJson.events.length >= 1, true);
    console.log("PASS 4/5: Barrier trigger & /api/gate/events audit log OK");

    // 5. Rate limiter enforcement (exceed 35 requests/min)
    let got429 = false;
    let retryAfter = null;
    for (let i = 0; i < 35; i++) {
      const r = await fetch(`${BASE}/api/gate/events`);
      if (r.status === 429) {
        got429 = true;
        retryAfter = r.headers.get("retry-after");
        break;
      }
    }
    assert.equal(got429, true, "Expected HTTP 429 from rate limiter");
    assert.ok(Number(retryAfter) >= 1, "Expected valid Retry-After header");
    console.log(`PASS 5/5: Rate limiter enforced HTTP 429 (Retry-After=${retryAfter}s)`);

    // Verify final health metrics
    const finalHealth = await (await fetch(`${BASE}/health`)).json();
    assert.equal(finalHealth.metrics.active_inferences, 0);
    assert.equal(finalHealth.metrics.queued_inferences, 0);
    assert.equal(finalHealth.metrics.total_vision_runs, 1 + burstSize);
    assert.ok(finalHealth.metrics.rate_limited_requests >= 1);
    console.log(
      `ALL LOAD TESTS PASSED (avg_vision_ms=${finalHealth.metrics.avg_vision_ms}ms, total_requests=${finalHealth.metrics.total_requests})`,
    );
  } finally {
    child.kill("SIGTERM");
    if (stderr.trim()) console.error("[server stderr]", stderr.trim());
  }
}

run().catch((err) => {
  console.error("LOAD TEST FAILED:", err);
  process.exit(1);
});
