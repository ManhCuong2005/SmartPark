import crypto from "node:crypto";
import { spawn, spawnSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { GoogleGenAI } from "@google/genai";
import { createClient } from "@supabase/supabase-js";
import {
  analyzeParkingImageOnnx,
  buildOnnxIncidentTriage,
  getEmbeddedModelsStatus,
} from "./yolo-onnx.mjs";
import {
  getOcrModelStatus,
  recognizeVietnamesePlate,
  terminateOcrWorker,
} from "./plate-ocr.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, "..", "..");

// Load .env.local or .env from repo root (never committed to Git).
function loadEnvFile(filePath) {
  if (!fs.existsSync(filePath)) return;
  const content = fs.readFileSync(filePath, "utf8");
  for (const rawLine of content.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith("#")) continue;
    const eq = line.indexOf("=");
    if (eq <= 0) continue;
    const key = line.slice(0, eq).trim();
    let val = line.slice(eq + 1).trim();
    if (
      (val.startsWith('"') && val.endsWith('"')) ||
      (val.startsWith("'") && val.endsWith("'"))
    ) {
      val = val.slice(1, -1);
    }
    if (!process.env[key]) process.env[key] = val;
  }
}
loadEnvFile(path.join(repoRoot, ".env.local"));
loadEnvFile(path.join(repoRoot, ".env"));

const PORT = Number(process.env.SMARTPARK_AI_PORT || 8787);
const HOST = process.env.SMARTPARK_AI_HOST || "127.0.0.1";
const AI_PROVIDER = (process.env.AI_PROVIDER || "auto").toLowerCase(); // auto | ollama | gemini
const OLLAMA_URL = (
  process.env.OLLAMA_URL || "http://127.0.0.1:11434"
).replace(/\/+$/, "");
const OLLAMA_MODEL = process.env.OLLAMA_MODEL || "gemma3:4b";
const OLLAMA_VISION_MODEL = process.env.OLLAMA_VISION_MODEL || OLLAMA_MODEL;
const GEMINI_MODEL = process.env.GEMINI_MODEL || "gemini-4-hydrogen";

const SUPABASE_URL =
  process.env.SUPABASE_URL || "https://odpxmbkzdqutxitsdfaw.supabase.co";
const SUPABASE_PUBLISHABLE_KEY =
  process.env.SUPABASE_PUBLISHABLE_KEY ||
  "sb_publishable_FW7A4HEtGwng-PPHQVZzsg_6WQx6Zd0";

const MAX_TOOL_ROUNDS = 4;
const MAX_BODY_BYTES = 7_500_000;
const MAX_IMAGE_BASE64_CHARS = 5_500_000;
const SESSION_TTL_MS = 30 * 60 * 1000;
const MAX_SESSIONS = 100;

// Security, Rate Limiting, Vision Concurrency Queue & Gate Barrier Config
const AI_CORS_ORIGINS = (process.env.AI_CORS_ORIGINS || "")
  .split(",")
  .map((s) => s.trim())
  .filter(Boolean);
const AI_RATE_LIMIT_WINDOW_MS = Math.max(
  1000,
  Number(process.env.AI_RATE_LIMIT_WINDOW_MS || 60_000),
);
const AI_RATE_LIMIT_MAX = Math.max(
  5,
  Number(process.env.AI_RATE_LIMIT_MAX || 120),
);
const AI_MAX_CONCURRENT_INFERENCE = Math.max(
  1,
  Number(process.env.AI_MAX_CONCURRENT_INFERENCE || 2),
);
const AI_MAX_VISION_QUEUE = Math.max(
  2,
  Number(process.env.AI_MAX_VISION_QUEUE || 12),
);
const AI_REQUIRE_AUTH =
  String(process.env.AI_REQUIRE_AUTH || "").toLowerCase() === "true";
const AI_GATE_TOKEN = (process.env.AI_GATE_TOKEN || "").trim();
const BARRIER_WEBHOOK_URL = (process.env.BARRIER_WEBHOOK_URL || "").trim();
const BARRIER_WEBHOOK_SECRET = (process.env.BARRIER_WEBHOOK_SECRET || "").trim();
const MAX_GATE_EVENTS = 100;

const metricsState = {
  startedAt: new Date().toISOString(),
  totalRequests: 0,
  rateLimitedRequests: 0,
  activeInferences: 0,
  queuedInferences: 0,
  totalVisionRuns: 0,
  totalVisionMs: 0,
};

// Bounded sliding-window rate limiter per client IP
const rateBuckets = new Map();
function checkRateLimit(req) {
  const forwarded = String(req.headers["x-forwarded-for"] || "")
    .split(",")[0]
    .trim();
  const ip = forwarded || req.socket?.remoteAddress || "unknown";
  const now = Date.now();
  const cutoff = now - AI_RATE_LIMIT_WINDOW_MS;
  let hits = rateBuckets.get(ip);
  if (!hits) {
    hits = [];
    rateBuckets.set(ip, hits);
  }
  while (hits.length > 0 && hits[0] <= cutoff) hits.shift();
  if (hits.length >= AI_RATE_LIMIT_MAX) {
    metricsState.rateLimitedRequests += 1;
    const retryAfterSec = Math.max(
      1,
      Math.ceil((hits[0] + AI_RATE_LIMIT_WINDOW_MS - now) / 1000),
    );
    return { allowed: false, retryAfterSec };
  }
  hits.push(now);
  if (rateBuckets.size > 1000) {
    for (const [key, list] of rateBuckets) {
      if (list.length === 0 || list[list.length - 1] <= cutoff) {
        rateBuckets.delete(key);
      }
    }
  }
  return { allowed: true, retryAfterSec: 0 };
}

// Bounded ONNX inference concurrency limiter to prevent RAM exhaustion under bursts
const visionWaiters = [];
async function runWithVisionSlot(fn) {
  if (metricsState.activeInferences >= AI_MAX_CONCURRENT_INFERENCE) {
    if (visionWaiters.length >= AI_MAX_VISION_QUEUE) {
      const err = new Error(
        "Máy chủ AI Vision đang bận xử lý nhiều ảnh cùng lúc. Vui lòng thử lại sau ít giây.",
      );
      err.statusCode = 503;
      throw err;
    }
    metricsState.queuedInferences += 1;
    await new Promise((resolve) => visionWaiters.push(resolve));
    metricsState.queuedInferences = Math.max(
      0,
      metricsState.queuedInferences - 1,
    );
  }
  metricsState.activeInferences += 1;
  const started = Date.now();
  try {
    return await fn();
  } finally {
    const elapsed = Date.now() - started;
    metricsState.totalVisionRuns += 1;
    metricsState.totalVisionMs += elapsed;
    metricsState.activeInferences = Math.max(
      0,
      metricsState.activeInferences - 1,
    );
    const next = visionWaiters.shift();
    if (next) next();
  }
}

// Ring buffer of gate camera / barrier control events
const gateEvents = [];
function pushGateEvent(event) {
  gateEvents.unshift(event);
  if (gateEvents.length > MAX_GATE_EVENTS) gateEvents.length = MAX_GATE_EVENTS;
}

// In-memory multi-turn conversation store for Ollama sessions (user-scoped).
const ollamaSessions = new Map();

function pruneSessions() {
  const now = Date.now();
  for (const [id, s] of ollamaSessions) {
    if (now - s.updatedAt > SESSION_TTL_MS) ollamaSessions.delete(id);
  }
  while (ollamaSessions.size > MAX_SESSIONS) {
    const oldest = ollamaSessions.keys().next().value;
    if (oldest) ollamaSessions.delete(oldest);
    else break;
  }
}

function buildSecurityHeaders(req) {
  const origin = String(req?.headers?.origin || "");
  let allowOrigin = "*";
  if (AI_CORS_ORIGINS.length > 0) {
    allowOrigin = AI_CORS_ORIGINS.includes(origin)
      ? origin
      : AI_CORS_ORIGINS[0];
  }
  return {
    "Access-Control-Allow-Origin": allowOrigin,
    ...(AI_CORS_ORIGINS.length > 0 ? { Vary: "Origin" } : {}),
    "Access-Control-Allow-Headers":
      "authorization, x-client-info, apikey, content-type, x-gate-token",
    "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
  };
}

function sendJson(res, status, payload, req = null, extraHeaders = {}) {
  res.writeHead(status, {
    ...buildSecurityHeaders(req),
    "Content-Type": "application/json; charset=utf-8",
    ...extraHeaders,
  });
  res.end(JSON.stringify(payload));
}

function isLoopbackRequest(req) {
  const ip = String(req.socket?.remoteAddress || "");
  return (
    ip === "127.0.0.1" ||
    ip === "::1" ||
    ip === "::ffff:127.0.0.1"
  );
}

async function authorizeGateRequest(req) {
  if (AI_GATE_TOKEN) {
    const headerToken = String(req.headers["x-gate-token"] || "").trim();
    const bearer = String(req.headers.authorization || "").replace(/^Bearer\s+/i, "").trim();
    if (headerToken === AI_GATE_TOKEN || bearer === AI_GATE_TOKEN) {
      return { ok: true, actor: "gate-token" };
    }
  }
  const authHeader = req.headers.authorization;
  if (authHeader && authHeader.startsWith("Bearer ")) {
    try {
      const supabase = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
        global: { headers: { Authorization: authHeader } },
      });
      const {
        data: { user },
        error,
      } = await supabase.auth.getUser();
      if (!error && user) return { ok: true, actor: user.email || user.id };
    } catch {
      /* Fall through to loopback check if local dev */
    }
  }
  if (!AI_REQUIRE_AUTH && !AI_GATE_TOKEN && isLoopbackRequest(req)) {
    return { ok: true, actor: "local-console" };
  }
  return {
    ok: false,
    error: "Yêu cầu đăng nhập chủ bãi/nhân viên hoặc X-Gate-Token hợp lệ.",
  };
}

function stripDataUriBase64(input) {
  const raw = String(input ?? "").trim();
  const comma = raw.indexOf(",");
  if (raw.startsWith("data:") && comma > 0) {
    return raw.slice(comma + 1).trim();
  }
  return raw;
}

let ffmpegAvailableCache = null;
function isFfmpegAvailable() {
  if (ffmpegAvailableCache !== null) return ffmpegAvailableCache;
  try {
    const check = spawnSync("ffmpeg", ["-version"], {
      stdio: "ignore",
      timeout: 2000,
    });
    ffmpegAvailableCache = check.status === 0;
  } catch {
    ffmpegAvailableCache = false;
  }
  return ffmpegAvailableCache;
}

function captureRtspFrameBase64(rtspUrl) {
  return new Promise((resolve, reject) => {
    if (!isFfmpegAvailable()) {
      reject(
        new Error(
          "Máy chủ chưa cài ffmpeg để đọc luồng RTSP. Hãy cài ffmpeg vào PATH hoặc dùng URL HTTP Snapshot của camera.",
        ),
      );
      return;
    }
    const args = [
      "-rtsp_transport",
      "tcp",
      "-i",
      rtspUrl,
      "-frames:v",
      "1",
      "-f",
      "image2pipe",
      "-vcodec",
      "mjpeg",
      "-q:v",
      "3",
      "-",
    ];
    const child = spawn("ffmpeg", args, { stdio: ["ignore", "pipe", "pipe"] });
    const chunks = [];
    let total = 0;
    let stderr = "";
    const timer = setTimeout(() => {
      child.kill("SIGKILL");
      reject(new Error("Quá thời gian kết nối luồng RTSP (6 giây)."));
    }, 6000);

    child.stdout.on("data", (chunk) => {
      total += chunk.length;
      if (total > 5_000_000) {
        clearTimeout(timer);
        child.kill("SIGKILL");
        reject(new Error("Khung hình RTSP vượt quá 5MB."));
        return;
      }
      chunks.push(chunk);
    });
    child.stderr.on("data", (d) => {
      if (stderr.length < 500) stderr += d.toString();
    });
    child.on("error", (err) => {
      clearTimeout(timer);
      reject(new Error(`Không chạy được ffmpeg cho RTSP: ${err.message}`));
    });
    child.on("close", (code) => {
      clearTimeout(timer);
      const buf = Buffer.concat(chunks);
      if (code !== 0 || buf.length === 0) {
        reject(
          new Error(
            `Không đọc được khung hình từ RTSP (code=${code}). Kiểm tra URL/mật khẩu camera.`,
          ),
        );
        return;
      }
      resolve({
        base64: buf.toString("base64"),
        mimeType: "image/jpeg",
      });
    });
  });
}

async function fetchCameraSnapshotBase64(snapshotUrl) {
  let parsed;
  try {
    parsed = new URL(snapshotUrl);
  } catch {
    throw new Error("URL camera không hợp lệ.");
  }
  if (parsed.protocol === "rtsp:" || parsed.protocol === "rtsps:") {
    return captureRtspFrameBase64(parsed.toString());
  }
  if (!["http:", "https:"].includes(parsed.protocol)) {
    throw new Error(
      "Chỉ hỗ trợ URL http://, https:// (HTTP Snapshot) hoặc rtsp:// (Camera IP).",
    );
  }
  const resp = await fetch(parsed.toString(), {
    signal: AbortSignal.timeout(5000),
  });
  if (!resp.ok) {
    throw new Error(`Không tải được ảnh từ camera (${resp.status}).`);
  }
  const buf = Buffer.from(await resp.arrayBuffer());
  if (buf.length === 0) throw new Error("Ảnh snapshot từ camera bị rỗng.");
  if (buf.length > 5_000_000) {
    throw new Error("Ảnh từ camera vượt quá giới hạn 5MB.");
  }
  const mimeType = resp.headers.get("content-type")?.split(";")[0] || "image/jpeg";
  return { base64: buf.toString("base64"), mimeType };
}

async function handleGateAnalyze(body) {
  const laneName = String(body.lane_name ?? "Làn vào 1").trim().slice(0, 60);
  const lotId = body.lot_id ? String(body.lot_id) : null;
  let imageBase64 = stripDataUriBase64(body.image_base64 ?? "");
  let previewDataUrl = null;
  const snapshotUrl = String(body.snapshot_url ?? "").trim();
  const runOcr = body.skip_ocr !== true;

  if (!imageBase64 && snapshotUrl) {
    const fetched = await fetchCameraSnapshotBase64(snapshotUrl);
    imageBase64 = fetched.base64;
    previewDataUrl = `data:${fetched.mimeType};base64,${fetched.base64}`;
  }
  if (!imageBase64) {
    return {
      status: 400,
      body: { error: "Cần cung cấp image_base64 hoặc snapshot_url (HTTP/RTSP) từ camera." },
    };
  }
  if (imageBase64.length > MAX_IMAGE_BASE64_CHARS) {
    return {
      status: 413,
      body: { error: "Ảnh quá lớn (tối đa ~4MB). Hãy giảm độ phân giải camera." },
    };
  }
  const embedded = getEmbeddedModelsStatus();
  if (!embedded.ready) {
    return {
      status: 503,
      body: { error: "Thiếu file model models/yolov8n.onnx trong dự án." },
    };
  }

  const { vision, ocr } = await runWithVisionSlot(async () => {
    const v = await analyzeParkingImageOnnx(imageBase64);
    const o = runOcr
      ? await recognizeVietnamesePlate(
          Buffer.from(imageBase64, "base64"),
          v.plates,
        )
      : {
          detected_plate: "",
          plate_candidates: [],
          ocr_ms: 0,
          ocr_available: getOcrModelStatus().exists,
        };
    return { vision: v, ocr: o };
  });
  const w = Math.max(1, vision.image_size?.width || 640);
  const h = Math.max(1, vision.image_size?.height || 480);
  const toPct = (box) => ({
    x: Number(((box.x1 / w) * 100).toFixed(2)),
    y: Number(((box.y1 / h) * 100).toFixed(2)),
    w: Number((((box.x2 - box.x1) / w) * 100).toFixed(2)),
    h: Number((((box.y2 - box.y1) / h) * 100).toFixed(2)),
  });

  const vehicleLabels = new Set(["car", "motorcycle", "bicycle", "bus", "truck"]);
  const detections = [
    ...(vision.objects ?? []).map((o) => ({
      kind: vehicleLabels.has(o.label) ? "vehicle" : "other",
      label: o.label,
      label_vi: o.label_vi,
      confidence: o.confidence,
      box: o.box,
      box_pct: toPct(o.box),
    })),
    ...(vision.plates ?? []).map((p) => ({
      kind: "plate",
      label: p.label,
      label_vi: p.label_vi,
      confidence: p.confidence,
      box: p.box,
      box_pct: toPct(p.box),
    })),
  ];

  return {
    status: 200,
    body: {
      ok: true,
      lane_name: laneName,
      lot_id: lotId,
      captured_at: new Date().toISOString(),
      inference_ms: vision.inference_ms,
      ocr_ms: ocr.ocr_ms,
      detected_plate: ocr.detected_plate,
      plate_candidates: ocr.plate_candidates,
      image_size: vision.image_size,
      models_used: [
        ...vision.models_used,
        ...(ocr.ocr_available ? ["models/eng.traineddata.gz"] : []),
      ],
      counts: vision.counts,
      dominant_vehicle_kind: vision.dominant_vehicle_kind,
      overlapping_vehicles: vision.overlapping_vehicles,
      detections,
      ...(previewDataUrl ? { preview_data_url: previewDataUrl } : {}),
    },
  };
}

async function handleGateTrigger(body, actor) {
  const action = body.action === "close" ? "close" : "open";
  const laneName = String(body.lane_name ?? "Làn vào 1").trim().slice(0, 60);
  const lotId = body.lot_id ? String(body.lot_id) : null;
  const lotName = body.lot_name ? String(body.lot_name).slice(0, 80) : "";
  const plate = String(body.plate ?? "")
    .toUpperCase()
    .replace(/[^A-Z0-9]/g, "")
    .slice(0, 15);
  const bookingId = body.booking_id ? String(body.booking_id).slice(0, 48) : null;
  const reason = String(body.reason ?? "Điều khiển từ màn hình Camera làn xe")
    .trim()
    .slice(0, 160);

  const eventPayload = {
    id: `gate-${crypto.randomUUID().slice(0, 8)}`,
    timestamp: new Date().toISOString(),
    action,
    lane_name: laneName,
    lot_id: lotId,
    lot_name: lotName,
    plate,
    booking_id: bookingId,
    reason,
    actor,
    mode: BARRIER_WEBHOOK_URL ? "webhook" : "simulation",
    delivered: true,
    detail: BARRIER_WEBHOOK_URL
      ? "Đã gửi lệnh tới bộ điều khiển barrier."
      : "Chế độ mô phỏng cục bộ (chưa cấu hình BARRIER_WEBHOOK_URL).",
  };

  if (BARRIER_WEBHOOK_URL) {
    const serialized = JSON.stringify(eventPayload);
    const headers = { "Content-Type": "application/json" };
    if (BARRIER_WEBHOOK_SECRET) {
      headers["X-SmartPark-Signature"] = crypto
        .createHmac("sha256", BARRIER_WEBHOOK_SECRET)
        .update(serialized)
        .digest("hex");
    }
    try {
      const resp = await fetch(BARRIER_WEBHOOK_URL, {
        method: "POST",
        headers,
        body: serialized,
        signal: AbortSignal.timeout(4000),
      });
      eventPayload.delivered = resp.ok;
      eventPayload.detail = resp.ok
        ? `Thiết bị barrier phản hồi OK (${resp.status}).`
        : `Thiết bị barrier trả lỗi HTTP ${resp.status}.`;
    } catch (err) {
      eventPayload.delivered = false;
      eventPayload.detail = `Không kết nối được thiết bị barrier: ${err instanceof Error ? err.message : String(err)}`;
    }
  }

  pushGateEvent(eventPayload);
  return {
    status: eventPayload.delivered ? 200 : 502,
    body: { ok: eventPayload.delivered, event: eventPayload },
  };
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on("data", (chunk) => {
      total += chunk.length;
      if (total > MAX_BODY_BYTES) {
        reject(new Error("Payload quá lớn (tối đa 7MB)."));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on("end", () => {
      try {
        const text = Buffer.concat(chunks).toString("utf8");
        resolve(text ? JSON.parse(text) : {});
      } catch {
        reject(new Error("Payload JSON không hợp lệ."));
      }
    });
    req.on("error", reject);
  });
}

function localDateIso(value = new Date()) {
  const d = new Date(value);
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, "0");
  const day = String(d.getDate()).padStart(2, "0");
  return `${y}-${m}-${day}`;
}

function haversineKm(lat1, lon1, lat2, lon2) {
  const toRad = (deg) => (deg * Math.PI) / 180;
  const R = 6371;
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) ** 2;
  return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

// ============================================================================
// Provider Resolution: Ollama Local Model (0 API key) vs Gemini API
// ============================================================================
async function inspectOllama() {
  try {
    const resp = await fetch(`${OLLAMA_URL}/api/tags`, {
      signal: AbortSignal.timeout(1500),
    });
    if (!resp.ok) return { reachable: false, installed: [] };
    const data = await resp.json();
    const installed = (data.models ?? []).map((m) => String(m.name ?? ""));
    return { reachable: true, installed };
  } catch {
    return { reachable: false, installed: [] };
  }
}

function pickOllamaModel(installed, preferred) {
  if (installed.length === 0) return preferred;
  const exact = installed.find(
    (m) => m === preferred || m === `${preferred}:latest`,
  );
  if (exact) return exact;
  const prefix = installed.find((m) =>
    m.startsWith(preferred.split(":")[0] + ":"),
  );
  if (prefix) return prefix;
  return installed[0];
}

async function resolveProvider() {
  const geminiKey = process.env.GEMINI_API_KEY || process.env.GOOGLE_API_KEY;
  const embedded = getEmbeddedModelsStatus();

  if (AI_PROVIDER === "onnx" || AI_PROVIDER === "local") {
    return {
      kind: "local-onnx",
      model: "yolov8n.onnx + license_plate_yolo.onnx",
      embedded,
    };
  }
  if (AI_PROVIDER === "gemini") {
    if (!geminiKey) {
      throw new Error(
        "AI_PROVIDER=gemini nhưng chưa có GEMINI_API_KEY trong .env.local.",
      );
    }
    return { kind: "gemini", apiKey: geminiKey, model: GEMINI_MODEL, embedded };
  }

  const ollama = await inspectOllama();
  if (AI_PROVIDER === "ollama") {
    if (!ollama.reachable || ollama.installed.length === 0) {
      throw new Error(
        `Chưa có model Ollama tại ${OLLAMA_URL}. Cài Ollama rồi chạy: ollama pull ${OLLAMA_MODEL}`,
      );
    }
    return {
      kind: "ollama",
      model: pickOllamaModel(ollama.installed, OLLAMA_MODEL),
      visionModel: pickOllamaModel(ollama.installed, OLLAMA_VISION_MODEL),
      installed: ollama.installed,
      embedded,
    };
  }

  // auto mode: Ollama local LLM -> Gemini API -> Built-in embedded ONNX + Local Engine (works with 0 setup!)
  if (ollama.reachable && ollama.installed.length > 0) {
    return {
      kind: "ollama",
      model: pickOllamaModel(ollama.installed, OLLAMA_MODEL),
      visionModel: pickOllamaModel(ollama.installed, OLLAMA_VISION_MODEL),
      installed: ollama.installed,
      embedded,
    };
  }
  if (geminiKey) {
    return { kind: "gemini", apiKey: geminiKey, model: GEMINI_MODEL, embedded };
  }
  return {
    kind: "local-onnx",
    model: embedded.ready
      ? "yolov8n.onnx + license_plate_yolo.onnx"
      : "smartpark-local-engine",
    embedded,
  };
}

function formatVnd(n) {
  return `${Math.round(Number(n || 0)).toLocaleString("vi-VN")}đ`;
}

function answerAdminLocally(metrics, message) {
  const q = message.toLowerCase();
  const ov = metrics.getOverview();
  const rev = metrics.getRevenue();
  const health = metrics.getHealth();
  const incidents = metrics.listIncidents("all");

  if (/rủi ro|quá tải|no-show|bất thường|sức khỏe|cảnh báo/i.test(q)) {
    const lines = [
      `Phân tích vận hành hệ thống (${ov.date}):`,
      `• Vé quá hẹn 1h chưa check-in (No-show): ${health.overdue_no_show_bookings} vé`,
      `• Tỷ lệ hủy vé: ${health.cancellation_rate_percent}% (trên ${health.total_bookings_analyzed} vé)`,
      `• Sự cố chưa xử lý: ${health.unresolved_incidents} vụ`,
      health.congested_lots.length
        ? `• Bãi đang quá tải (≥85%): ${health.congested_lots.map((l) => `${l.lot_name} (${l.occupancy_percent}%)`).join(", ")}`
        : "• Không có bãi nào quá tải (≥85%).",
      health.underutilized_lots.length
        ? `• Bãi đang ít khách (≤20%): ${health.underutilized_lots.map((l) => `${l.lot_name} (${l.occupancy_percent}%)`).join(", ")}`
        : "• Mức sử dụng các bãi đang phân bổ ổn định.",
    ];
    return lines.join("\n");
  }

  if (/doanh thu|tiền|báo cáo|so sánh|tháng/i.test(q)) {
    const topLots = rev.by_lot
      .map(
        (l, idx) =>
          `  ${idx + 1}. ${l.lot_name}: ${formatVnd(l.revenue_vnd)} (${l.transactions} lượt)`,
      )
      .join("\n");
    return [
      `Báo cáo doanh thu tháng ${rev.month}:`,
      `• Tổng doanh thu tiền mặt: ${formatVnd(rev.total_revenue_vnd)} (${rev.paid_transactions} giao dịch)`,
      `• Trung bình mỗi lượt: ${formatVnd(rev.average_ticket_vnd)}`,
      `• Doanh thu hôm nay (${ov.date}): ${formatVnd(ov.day_revenue_vnd)}`,
      rev.by_lot.length ? `• Xếp hạng theo bãi:\n${topLots}` : "• Chưa có bãi đỗ nào.",
    ].join("\n");
  }

  if (/sự cố|incident|hư hỏng|sai ô|ưu tiên/i.test(q)) {
    const pending = incidents.filter((i) => i.status !== "resolved");
    if (!pending.length) {
      return `Hiện không có sự cố nào tồn đọng (tổng ${incidents.length} sự cố đã được xử lý).`;
    }
    const items = pending
      .slice(0, 8)
      .map(
        (i, idx) =>
          `  ${idx + 1}. [${i.lot_name}] (${i.status === "open" ? "Mới" : "Đang xử lý"}) ${i.category}: ${i.description}`,
      )
      .join("\n");
    return `Có ${pending.length} sự cố cần ưu tiên xử lý:\n${items}`;
  }

  return [
    `Tổng quan vận hành SmartPark (${ov.date}):`,
    `• Bãi hoạt động: ${ov.active_lots}/${ov.total_lots} bãi · Nhân sự đang trực: ${ov.active_staff_assignments}`,
    `• Công suất hiện tại: ${ov.occupied_slots}/${ov.total_enabled_slots} ô (${ov.occupancy_percent}%) · ${ov.parked_vehicles} xe đang trong bãi, ${ov.confirmed_waiting} vé chờ vào`,
    `• Doanh thu hôm nay: ${formatVnd(ov.day_revenue_vnd)} · Tháng này: ${formatVnd(ov.month_revenue_vnd)}`,
    `• Sự cố cần theo dõi: ${ov.open_incidents} mới, ${ov.in_progress_incidents} đang xử lý`,
    ov.lots.length
      ? `• Chi tiết bãi: ${ov.lots.map((l) => `${l.name} (trống ${l.free_slots}/${l.enabled_slots})`).join(" · ")}`
      : "",
  ]
    .filter(Boolean)
    .join("\n");
}

function answerCustomerLocally(allLots, message) {
  const q = message.toLowerCase();
  const wantsMoto = /xe\s*máy|moto|scooter/i.test(q);
  const hoursMatch = q.match(/(\d+(?:[.,]\d+)?)\s*(?:tiếng|giờ|h\b)/i);
  const hours = hoursMatch ? Number(hoursMatch[1].replace(",", ".")) : null;
  const maxRateMatch = q.match(/(?:dưới|tối đa|<=?)\s*(\d+(?:[.,]\d+)?)\s*(k|nghìn|ngàn|đ)?/i);
  let maxRate = null;
  if (maxRateMatch) {
    const num = Number(maxRateMatch[1].replace(",", "."));
    maxRate = maxRateMatch[2] && /k|nghìn|ngàn/i.test(maxRateMatch[2]) ? num * 1000 : num < 500 ? num * 1000 : num;
  }
  const wantsMostFree = /nhiều chỗ|trống nhiều/i.test(q);
  const wantsCheapest = /rẻ|tiết kiệm|giá tốt/i.test(q);

  let list = allLots.map((l) => {
    const rate = wantsMoto ? l.motorcycle_rate : l.car_rate;
    const minutes = hours != null ? Math.ceil(hours * 60) : null;
    const est =
      minutes == null
        ? null
        : minutes <= l.free_minutes
          ? 0
          : Math.ceil(minutes / 60) * rate;
    return { ...l, active_rate: rate, estimated_fee: est };
  });

  if (maxRate != null) {
    const filtered = list.filter((l) => l.active_rate <= maxRate);
    if (filtered.length > 0) list = filtered;
  }

  list.sort((a, b) => {
    if (a.free_slots === 0 && b.free_slots > 0) return 1;
    if (b.free_slots === 0 && a.free_slots > 0) return -1;
    if (wantsMostFree) return b.free_slots - a.free_slots;
    if (wantsCheapest) return a.active_rate - b.active_rate;
    if (a.distance_km != null && b.distance_km != null) {
      return a.distance_km - b.distance_km;
    }
    return a.active_rate - b.active_rate;
  });

  const top = list.slice(0, 3);
  if (!top.length) {
    return {
      reply: "Hiện chưa có bãi đỗ nào đang mở trên hệ thống.",
      recommended: [],
    };
  }
  const kindLabel = wantsMoto ? "xe máy" : "ô tô";
  const lines = top.map((l, idx) => {
    const dist = l.distance_km != null ? ` · cách ${l.distance_km} km` : "";
    const fee =
      l.estimated_fee != null
        ? ` · tạm tính ${hours}h: ${formatVnd(l.estimated_fee)}`
        : "";
    return `${idx + 1}. ${l.name} (${l.area}${dist}) — còn ${l.free_slots}/${l.total_slots} chỗ · ${kindLabel} ${formatVnd(l.active_rate)}/h${fee}`;
  });
  return {
    reply: `Gợi ý bãi đỗ phù hợp nhất cho ${kindLabel}:\n${lines.join("\n")}\n\nBấm trực tiếp vào thẻ bãi bên dưới để xem sơ đồ và đặt chỗ ngay.`,
    recommended: top,
  };
}

async function ollamaChat({ model, messages, format }) {
  const resp = await fetch(`${OLLAMA_URL}/api/chat`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      model,
      messages,
      stream: false,
      ...(format ? { format } : {}),
      options: {
        temperature: format ? 0.1 : 0.3,
        num_ctx: 8192,
      },
    }),
    signal: AbortSignal.timeout(120_000),
  });
  if (!resp.ok) {
    const errText = await resp.text().catch(() => "");
    throw new Error(
      `Ollama lỗi (${resp.status}): ${errText.slice(0, 300) || resp.statusText}`,
    );
  }
  const data = await resp.json();
  return String(data?.message?.content ?? "").trim();
}

// ============================================================================
// Shared Data Builders (RLS-scoped via caller's Supabase JWT)
// ============================================================================
function buildOwnerMetrics(snap, userId) {
  const lots = (snap.lots ?? []).filter((l) => l.owner_id === userId);
  const lotIds = new Set(lots.map((l) => String(l.id)));
  const lotNameById = new Map(lots.map((l) => [String(l.id), String(l.name)]));
  const slots = (snap.slots ?? []).filter((s) => lotIds.has(String(s.lot_id)));
  const bookings = (snap.bookings ?? []).filter((b) =>
    lotIds.has(String(b.lot_id)),
  );
  const bookingLotById = new Map(
    bookings.map((b) => [String(b.id), String(b.lot_id)]),
  );
  const payments = (snap.payments ?? []).filter((p) =>
    bookingLotById.has(String(p.booking_id)),
  );
  const incidents = (snap.incidents ?? []).filter((i) =>
    lotIds.has(String(i.lot_id)),
  );
  const staff = (snap.memberships ?? []).filter((m) =>
    lotIds.has(String(m.lot_id)),
  );

  const getOverview = (dateArg) => {
    const targetDate =
      typeof dateArg === "string" && /^\d{4}-\d{2}-\d{2}$/.test(dateArg)
        ? dateArg
        : localDateIso();
    const targetMonth = targetDate.slice(0, 7);
    const enabledSlots = slots.filter((s) => s.enabled === true);
    const occupiedSlots = enabledSlots.filter((s) => s.occupied === true);
    const dayRevenue = payments
      .filter((p) => localDateIso(String(p.paid_at)) === targetDate)
      .reduce((sum, p) => sum + Number(p.amount ?? 0), 0);
    const monthRevenue = payments
      .filter((p) => localDateIso(String(p.paid_at)).startsWith(targetMonth))
      .reduce((sum, p) => sum + Number(p.amount ?? 0), 0);

    return {
      date: targetDate,
      total_lots: lots.length,
      active_lots: lots.filter((l) => l.enabled === true).length,
      total_enabled_slots: enabledSlots.length,
      occupied_slots: occupiedSlots.length,
      occupancy_percent: enabledSlots.length
        ? Math.round((occupiedSlots.length / enabledSlots.length) * 100)
        : 0,
      parked_vehicles: bookings.filter((b) => b.status === "parked").length,
      confirmed_waiting: bookings.filter((b) => b.status === "confirmed")
        .length,
      active_staff_assignments: staff.filter((s) => s.active === true).length,
      day_revenue_vnd: dayRevenue,
      month_revenue_vnd: monthRevenue,
      open_incidents: incidents.filter((i) => i.status === "open").length,
      in_progress_incidents: incidents.filter(
        (i) => i.status === "in_progress",
      ).length,
      lots: lots.map((l) => {
        const lotSlots = enabledSlots.filter((s) => s.lot_id === l.id);
        const lotBusy = lotSlots.filter((s) => s.occupied === true).length;
        return {
          name: l.name,
          area: l.area,
          enabled: l.enabled,
          enabled_slots: lotSlots.length,
          occupied_slots: lotBusy,
          free_slots: Math.max(0, lotSlots.length - lotBusy),
          car_rate: l.car_rate,
          motorcycle_rate: l.motorcycle_rate,
        };
      }),
    };
  };

  const getRevenue = (monthArg) => {
    const month =
      typeof monthArg === "string" && /^\d{4}-\d{2}$/.test(monthArg)
        ? monthArg
        : localDateIso().slice(0, 7);
    const monthPayments = payments.filter((p) =>
      localDateIso(String(p.paid_at)).startsWith(month),
    );
    const byLot = new Map();
    let total = 0;
    for (const p of monthPayments) {
      const amt = Number(p.amount ?? 0);
      total += amt;
      const lid = bookingLotById.get(String(p.booking_id));
      if (lid) {
        const cur = byLot.get(lid) ?? { revenue: 0, count: 0 };
        cur.revenue += amt;
        cur.count += 1;
        byLot.set(lid, cur);
      }
    }
    return {
      month,
      total_revenue_vnd: total,
      paid_transactions: monthPayments.length,
      average_ticket_vnd: monthPayments.length
        ? Math.round(total / monthPayments.length)
        : 0,
      by_lot: lots
        .map((l) => {
          const stat = byLot.get(String(l.id)) ?? { revenue: 0, count: 0 };
          return {
            lot_name: l.name,
            revenue_vnd: stat.revenue,
            transactions: stat.count,
          };
        })
        .sort((a, b) => b.revenue_vnd - a.revenue_vnd),
    };
  };

  const getHealth = () => {
    const nowMs = Date.now();
    const overdueNoShows = bookings.filter(
      (b) =>
        b.status === "confirmed" &&
        nowMs >= new Date(String(b.starts_at)).getTime() + 3_600_000,
    );
    const cancelledCount = bookings.filter(
      (b) => b.status === "cancelled",
    ).length;
    const enabledSlots = slots.filter((s) => s.enabled === true);
    const lotHealth = lots.map((l) => {
      const ls = enabledSlots.filter((s) => s.lot_id === l.id);
      const busy = ls.filter((s) => s.occupied === true).length;
      const pct = ls.length ? Math.round((busy / ls.length) * 100) : 0;
      return {
        lot_name: l.name,
        occupancy_percent: pct,
        free_slots: Math.max(0, ls.length - busy),
        unresolved_incidents: incidents.filter(
          (i) => i.lot_id === l.id && i.status !== "resolved",
        ).length,
      };
    });
    return {
      overdue_no_show_bookings: overdueNoShows.length,
      cancellation_rate_percent: bookings.length
        ? Math.round((cancelledCount / bookings.length) * 100)
        : 0,
      total_bookings_analyzed: bookings.length,
      unresolved_incidents: incidents.filter((i) => i.status !== "resolved")
        .length,
      congested_lots: lotHealth.filter((l) => l.occupancy_percent >= 85),
      underutilized_lots: lotHealth.filter((l) => l.occupancy_percent <= 20),
    };
  };

  const listIncidents = (status = "all") => {
    const filtered = incidents
      .filter((i) => status === "all" || i.status === status)
      .slice(0, 20);
    return filtered.map((i) => ({
      lot_name: lotNameById.get(String(i.lot_id)) ?? "Không rõ",
      category: i.category,
      status: i.status,
      description: i.description,
      resolution: i.resolution,
      created_at: i.created_at,
    }));
  };

  const listRecentBookings = (status = "all", limit = 12) => {
    const cap = Math.min(30, Math.max(1, Number(limit ?? 12)));
    return bookings
      .filter((b) => status === "all" || b.status === status)
      .slice(0, cap)
      .map((b) => ({
        id: String(b.id).slice(0, 8),
        lot_name: lotNameById.get(String(b.lot_id)) ?? "Không rõ",
        plate: b.plate,
        status: b.status,
        starts_at: b.starts_at,
        amount_vnd: b.amount,
      }));
  };

  return {
    getOverview,
    getRevenue,
    getHealth,
    listIncidents,
    listRecentBookings,
  };
}

function buildCustomerLots(snap, userLat, userLng) {
  const enabledLots = (snap.lots ?? []).filter((l) => l.enabled === true);
  const slots = snap.slots ?? [];
  const freeByLot = new Map();
  const totalByLot = new Map();
  for (const s of slots) {
    if (s.enabled !== true) continue;
    const lid = String(s.lot_id);
    totalByLot.set(lid, (totalByLot.get(lid) ?? 0) + 1);
    if (s.occupied !== true) freeByLot.set(lid, (freeByLot.get(lid) ?? 0) + 1);
  }
  return enabledLots.map((l) => {
    const id = String(l.id);
    const lat = l.latitude == null ? null : Number(l.latitude);
    const lng = l.longitude == null ? null : Number(l.longitude);
    const distanceKm =
      userLat != null && userLng != null && lat != null && lng != null
        ? Number(haversineKm(userLat, userLng, lat, lng).toFixed(2))
        : null;
    return {
      id,
      name: String(l.name ?? ""),
      area: String(l.area ?? ""),
      free_slots: freeByLot.get(id) ?? 0,
      total_slots: totalByLot.get(id) ?? 0,
      car_rate: Number(l.car_rate ?? 0),
      motorcycle_rate: Number(l.motorcycle_rate ?? 0),
      free_minutes: Number(l.free_minutes ?? 0),
      distance_km: distanceKm,
    };
  });
}

// ============================================================================
// Gemini Function Calling Helper
// ============================================================================
function extractFunctionCalls(interaction) {
  const calls = [];
  for (const step of interaction?.steps ?? []) {
    if (step.type === "function_call" && step.id && step.name) {
      calls.push({
        id: step.id,
        name: step.name,
        arguments: step.arguments ?? {},
      });
    }
  }
  return calls;
}

async function runGeminiToolLoop({
  ai,
  model,
  systemInstruction,
  tools,
  input,
  previousInteractionId,
  executeTool,
}) {
  let interaction = await ai.interactions.create({
    model,
    system_instruction: systemInstruction,
    tools,
    input,
    ...(previousInteractionId
      ? { previous_interaction_id: previousInteractionId }
      : {}),
  });

  for (let round = 0; round < MAX_TOOL_ROUNDS; round++) {
    const calls = extractFunctionCalls(interaction);
    if (calls.length === 0) break;
    const results = await Promise.all(
      calls.map(async (call) => {
        try {
          const data = await executeTool(call.name, call.arguments);
          return {
            type: "function_result",
            call_id: call.id,
            name: call.name,
            result: JSON.stringify(data),
          };
        } catch (err) {
          return {
            type: "function_result",
            call_id: call.id,
            name: call.name,
            is_error: true,
            result: JSON.stringify({
              error: err instanceof Error ? err.message : String(err),
            }),
          };
        }
      }),
    );
    interaction = await ai.interactions.create({
      model,
      system_instruction: systemInstruction,
      tools,
      previous_interaction_id: interaction.id,
      input: results,
    });
  }
  return interaction;
}

// ============================================================================
// MODE 1: Admin Operations Analyst (Owner Only)
// ============================================================================
const adminTools = [
  {
    type: "function",
    name: "get_owner_overview",
    description:
      "Tổng quan vận hành: số bãi, tỷ lệ lấp đầy, xe đang đỗ, doanh thu ngày/tháng, sự cố mở.",
    parameters: {
      type: "object",
      properties: { date: { type: "string" } },
    },
  },
  {
    type: "function",
    name: "get_revenue_breakdown",
    description: "Doanh thu tiền mặt theo tháng và xếp hạng từng bãi.",
    parameters: {
      type: "object",
      properties: { month: { type: "string" } },
    },
  },
  {
    type: "function",
    name: "analyze_operational_health",
    description:
      "Phát hiện bất thường: bãi quá tải (>85%), bãi ít khách, vé no-show quá hạn 1h, sự cố tồn đọng.",
    parameters: { type: "object", properties: {} },
  },
  {
    type: "function",
    name: "list_incidents",
    description: "Danh sách sự cố tại các bãi của chủ bãi.",
    parameters: {
      type: "object",
      properties: {
        status: {
          type: "string",
          enum: ["all", "open", "in_progress", "resolved"],
        },
      },
    },
  },
  {
    type: "function",
    name: "list_recent_bookings",
    description: "Danh sách vé đặt chỗ gần đây.",
    parameters: {
      type: "object",
      properties: {
        status: {
          type: "string",
          enum: ["all", "confirmed", "parked", "completed", "cancelled"],
        },
        limit: { type: "integer" },
      },
    },
  },
];

async function handleAdminChat(provider, supabase, userId, body) {
  const message = String(body.message ?? "").trim();
  if (!message) {
    return { status: 400, body: { error: "Vui lòng nhập câu hỏi." } };
  }

  const { data: profile } = await supabase
    .from("profiles")
    .select("role, name")
    .eq("id", userId)
    .maybeSingle();
  if (profile?.role !== "owner") {
    return {
      status: 403,
      body: {
        error: "Chỉ tài khoản chủ bãi mới sử dụng được Trợ lý vận hành.",
      },
    };
  }

  const { data: rawSnap, error: snapErr } = await supabase.rpc("park_snapshot");
  if (snapErr) {
    return {
      status: 500,
      body: { error: `Không tải được dữ liệu SmartPark: ${snapErr.message}` },
    };
  }
  const metrics = buildOwnerMetrics(rawSnap ?? {}, userId);

  if (provider.kind === "local-onnx") {
    return {
      status: 200,
      body: {
        reply: answerAdminLocally(metrics, message),
        interaction_id: `local-${crypto.randomUUID()}`,
        provider: "local-onnx",
        model: "SmartPark Local Engine (0 API)",
      },
    };
  }

  if (provider.kind === "ollama") {
    pruneSessions();
    const prevId =
      typeof body.previous_interaction_id === "string"
        ? body.previous_interaction_id
        : null;
    const existing = prevId ? ollamaSessions.get(prevId) : null;
    const history =
      existing && existing.userId === userId && existing.mode === "admin_chat"
        ? existing.history.slice(-10)
        : [];

    const liveContext = {
      overview: metrics.getOverview(),
      revenue_this_month: metrics.getRevenue(),
      operational_health: metrics.getHealth(),
      open_and_recent_incidents: metrics.listIncidents("all").slice(0, 12),
      recent_bookings: metrics.listRecentBookings("all", 10),
    };

    const messages = [
      {
        role: "system",
        content:
          "Bạn là Trợ lý AI vận hành của SmartPark Admin dành cho chủ bãi đỗ xe. " +
          "Trả lời bằng tiếng Việt ngắn gọn, rõ ràng, dùng gạch đầu dòng dễ đọc, định dạng tiền VND (ví dụ 30.000đ). " +
          "CHỈ sử dụng số liệu thật trong khối DỮ LIỆU VẬN HÀNH bên dưới, tuyệt đối không bịa số liệu. " +
          "Nếu có vấn đề (bãi quá tải, sự cố mở, vé no-show), hãy chủ động đề xuất hành động cụ thể.\n\n" +
          `DỮ LIỆU VẬN HÀNH THẬT (JSON):\n${JSON.stringify(liveContext)}`,
      },
      ...history,
      { role: "user", content: message },
    ];

    const reply = await ollamaChat({ model: provider.model, messages });
    const sessionId = prevId && existing ? prevId : `ollama-${crypto.randomUUID()}`;
    ollamaSessions.set(sessionId, {
      userId,
      mode: "admin_chat",
      updatedAt: Date.now(),
      history: [
        ...history,
        { role: "user", content: message },
        { role: "assistant", content: reply },
      ].slice(-12),
    });

    return {
      status: 200,
      body: {
        reply: reply || "Chưa nhận được phản hồi từ model cục bộ.",
        interaction_id: sessionId,
        provider: "ollama",
        model: provider.model,
      },
    };
  }

  const ai = new GoogleGenAI({ apiKey: provider.apiKey });
  const interaction = await runGeminiToolLoop({
    ai,
    model: provider.model,
    systemInstruction:
      "Bạn là Trợ lý AI vận hành của SmartPark Admin dành cho chủ bãi đỗ xe. " +
      "Trả lời bằng tiếng Việt ngắn gọn, chuyên nghiệp, có gạch đầu dòng rõ ràng, định dạng tiền VND (ví dụ 30.000đ). " +
      "CHỈ sử dụng dữ liệu thật trả về từ các tool; tuyệt đối không tự bịa số liệu.",
    tools: adminTools,
    input: message,
    previousInteractionId:
      typeof body.previous_interaction_id === "string"
        ? body.previous_interaction_id
        : undefined,
    executeTool: async (name, args) => {
      if (name === "get_owner_overview") return metrics.getOverview(args.date);
      if (name === "get_revenue_breakdown") return metrics.getRevenue(args.month);
      if (name === "analyze_operational_health") return metrics.getHealth();
      if (name === "list_incidents") {
        const list = metrics.listIncidents(args.status ?? "all");
        return { total: list.length, incidents: list };
      }
      if (name === "list_recent_bookings") {
        const list = metrics.listRecentBookings(args.status ?? "all", args.limit);
        return { total: list.length, bookings: list };
      }
      return { error: `Unknown tool: ${name}` };
    },
  });

  return {
    status: 200,
    body: {
      reply: interaction.output_text ?? "Chưa nhận được phản hồi từ Gemini.",
      interaction_id: interaction.id,
      provider: "gemini",
      model: provider.model,
    },
  };
}

// ============================================================================
// MODE 2: Staff Incident Photo Vision Triage (Staff / Owner)
// ============================================================================
const incidentSchema = {
  type: "object",
  properties: {
    category: {
      type: "string",
      enum: [
        "wrong_slot",
        "ticket_mismatch",
        "vehicle_damage",
        "equipment",
        "safety",
        "other",
      ],
    },
    priority: {
      type: "string",
      enum: ["low", "medium", "high", "urgent"],
    },
    detected_plate: {
      type: "string",
      description: "Biển số xe nhìn rõ trong ảnh hoặc chuỗi rỗng.",
    },
    description: { type: "string" },
    suggested_action: { type: "string" },
  },
  required: [
    "category",
    "priority",
    "detected_plate",
    "description",
    "suggested_action",
  ],
};

async function handleIncidentTriage(provider, supabase, userId, body) {
  const imageBase64 = String(body.image_base64 ?? "").trim();
  const mimeType = String(body.mime_type ?? "image/jpeg").trim();
  const note = String(body.note ?? "").trim();
  const lotName = String(body.lot_name ?? "").trim();

  if (!imageBase64) {
    return { status: 400, body: { error: "Thiếu dữ liệu ảnh để phân tích." } };
  }
  if (imageBase64.length > MAX_IMAGE_BASE64_CHARS) {
    return {
      status: 400,
      body: { error: "Ảnh quá lớn (tối đa ~4MB). Hãy chụp ở độ phân giải vừa." },
    };
  }
  if (!["image/jpeg", "image/png", "image/webp"].includes(mimeType)) {
    return {
      status: 400,
      body: { error: "Chỉ hỗ trợ định dạng ảnh JPEG, PNG hoặc WebP." },
    };
  }

  const [{ data: profile }, { data: staffRows }] = await Promise.all([
    supabase.from("profiles").select("role").eq("id", userId).maybeSingle(),
    supabase
      .from("lot_staff")
      .select("lot_id")
      .eq("user_id", userId)
      .eq("active", true)
      .limit(1),
  ]);
  if (!(profile?.role === "owner" || (staffRows && staffRows.length > 0))) {
    return {
      status: 403,
      body: {
        error: "Chỉ nhân viên hoặc chủ bãi mới sử dụng được tính năng này.",
      },
    };
  }

  // Always run embedded ONNX neural networks (models/yolov8n.onnx + models/license_plate_yolo.onnx) first!
  let onnxVision = null;
  if (provider.embedded?.ready) {
    try {
      onnxVision = await runWithVisionSlot(() =>
        analyzeParkingImageOnnx(imageBase64),
      );
    } catch (err) {
      console.error("[ONNX Vision warning]", err);
    }
  }

  // Pure embedded ONNX mode (zero API key, zero Ollama required!)
  if (provider.kind === "local-onnx") {
    if (!onnxVision) {
      return {
        status: 503,
        body: {
          error:
            "Không tìm thấy file model models/yolov8n.onnx trong thư mục dự án.",
        },
      };
    }
    const triage = buildOnnxIncidentTriage(onnxVision, { note, lotName });
    try {
      const ocr = await recognizeVietnamesePlate(
        Buffer.from(imageBase64, "base64"),
        onnxVision.plates,
      );
      if (ocr.detected_plate) triage.detected_plate = ocr.detected_plate;
    } catch {
      /* OCR optional for incident triage */
    }
    return {
      status: 200,
      body: {
        ...triage,
        provider: "local-onnx",
        model: onnxVision.models_used.join(" + "),
      },
    };
  }

  const onnxSummary = onnxVision
    ? `Kết quả mô hình YOLOv8 ONNX cục bộ: ${onnxVision.counts.cars} ô tô, ${onnxVision.counts.motorcycles} xe máy, ${onnxVision.counts.people} người, ${onnxVision.counts.license_plates} vùng biển số.`
    : "";

  const promptParts = [
    "Phân tích bức ảnh sự cố tại bãi đỗ xe SmartPark để hỗ trợ nhân viên lập báo cáo nhanh.",
    lotName ? `Bãi đỗ: ${lotName}.` : "",
    onnxSummary,
    note ? `Ghi chú thêm của nhân viên: ${note}.` : "",
    "Phân loại vào đúng 1 trong 6 mã category: wrong_slot (xe đỗ sai ô/lấn vạch), ticket_mismatch (biển số hoặc vé không khớp), vehicle_damage (xe trầy xước/va quẹt/hư hỏng), equipment (hỏng thanh chắn, đèn, bảng hiệu, camera, vạch kẻ), safety (nguy cơ cháy nổ, vật cản nguy hiểm, ngập nước, mất an ninh), other (khác).",
    "Nếu nhìn thấy rõ biển số xe Việt Nam trong ảnh, ghi vào detected_plate (ví dụ 43A12345), nếu không rõ để chuỗi rỗng.",
    "Viết description ngắn gọn, khách quan bằng tiếng Việt (30-400 ký tự) chỉ mô tả những gì thực sự thấy trong ảnh.",
    "Đề xuất 1 câu hành động xử lý trước mắt (suggested_action) cho nhân viên.",
    "Chỉ trả về JSON hợp lệ đúng schema.",
  ]
    .filter(Boolean)
    .join(" ");

  let rawText;
  let usedModel;
  if (provider.kind === "ollama") {
    usedModel = provider.visionModel;
    rawText = await ollamaChat({
      model: usedModel,
      messages: [
        {
          role: "user",
          content: promptParts,
          images: [imageBase64],
        },
      ],
      format: incidentSchema,
    });
  } else {
    usedModel = provider.model;
    const ai = new GoogleGenAI({ apiKey: provider.apiKey });
    const interaction = await ai.interactions.create({
      model: usedModel,
      input: [
        { type: "text", text: promptParts },
        { type: "image", data: imageBase64, mime_type: mimeType },
      ],
      response_format: {
        type: "text",
        mime_type: "application/json",
        schema: incidentSchema,
      },
    });
    rawText = interaction.output_text ?? "{}";
  }

  let parsed;
  try {
    parsed = JSON.parse(rawText);
  } catch {
    parsed = {
      category: "other",
      priority: "medium",
      detected_plate: "",
      description: rawText.slice(0, 400),
      suggested_action: "Kiểm tra thực tế hiện trường và báo chủ bãi.",
    };
  }

  return {
    status: 200,
    body: {
      category: String(parsed.category ?? "other"),
      priority: String(parsed.priority ?? "medium"),
      detected_plate: String(parsed.detected_plate ?? "").trim(),
      description: String(parsed.description ?? "").trim(),
      suggested_action: String(parsed.suggested_action ?? "").trim(),
      ...(onnxVision
        ? {
            vision_detections: {
              inference_ms: onnxVision.inference_ms,
              models_used: onnxVision.models_used,
              counts: onnxVision.counts,
              dominant_vehicle_kind: onnxVision.dominant_vehicle_kind,
              overlapping_vehicles: onnxVision.overlapping_vehicles,
            },
          }
        : {}),
      provider: provider.kind,
      model: usedModel,
    },
  };
}

// ============================================================================
// MODE 2B: Embedded ONNX Vehicle-Type Verification (Anti-Fraud Gate Check)
// ============================================================================
async function handleVehicleVerify(provider, supabase, userId, body) {
  const imageBase64 = String(body.image_base64 ?? "").trim();
  const expectedKind = body.expected_kind === "motorcycle" ? "motorcycle" : "car";
  if (!imageBase64) {
    return { status: 400, body: { error: "Thiếu dữ liệu ảnh để kiểm tra xe." } };
  }
  const [{ data: profile }, { data: staffRows }] = await Promise.all([
    supabase.from("profiles").select("role").eq("id", userId).maybeSingle(),
    supabase
      .from("lot_staff")
      .select("lot_id")
      .eq("user_id", userId)
      .eq("active", true)
      .limit(1),
  ]);
  if (!(profile?.role === "owner" || (staffRows && staffRows.length > 0))) {
    return { status: 403, body: { error: "Chỉ nhân viên hoặc chủ bãi được dùng." } };
  }
  if (!provider.embedded?.ready) {
    return { status: 503, body: { error: "Thiếu file models/yolov8n.onnx." } };
  }
  const vision = await runWithVisionSlot(() =>
    analyzeParkingImageOnnx(imageBase64),
  );
  const detectedKind = vision.dominant_vehicle_kind;
  const matches = detectedKind == null ? null : detectedKind === expectedKind;
  return {
    status: 200,
    body: {
      expected_kind: expectedKind,
      detected_kind: detectedKind,
      matches_expected: matches,
      warning:
        matches === false
          ? `Cảnh báo: Vé đăng ký ${expectedKind === "car" ? "ô tô" : "xe máy"}, nhưng model YOLOv8 phát hiện ${detectedKind === "car" ? "ô tô" : "xe máy"}!`
          : null,
      vision_detections: vision,
      provider: "local-onnx",
      model: vision.models_used.join(" + "),
    },
  };
}

// ============================================================================
// MODE 3: Customer Smart Parking Assistant (Live Lots + Fee Estimation)
// ============================================================================
const customerTools = [
  {
    type: "function",
    name: "list_parking_lots",
    description:
      "Tìm danh sách bãi đỗ đang hoạt động kèm chỗ trống hiện tại, giá ô tô/xe máy, phút miễn phí và khoảng cách.",
    parameters: {
      type: "object",
      properties: {
        area_query: { type: "string" },
        vehicle_kind: { type: "string", enum: ["car", "motorcycle"] },
        max_hourly_rate: { type: "integer" },
        hours: { type: "number" },
      },
    },
  },
  {
    type: "function",
    name: "check_slot_availability",
    description:
      "Kiểm tra chính xác số ô trống của một bãi đỗ cụ thể trong khung [start_iso, end_iso).",
    parameters: {
      type: "object",
      properties: {
        lot_id: { type: "string" },
        start_iso: { type: "string" },
        end_iso: { type: "string" },
      },
      required: ["lot_id", "start_iso", "end_iso"],
    },
  },
];

async function handleCustomerFinder(provider, supabase, userId, body) {
  const message = String(body.message ?? "").trim();
  if (!message) {
    return { status: 400, body: { error: "Vui lòng nhập yêu cầu tìm bãi." } };
  }

  const userLat = typeof body.latitude === "number" ? body.latitude : null;
  const userLng = typeof body.longitude === "number" ? body.longitude : null;

  const { data: rawSnap, error: snapErr } = await supabase.rpc("park_snapshot");
  if (snapErr) {
    return {
      status: 500,
      body: { error: `Không tải được danh sách bãi đỗ: ${snapErr.message}` },
    };
  }
  const allLots = buildCustomerLots(rawSnap ?? {}, userLat, userLng);

  if (provider.kind === "local-onnx") {
    const local = answerCustomerLocally(allLots, message);
    return {
      status: 200,
      body: {
        reply: local.reply,
        interaction_id: `local-${crypto.randomUUID()}`,
        recommended_lots: local.recommended,
        provider: "local-onnx",
        model: "SmartPark Local Engine (0 API)",
      },
    };
  }

  if (provider.kind === "ollama") {
    pruneSessions();
    const prevId =
      typeof body.previous_interaction_id === "string"
        ? body.previous_interaction_id
        : null;
    const existing = prevId ? ollamaSessions.get(prevId) : null;
    const history =
      existing &&
      existing.userId === userId &&
      existing.mode === "customer_finder"
        ? existing.history.slice(-10)
        : [];

    const wantsMoto = /xe\s*máy|moto|scooter/i.test(message);
    const sorted = [...allLots].sort((a, b) => {
      if (a.free_slots === 0 && b.free_slots > 0) return 1;
      if (b.free_slots === 0 && a.free_slots > 0) return -1;
      if (a.distance_km != null && b.distance_km != null) {
        return a.distance_km - b.distance_km;
      }
      const ra = wantsMoto ? a.motorcycle_rate : a.car_rate;
      const rb = wantsMoto ? b.motorcycle_rate : b.car_rate;
      return ra - rb;
    });

    const messages = [
      {
        role: "system",
        content:
          "Bạn là Trợ lý tìm bãi đỗ xe thông minh SmartPark dành cho khách hàng. " +
          "CHỈ tư vấn dựa trên danh sách bãi đỗ thật bên dưới; tuyệt đối không bịa tên bãi hay giá tiền. " +
          "Trả lời bằng tiếng Việt thân thiện, ngắn gọn, nêu tên bãi, khu vực, số chỗ trống, giá ô tô/xe máy (VND) và tính rõ tổng tiền nếu khách nêu số giờ đỗ.\n\n" +
          `DANH SÁCH BÃI ĐỖ THẬT HIỆN TẠI (${new Date().toISOString()}):\n${JSON.stringify(sorted.slice(0, 15))}`,
      },
      ...history,
      { role: "user", content: message },
    ];

    const reply = await ollamaChat({ model: provider.model, messages });
    const sessionId = prevId && existing ? prevId : `ollama-${crypto.randomUUID()}`;
    ollamaSessions.set(sessionId, {
      userId,
      mode: "customer_finder",
      updatedAt: Date.now(),
      history: [
        ...history,
        { role: "user", content: message },
        { role: "assistant", content: reply },
      ].slice(-12),
    });

    // Prefer lots mentioned by the model in its reply, otherwise top 3 ranked lots.
    const lowerReply = reply.toLowerCase();
    const mentioned = sorted.filter((l) =>
      lowerReply.includes(l.name.toLowerCase()),
    );
    const recommended = (mentioned.length > 0 ? mentioned : sorted).slice(0, 3);

    return {
      status: 200,
      body: {
        reply: reply || "Chưa nhận được gợi ý từ model cục bộ.",
        interaction_id: sessionId,
        recommended_lots: recommended,
        provider: "ollama",
        model: provider.model,
      },
    };
  }

  const ai = new GoogleGenAI({ apiKey: provider.apiKey });
  const recommendedMap = new Map();
  const interaction = await runGeminiToolLoop({
    ai,
    model: provider.model,
    systemInstruction:
      "Bạn là Trợ lý tìm bãi đỗ xe thông minh SmartPark dành cho khách hàng. " +
      "Luôn gọi tool list_parking_lots để lấy danh sách bãi thật trước khi gợi ý; tuyệt đối không bịa tên bãi hay giá tiền. " +
      "Nếu khách hỏi khung giờ tương lai cụ thể, gọi thêm check_slot_availability. " +
      "Trả lời bằng tiếng Việt thân thiện, ngắn gọn, nêu rõ tên bãi, khu vực, chỗ trống, giá/giờ và tạm tính nếu có.",
    tools: customerTools,
    input: message,
    previousInteractionId:
      typeof body.previous_interaction_id === "string"
        ? body.previous_interaction_id
        : undefined,
    executeTool: async (name, args) => {
      if (name === "list_parking_lots") {
        const q = String(args.area_query ?? "").toLowerCase().trim();
        const kind = args.vehicle_kind === "motorcycle" ? "motorcycle" : "car";
        const maxRate =
          typeof args.max_hourly_rate === "number" ? args.max_hourly_rate : null;
        const hours =
          typeof args.hours === "number" && args.hours > 0 ? args.hours : null;

        let matched = allLots.map((l) => {
          const rate = kind === "motorcycle" ? l.motorcycle_rate : l.car_rate;
          const minutes = hours != null ? Math.ceil(hours * 60) : null;
          const estimatedFee =
            minutes == null
              ? null
              : minutes <= l.free_minutes
                ? 0
                : Math.ceil(minutes / 60) * rate;
          return { ...l, active_rate: rate, estimated_fee: estimatedFee };
        });

        if (q) {
          const filtered = matched.filter((l) =>
            `${l.name} ${l.area}`.toLowerCase().includes(q),
          );
          if (filtered.length > 0) matched = filtered;
        }
        if (maxRate != null) {
          matched = matched.filter((l) => l.active_rate <= maxRate);
        }
        matched.sort((a, b) => {
          if (a.free_slots === 0 && b.free_slots > 0) return 1;
          if (b.free_slots === 0 && a.free_slots > 0) return -1;
          if (a.distance_km != null && b.distance_km != null) {
            return a.distance_km - b.distance_km;
          }
          return a.active_rate - b.active_rate;
        });

        const top = matched.slice(0, 5);
        for (const item of top) recommendedMap.set(item.id, item);
        return {
          current_time_iso: new Date().toISOString(),
          vehicle_kind: kind,
          total_found: matched.length,
          lots: top,
        };
      }

      if (name === "check_slot_availability") {
        const { data: avail, error } = await supabase.rpc("slot_availability", {
          p_lot_id: String(args.lot_id ?? ""),
          p_start: String(args.start_iso ?? ""),
          p_end: String(args.end_iso ?? ""),
        });
        if (error) return { error: error.message };
        const list = avail ?? [];
        const free = list.filter(
          (s) => s.enabled === true && s.occupied !== true,
        );
        return {
          lot_id: args.lot_id,
          total_slots: list.length,
          available_slots: free.length,
          sample_free_codes: free.slice(0, 8).map((s) => s.code),
        };
      }

      return { error: `Unknown tool: ${name}` };
    },
  });

  return {
    status: 200,
    body: {
      reply: interaction.output_text ?? "Chưa nhận được gợi ý từ Gemini.",
      interaction_id: interaction.id,
      recommended_lots: Array.from(recommendedMap.values()).slice(0, 3),
      provider: "gemini",
      model: provider.model,
    },
  };
}

// ============================================================================
// HTTP Server
// ============================================================================
const server = http.createServer(async (req, res) => {
  metricsState.totalRequests += 1;

  if (req.method === "OPTIONS") {
    res.writeHead(204, buildSecurityHeaders(req));
    res.end();
    return;
  }

  const url = new URL(req.url ?? "/", `http://${HOST}:${PORT}`);

  if (
    req.method === "GET" &&
    (url.pathname === "/health" || url.pathname === "/")
  ) {
    const ollama = await inspectOllama();
    const embedded = getEmbeddedModelsStatus();
    const hasGemini = Boolean(
      process.env.GEMINI_API_KEY || process.env.GOOGLE_API_KEY,
    );
    const activeProvider =
      AI_PROVIDER === "local" || AI_PROVIDER === "onnx"
        ? "local-onnx"
        : AI_PROVIDER === "gemini"
          ? hasGemini
            ? "gemini"
            : "local-onnx"
          : ollama.reachable && ollama.installed.length > 0
            ? "ollama"
            : hasGemini && AI_PROVIDER !== "ollama"
              ? "gemini"
              : embedded.ready
                ? "local-onnx"
                : "unconfigured";

    sendJson(
      res,
      200,
      {
        ok: true,
        service: "smartpark-ai",
        active_provider: activeProvider,
        embedded_models: {
          ...embedded,
          plate_ocr: getOcrModelStatus(),
        },
        security: {
          cors_mode: AI_CORS_ORIGINS.length > 0 ? "allowlist" : "open-dev",
          rate_limit_max: AI_RATE_LIMIT_MAX,
          rate_limit_window_ms: AI_RATE_LIMIT_WINDOW_MS,
          max_concurrent_inference: AI_MAX_CONCURRENT_INFERENCE,
          max_vision_queue: AI_MAX_VISION_QUEUE,
        },
        metrics: {
          started_at: metricsState.startedAt,
          total_requests: metricsState.totalRequests,
          rate_limited_requests: metricsState.rateLimitedRequests,
          active_inferences: metricsState.activeInferences,
          queued_inferences: metricsState.queuedInferences,
          total_vision_runs: metricsState.totalVisionRuns,
          avg_vision_ms: metricsState.totalVisionRuns
            ? Math.round(
                metricsState.totalVisionMs / metricsState.totalVisionRuns,
              )
            : 0,
        },
        gate: {
          barrier_mode: BARRIER_WEBHOOK_URL ? "webhook" : "simulation",
          rtsp_supported: isFfmpegAvailable(),
          recent_events_count: gateEvents.length,
        },
        ollama: {
          reachable: ollama.reachable,
          url: OLLAMA_URL,
          model: pickOllamaModel(ollama.installed, OLLAMA_MODEL),
          installed_models: ollama.installed,
        },
        gemini: {
          configured: hasGemini,
          model: GEMINI_MODEL,
        },
      },
      req,
    );
    return;
  }

  // Enforce sliding-window rate limit on all API endpoints
  const limit = checkRateLimit(req);
  if (!limit.allowed) {
    sendJson(
      res,
      429,
      { error: "Quá nhiều yêu cầu AI. Vui lòng thử lại sau ít giây." },
      req,
      { "Retry-After": String(limit.retryAfterSec) },
    );
    return;
  }

  // Gate Camera & Barrier APIs (Group A — zero Supabase schema changes)
  if (req.method === "GET" && url.pathname === "/api/gate/events") {
    const auth = await authorizeGateRequest(req);
    if (!auth.ok) {
      sendJson(res, 401, { error: auth.error }, req);
      return;
    }
    sendJson(
      res,
      200,
      {
        ok: true,
        barrier_mode: BARRIER_WEBHOOK_URL ? "webhook" : "simulation",
        events: gateEvents,
      },
      req,
    );
    return;
  }

  if (
    req.method === "POST" &&
    (url.pathname === "/api/gate/analyze" ||
      url.pathname === "/api/vision/detect")
  ) {
    const auth = await authorizeGateRequest(req);
    if (!auth.ok) {
      sendJson(res, 401, { error: auth.error }, req);
      return;
    }
    let body;
    try {
      body = await readJsonBody(req);
    } catch (err) {
      sendJson(
        res,
        400,
        { error: err instanceof Error ? err.message : String(err) },
        req,
      );
      return;
    }
    try {
      const outcome = await handleGateAnalyze(body);
      sendJson(res, outcome.status, outcome.body, req);
    } catch (err) {
      const statusCode =
        typeof err?.statusCode === "number" ? err.statusCode : 500;
      sendJson(
        res,
        statusCode,
        { error: err instanceof Error ? err.message : String(err) },
        req,
      );
    }
    return;
  }

  if (req.method === "POST" && url.pathname === "/api/gate/trigger") {
    const auth = await authorizeGateRequest(req);
    if (!auth.ok) {
      sendJson(res, 401, { error: auth.error }, req);
      return;
    }
    let body;
    try {
      body = await readJsonBody(req);
    } catch (err) {
      sendJson(
        res,
        400,
        { error: err instanceof Error ? err.message : String(err) },
        req,
      );
      return;
    }
    const outcome = await handleGateTrigger(body, auth.actor);
    sendJson(res, outcome.status, outcome.body, req);
    return;
  }

  if (req.method !== "POST" || url.pathname !== "/smartpark-ai") {
    sendJson(res, 404, { error: "Not found" }, req);
    return;
  }

  let provider;
  try {
    provider = await resolveProvider();
  } catch (err) {
    sendJson(
      res,
      503,
      { error: err instanceof Error ? err.message : String(err) },
      req,
    );
    return;
  }

  const authHeader = req.headers.authorization;
  if (!authHeader || !authHeader.startsWith("Bearer ")) {
    sendJson(res, 401, { error: "Yêu cầu đăng nhập để sử dụng AI." }, req);
    return;
  }

  const supabase = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
    global: { headers: { Authorization: authHeader } },
  });
  const {
    data: { user },
    error: authError,
  } = await supabase.auth.getUser();
  if (authError || !user) {
    sendJson(
      res,
      401,
      { error: "Phiên đăng nhập không hợp lệ hoặc đã hết hạn." },
      req,
    );
    return;
  }

  let body;
  try {
    body = await readJsonBody(req);
  } catch (err) {
    sendJson(
      res,
      400,
      { error: err instanceof Error ? err.message : String(err) },
      req,
    );
    return;
  }

  try {
    const mode = String(body.mode ?? "");
    let outcome;
    if (mode === "admin_chat") {
      outcome = await handleAdminChat(provider, supabase, user.id, body);
    } else if (mode === "incident_triage") {
      outcome = await handleIncidentTriage(provider, supabase, user.id, body);
    } else if (mode === "vehicle_verify") {
      outcome = await handleVehicleVerify(provider, supabase, user.id, body);
    } else if (mode === "customer_finder") {
      outcome = await handleCustomerFinder(provider, supabase, user.id, body);
    } else {
      outcome = {
        status: 400,
        body: { error: `Chế độ AI không hợp lệ: ${mode}` },
      };
    }
    sendJson(res, outcome.status, outcome.body, req);
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    const statusCode =
      typeof err?.statusCode === "number" ? err.statusCode : 500;
    sendJson(
      res,
      statusCode,
      { error: `Lỗi xử lý AI (${provider.kind}): ${msg}` },
      req,
    );
  }
});

server.listen(PORT, HOST, async () => {
  const ollama = await inspectOllama();
  const embedded = getEmbeddedModelsStatus();
  const hasGemini = Boolean(
    process.env.GEMINI_API_KEY || process.env.GOOGLE_API_KEY,
  );
  console.log(
    `[SmartPark AI] listening on http://${HOST}:${PORT} ` +
      `(onnx=${embedded.ready ? "OK:yolov8n+plate" : "MISSING"}, ollama=${ollama.reachable ? `OK:${pickOllamaModel(ollama.installed, OLLAMA_MODEL)}` : "OFF"}, gemini=${hasGemini ? GEMINI_MODEL : "OFF"}, rateLimit=${AI_RATE_LIMIT_MAX}/${AI_RATE_LIMIT_WINDOW_MS}ms, maxConc=${AI_MAX_CONCURRENT_INFERENCE}, barrier=${BARRIER_WEBHOOK_URL ? "webhook" : "simulation"})`,
  );
});

for (const sig of ["SIGINT", "SIGTERM"]) {
  process.on(sig, async () => {
    console.log(`[SmartPark AI] received ${sig}, shutting down gracefully...`);
    await terminateOcrWorker();
    server.close(() => process.exit(0));
  });
}
