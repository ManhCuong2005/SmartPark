import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import sharp from "sharp";
import { createWorker } from "tesseract.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const modelsDir = path.resolve(__dirname, "..", "..", "models");
export const OCR_MODEL_PATH = path.join(modelsDir, "eng.traineddata.gz");

const DIGIT_MAP = {
  O: "0",
  Q: "0",
  D: "0",
  I: "1",
  L: "1",
  Z: "2",
  S: "5",
  G: "6",
  B: "8",
};
const LETTER_MAP = {
  "0": "D",
  "1": "I",
  "2": "Z",
  "5": "S",
  "8": "B",
};

const VN_PLATE_STRICT = /^[0-9]{2}[A-Z][A-Z0-9]?[0-9]{4,5}$/;

let workerPromise = null;
let workerQueue = Promise.resolve();

export function getOcrModelStatus() {
  const exists = fs.existsSync(OCR_MODEL_PATH);
  return {
    file: "models/eng.traineddata.gz",
    exists,
    size_mb: exists
      ? Number((fs.statSync(OCR_MODEL_PATH).size / 1_048_576).toFixed(2))
      : 0,
  };
}

async function getOcrWorker() {
  if (!fs.existsSync(OCR_MODEL_PATH)) return null;
  if (!workerPromise) {
    workerPromise = (async () => {
      const worker = await createWorker("eng", 1, {
        langPath: modelsDir,
        cachePath: modelsDir,
        gzip: true,
        logger: () => {},
      });
      await worker.setParameters({
        tessedit_char_whitelist: "0123456789ABCDEFGHKLMNPSTUVXYZ-. ",
        tessedit_pageseg_mode: "6",
      });
      return worker;
    })();
  }
  return workerPromise;
}

export async function terminateOcrWorker() {
  if (!workerPromise) return;
  try {
    const worker = await workerPromise;
    if (worker) await worker.terminate();
  } catch {
    /* ignore */
  } finally {
    workerPromise = null;
  }
}

function toDigits(str) {
  return str
    .split("")
    .map((ch) => DIGIT_MAP[ch] ?? ch)
    .join("");
}

function toLetter(ch) {
  return LETTER_MAP[ch] ?? ch;
}

function repairCandidate(token) {
  const clean = token.toUpperCase().replace(/[^A-Z0-9]/g, "");
  if (clean.length < 7 || clean.length > 10) return null;

  const tryLengths = [8, 9, 7];
  for (const len of tryLengths) {
    if (clean.length < len) continue;
    for (let offset = 0; offset <= clean.length - len; offset++) {
      const sub = clean.slice(offset, offset + len);
      // Try 2 digits + 1 letter + rest digits (e.g. 43A12345, 43A1234)
      const carForm =
        toDigits(sub.slice(0, 2)) + toLetter(sub[2]) + toDigits(sub.slice(3));
      if (VN_PLATE_STRICT.test(carForm) && /^\d{2}[A-Z]\d{4,5}$/.test(carForm)) {
        return carForm;
      }
      // Try 2 digits + 1 letter + 1 alnum + 4-5 digits (e.g. 43G112345, 43MD12345)
      if (len >= 8) {
        const motoForm =
          toDigits(sub.slice(0, 2)) +
          toLetter(sub[2]) +
          sub[3] +
          toDigits(sub.slice(4));
        if (VN_PLATE_STRICT.test(motoForm)) {
          return motoForm;
        }
      }
    }
  }
  return null;
}

export function extractVietnamesePlates(rawText) {
  const raw = String(rawText ?? "").toUpperCase();
  const candidates = new Set();

  // Direct regex matches across lines/tokens
  const lineJoined = raw.replace(/[\r\n]+/g, " ");
  const directRegex = /\b[0-9OQDI L]{2}[\s-]?[A-Z0185][A-Z0-9]?[\s.-]?[0-9OQDI LSGB]{3,5}\.?[0-9OQDI LSGB]{0,2}\b/g;
  for (const m of lineJoined.match(directRegex) ?? []) {
    const fixed = repairCandidate(m);
    if (fixed) candidates.add(fixed);
  }

  // Try each line individually & adjacent line pairs (for 2-line plates)
  const lines = raw
    .split(/\r?\n/)
    .map((l) => l.replace(/[^A-Z0-9]/g, ""))
    .filter(Boolean);
  for (let i = 0; i < lines.length; i++) {
    const single = repairCandidate(lines[i]);
    if (single) candidates.add(single);
    if (i + 1 < lines.length) {
      const pair = repairCandidate(lines[i] + lines[i + 1]);
      if (pair) candidates.add(pair);
    }
  }

  // Whole stripped string fallback for tight crops
  const compact = repairCandidate(raw);
  if (compact) candidates.add(compact);

  return Array.from(candidates).sort((a, b) => {
    // Prefer standard 8-char car plates (e.g. 43A12345) and 9-char moto plates (43G112345)
    const score = (p) => (/^\d{2}[A-Z]\d{5}$/.test(p) ? 3 : p.length === 9 ? 2 : 1);
    return score(b) - score(a);
  });
}

async function preprocessForOcr(imageBuffer, box = null) {
  const base = sharp(imageBuffer).rotate();
  const meta = await base.metadata();
  const imgW = meta.width || 640;
  const imgH = meta.height || 400;

  let pipeline = base;
  if (box) {
    const padX = Math.round((box.x2 - box.x1) * 0.1);
    const padY = Math.round((box.y2 - box.y1) * 0.12);
    const left = Math.max(0, box.x1 - padX);
    const top = Math.max(0, box.y1 - padY);
    const width = Math.min(imgW - left, Math.max(16, box.x2 - box.x1 + padX * 2));
    const height = Math.min(imgH - top, Math.max(16, box.y2 - box.y1 + padY * 2));
    pipeline = pipeline.extract({ left, top, width, height });
  }

  return pipeline
    .resize({ height: box ? 180 : 480, withoutEnlargement: false })
    .grayscale()
    .normalize()
    .sharpen()
    .png()
    .toBuffer();
}

function serializeWorkerTask(fn) {
  const run = workerQueue.then(fn, fn);
  workerQueue = run.catch(() => {});
  return run;
}

/**
 * Runs offline Vietnamese license-plate OCR using models/eng.traineddata.gz.
 * Crops detected plate boxes from license_plate_yolo.onnx first, with center/full fallback.
 */
export async function recognizeVietnamesePlate(imageBuffer, plateBoxes = []) {
  const startedAt = Date.now();
  const worker = await getOcrWorker();
  if (!worker) {
    return {
      detected_plate: "",
      plate_candidates: [],
      ocr_ms: 0,
      ocr_raw: "",
      ocr_available: false,
    };
  }

  const allCandidates = new Set();
  const rawSamples = [];

  const runOnBuffer = async (buf) => {
    const res = await serializeWorkerTask(() => worker.recognize(buf));
    const text = String(res?.data?.text ?? "").trim();
    if (text) rawSamples.push(text);
    for (const p of extractVietnamesePlates(text)) {
      allCandidates.add(p);
    }
  };

  // 1. Prioritize YOLO-detected license plate regions
  for (const plate of (plateBoxes ?? []).slice(0, 2)) {
    if (!plate?.box) continue;
    try {
      const cropBuf = await preprocessForOcr(imageBuffer, plate.box);
      await runOnBuffer(cropBuf);
      if (allCandidates.size > 0) break;
    } catch {
      /* continue to fallback */
    }
  }

  // 2. Fallback: full frame scan for close-up photos / synthetic test frames
  if (allCandidates.size === 0) {
    try {
      const fullBuf = await preprocessForOcr(imageBuffer, null);
      await runOnBuffer(fullBuf);
    } catch {
      /* ignore */
    }
  }

  const candidates = Array.from(allCandidates);
  return {
    detected_plate: candidates[0] ?? "",
    plate_candidates: candidates.slice(0, 4),
    ocr_ms: Date.now() - startedAt,
    ocr_raw: rawSamples.join(" | ").slice(0, 120),
    ocr_available: true,
  };
}
