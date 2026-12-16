import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import * as ort from "onnxruntime-node";
import sharp from "sharp";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const modelsDir = path.resolve(__dirname, "..", "..", "models");

export const VEHICLE_MODEL_PATH = path.join(modelsDir, "yolov8n.onnx");
export const PLATE_MODEL_PATH = path.join(modelsDir, "license_plate_yolo.onnx");

const INPUT_SIZE = 640;

// Official COCO 80 class labels for yolov8n.onnx
const COCO_CLASSES = [
  "person", "bicycle", "car", "motorcycle", "airplane", "bus", "train", "truck",
  "boat", "traffic light", "fire hydrant", "stop sign", "parking meter", "bench",
  "bird", "cat", "dog", "horse", "sheep", "cow", "elephant", "bear", "zebra",
  "giraffe", "backpack", "umbrella", "handbag", "tie", "suitcase", "frisbee",
  "skis", "snowboard", "sports ball", "kite", "baseball bat", "baseball glove",
  "skateboard", "surfboard", "tennis racket", "bottle", "wine glass", "cup",
  "fork", "knife", "spoon", "bowl", "banana", "apple", "sandwich", "orange",
  "broccoli", "carrot", "hot dog", "pizza", "donut", "cake", "chair", "couch",
  "potted plant", "bed", "dining table", "toilet", "tv", "laptop", "mouse",
  "remote", "keyboard", "cell phone", "microwave", "oven", "toaster", "sink",
  "refrigerator", "book", "clock", "vase", "scissors", "teddy bear", "hair drier",
  "toothbrush",
];

const VI_LABELS = {
  person: "người",
  bicycle: "xe đạp",
  car: "ô tô",
  motorcycle: "xe máy",
  bus: "xe khách/buýt",
  truck: "xe tải",
  "traffic light": "đèn tín hiệu",
  "fire hydrant": "trụ chữa cháy",
  "stop sign": "biển báo",
  "parking meter": "trụ thu phí",
  bench: "ghế/vật cản",
  dog: "động vật",
  backpack: "hành lý/đồ bỏ quên",
  suitcase: "vali/hành lý",
  chair: "ghế/vật cản",
  license_plate: "biển số xe",
};

let vehicleSessionPromise = null;
let plateSessionPromise = null;

export function getEmbeddedModelsStatus() {
  const vehicleExists = fs.existsSync(VEHICLE_MODEL_PATH);
  const plateExists = fs.existsSync(PLATE_MODEL_PATH);
  return {
    ready: vehicleExists,
    models_dir: modelsDir,
    vehicle_detector: {
      file: "models/yolov8n.onnx",
      exists: vehicleExists,
      size_mb: vehicleExists
        ? Number((fs.statSync(VEHICLE_MODEL_PATH).size / 1_048_576).toFixed(2))
        : 0,
    },
    plate_detector: {
      file: "models/license_plate_yolo.onnx",
      exists: plateExists,
      size_mb: plateExists
        ? Number((fs.statSync(PLATE_MODEL_PATH).size / 1_048_576).toFixed(2))
        : 0,
    },
  };
}

async function getVehicleSession() {
  if (!fs.existsSync(VEHICLE_MODEL_PATH)) return null;
  vehicleSessionPromise ??= ort.InferenceSession.create(VEHICLE_MODEL_PATH, {
    executionProviders: ["cpu"],
  });
  return vehicleSessionPromise;
}

async function getPlateSession() {
  if (!fs.existsSync(PLATE_MODEL_PATH)) return null;
  plateSessionPromise ??= ort.InferenceSession.create(PLATE_MODEL_PATH, {
    executionProviders: ["cpu"],
  });
  return plateSessionPromise;
}

async function preprocessLetterbox(imageBuffer) {
  const image = sharp(imageBuffer).rotate();
  const meta = await image.metadata();
  const origW = meta.width || INPUT_SIZE;
  const origH = meta.height || INPUT_SIZE;

  const scale = Math.min(INPUT_SIZE / origW, INPUT_SIZE / origH);
  const newW = Math.round(origW * scale);
  const newH = Math.round(origH * scale);
  const padX = Math.floor((INPUT_SIZE - newW) / 2);
  const padY = Math.floor((INPUT_SIZE - newH) / 2);

  const { data } = await image
    .resize(newW, newH, { fit: "fill" })
    .extend({
      top: padY,
      bottom: INPUT_SIZE - newH - padY,
      left: padX,
      right: INPUT_SIZE - newW - padX,
      background: { r: 114, g: 114, b: 114 },
    })
    .removeAlpha()
    .raw()
    .toBuffer({ resolveWithObject: true });

  const pixels = INPUT_SIZE * INPUT_SIZE;
  const floatData = new Float32Array(3 * pixels);
  for (let i = 0; i < pixels; i++) {
    const r = data[i * 3] / 255.0;
    const g = data[i * 3 + 1] / 255.0;
    const b = data[i * 3 + 2] / 255.0;
    floatData[i] = r;
    floatData[pixels + i] = g;
    floatData[2 * pixels + i] = b;
  }

  return {
    tensor: new ort.Tensor("float32", floatData, [1, 3, INPUT_SIZE, INPUT_SIZE]),
    origW,
    origH,
    scale,
    padX,
    padY,
  };
}

function iou(a, b) {
  const x1 = Math.max(a.x1, b.x1);
  const y1 = Math.max(a.y1, b.y1);
  const x2 = Math.min(a.x2, b.x2);
  const y2 = Math.min(a.y2, b.y2);
  const inter = Math.max(0, x2 - x1) * Math.max(0, y2 - y1);
  if (inter <= 0) return 0;
  const areaA = Math.max(0, a.x2 - a.x1) * Math.max(0, a.y2 - a.y1);
  const areaB = Math.max(0, b.x2 - b.x1) * Math.max(0, b.y2 - b.y1);
  return inter / (areaA + areaB - inter + 1e-6);
}

function nms(boxes, iouThreshold = 0.45, maxDetections = 30) {
  boxes.sort((a, b) => b.confidence - a.confidence);
  const kept = [];
  for (const cand of boxes) {
    let suppressed = false;
    for (const prev of kept) {
      if (prev.label === cand.label && iou(prev, cand) > iouThreshold) {
        suppressed = true;
        break;
      }
    }
    if (!suppressed) {
      kept.push(cand);
      if (kept.length >= maxDetections) break;
    }
  }
  return kept;
}

function decodeYoloOutput(outputTensor, labels, prep, confThreshold = 0.3) {
  const dims = outputTensor.dims; // [1, 4 + numClasses, numAnchors]
  const numChannels = dims[1];
  const numAnchors = dims[2];
  const numClasses = numChannels - 4;
  const raw = outputTensor.data;
  const candidates = [];

  for (let i = 0; i < numAnchors; i++) {
    let bestClass = 0;
    let bestScore = -1;
    for (let c = 0; c < numClasses; c++) {
      const score = raw[(4 + c) * numAnchors + i];
      if (score > bestScore) {
        bestScore = score;
        bestClass = c;
      }
    }
    if (bestScore < confThreshold) continue;

    const cx = raw[i];
    const cy = raw[numAnchors + i];
    const w = raw[2 * numAnchors + i];
    const h = raw[3 * numAnchors + i];

    const x1 = Math.max(0, Math.round((cx - w / 2 - prep.padX) / prep.scale));
    const y1 = Math.max(0, Math.round((cy - h / 2 - prep.padY) / prep.scale));
    const x2 = Math.min(
      prep.origW,
      Math.round((cx + w / 2 - prep.padX) / prep.scale),
    );
    const y2 = Math.min(
      prep.origH,
      Math.round((cy + h / 2 - prep.padY) / prep.scale),
    );
    if (x2 <= x1 || y2 <= y1) continue;

    const label = labels[bestClass] ?? `class_${bestClass}`;
    candidates.push({
      label,
      label_vi: VI_LABELS[label] ?? label,
      confidence: Number(bestScore.toFixed(3)),
      box: { x1, y1, x2, y2 },
      x1,
      y1,
      x2,
      y2,
    });
  }

  return nms(candidates).map(({ x1, y1, x2, y2, ...rest }) => rest);
}

/**
 * Runs both embedded ONNX neural networks (YOLOv8n COCO + YOLOv8 License Plate)
 * directly on the provided image buffer (0 API calls, 0 Ollama required).
 */
export async function analyzeParkingImageOnnx(imageBase64) {
  const startedAt = Date.now();
  const imageBuffer = Buffer.from(imageBase64, "base64");
  const prep = await preprocessLetterbox(imageBuffer);

  const [vehicleSession, plateSession] = await Promise.all([
    getVehicleSession(),
    getPlateSession(),
  ]);

  let objects = [];
  if (vehicleSession) {
    const inputName = vehicleSession.inputNames[0];
    const outputName = vehicleSession.outputNames[0];
    const feeds = { [inputName]: prep.tensor };
    const results = await vehicleSession.run(feeds);
    objects = decodeYoloOutput(results[outputName], COCO_CLASSES, prep, 0.28);
  }

  let plates = [];
  if (plateSession) {
    const inputName = plateSession.inputNames[0];
    const outputName = plateSession.outputNames[0];
    const feeds = { [inputName]: prep.tensor };
    const results = await plateSession.run(feeds);
    plates = decodeYoloOutput(
      results[outputName],
      ["license_plate"],
      prep,
      0.32,
    );
  }

  const cars = objects.filter((o) =>
    ["car", "bus", "truck"].includes(o.label),
  );
  const motorcycles = objects.filter((o) =>
    ["motorcycle", "bicycle"].includes(o.label),
  );
  const people = objects.filter((o) => o.label === "person");
  const equipmentObjects = objects.filter((o) =>
    ["traffic light", "fire hydrant", "stop sign", "parking meter"].includes(
      o.label,
    ),
  );
  const obstacles = objects.filter((o) =>
    ["bench", "chair", "backpack", "suitcase", "dog"].includes(o.label),
  );

  // Detect crowded / overlapping vehicles (indicator of wrong_slot or collision risk)
  let overlappingVehicles = false;
  const allVehicles = [...cars, ...motorcycles];
  for (let i = 0; i < allVehicles.length; i++) {
    for (let j = i + 1; j < allVehicles.length; j++) {
      const a = allVehicles[i].box;
      const b = allVehicles[j].box;
      if (iou(a, b) > 0.15) {
        overlappingVehicles = true;
        break;
      }
    }
  }

  // Determine dominant vehicle kind for anti-fraud verification
  let dominantVehicleKind = null;
  if (cars.length > 0 && motorcycles.length === 0) {
    dominantVehicleKind = "car";
  } else if (motorcycles.length > 0 && cars.length === 0) {
    dominantVehicleKind = "motorcycle";
  } else if (cars.length > 0 && motorcycles.length > 0) {
    const topCar = cars[0].confidence;
    const topMoto = motorcycles[0].confidence;
    dominantVehicleKind = topCar >= topMoto ? "car" : "motorcycle";
  }

  return {
    inference_ms: Date.now() - startedAt,
    image_size: { width: prep.origW, height: prep.origH },
    models_used: [
      ...(vehicleSession ? ["models/yolov8n.onnx"] : []),
      ...(plateSession ? ["models/license_plate_yolo.onnx"] : []),
    ],
    counts: {
      cars: cars.length,
      motorcycles: motorcycles.length,
      people: people.length,
      license_plates: plates.length,
      equipment: equipmentObjects.length,
      obstacles: obstacles.length,
      total_objects: objects.length,
    },
    dominant_vehicle_kind: dominantVehicleKind,
    overlapping_vehicles: overlappingVehicles,
    objects: objects.slice(0, 15),
    plates: plates.slice(0, 5),
  };
}

/**
 * Converts real YOLOv8 ONNX detections + optional staff note into structured
 * incident triage JSON (works 100% locally with zero API key or Ollama).
 */
export function buildOnnxIncidentTriage(vision, { note = "", lotName = "" }) {
  const lowerNote = note.toLowerCase();
  const { counts, overlapping_vehicles: overlap, objects, plates } = vision;

  // Classify category combining neural visual detections + staff note context
  let category = "other";
  let priority = "medium";
  let suggestedAction =
    "Kiểm tra trực tiếp hiện trường, chụp bổ sung góc rõ nếu cần và báo chủ bãi.";

  if (/cháy|khói|ngập|nguy hiểm|trộm|đánh nhau|an ninh/i.test(lowerNote)) {
    category = "safety";
    priority = "urgent";
    suggestedAction =
      "Đảm bảo an toàn khu vực ngay lập tức, cách ly hiện trường và báo chủ bãi / bảo vệ.";
  } else if (/va quẹt|trầy|xước|móp|vỡ|hư hỏng|đâm/i.test(lowerNote)) {
    category = "vehicle_damage";
    priority = "high";
    suggestedAction =
      "Giữ nguyên hiện trường, chụp rõ vị trí hư hỏng cùng biển số và liên hệ chủ xe + chủ bãi.";
  } else if (/sai vé|không khớp|nhầm biển|vé giả/i.test(lowerNote)) {
    category = "ticket_mismatch";
    priority = "high";
    suggestedAction =
      "Đối chiếu lại mã QR vé, biển số thực tế và kiểm tra lịch sử check-in trên app.";
  } else if (
    /hỏng|gãy|cháy đèn|camera|barrier|thanh chắn|biển báo|thiết bị/i.test(
      lowerNote,
    ) ||
    (counts.equipment > 0 && counts.cars === 0 && counts.motorcycles === 0)
  ) {
    category = "equipment";
    priority = "medium";
    suggestedAction =
      "Đặt biển cảnh báo tạm thời, ngưng sử dụng vị trí ảnh hưởng và báo kỹ thuật bảo trì.";
  } else if (
    /sai ô|lấn vạch|đỗ chắn|chắn lối|đỗ bừa/i.test(lowerNote) ||
    overlap ||
    counts.cars + counts.motorcycles > 0
  ) {
    category = "wrong_slot";
    priority = overlap ? "high" : "medium";
    suggestedAction = overlap
      ? "Phát hiện phương tiện đỗ sát/chồng lấn nhau — kiểm tra lấn vạch và hướng dẫn chủ xe di chuyển lại đúng ô."
      : "Kiểm tra biển số và đối chiếu vị trí ô đỗ của xe trên sơ đồ bãi.";
  } else if (counts.obstacles > 0 || counts.people > 2) {
    category = "safety";
    priority = "medium";
    suggestedAction =
      "Kiểm tra vật cản / người tụ tập trong khu vực đỗ xe để đảm bảo lối di chuyển thông thoáng.";
  }

  const summaryParts = [];
  if (counts.cars > 0) summaryParts.push(`${counts.cars} ô tô`);
  if (counts.motorcycles > 0) summaryParts.push(`${counts.motorcycles} xe máy`);
  if (counts.people > 0) summaryParts.push(`${counts.people} người`);
  if (counts.license_plates > 0) {
    summaryParts.push(`${counts.license_plates} vùng biển số`);
  }
  if (counts.obstacles > 0) summaryParts.push(`${counts.obstacles} vật cản`);
  if (counts.equipment > 0) summaryParts.push(`${counts.equipment} thiết bị/biển báo`);

  const topDetections = [...objects.slice(0, 4), ...plates.slice(0, 2)]
    .map((d) => `${d.label_vi} (${Math.round(d.confidence * 100)}%)`)
    .join(", ");

  const descPieces = [
    lotName ? `[${lotName}]` : "",
    summaryParts.length > 0
      ? `YOLOv8 ONNX phát hiện: ${summaryParts.join(", ")} (${topDetections}).`
      : "YOLOv8 ONNX đã quét ảnh nhưng chưa phát hiện rõ phương tiện trong khung hình.",
    overlap ? "Các phương tiện có dấu hiệu đỗ sát hoặc chồng lấn khung hình." : "",
    note ? `Ghi chú nhân viên: ${note}.` : "",
  ].filter(Boolean);

  return {
    category,
    priority,
    detected_plate: "",
    description: descPieces.join(" ").slice(0, 450),
    suggested_action: suggestedAction,
    vision_detections: {
      inference_ms: vision.inference_ms,
      models_used: vision.models_used,
      counts: vision.counts,
      dominant_vehicle_kind: vision.dominant_vehicle_kind,
      overlapping_vehicles: vision.overlapping_vehicles,
      top_objects: objects.slice(0, 8),
      plates: plates.slice(0, 3),
    },
  };
}
