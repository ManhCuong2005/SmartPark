import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Badge, Button, PageHeading, Panel } from "../components/ui";
import { useAdmin } from "../data/store";
import { supabase } from "../data/supabase";

type DetectionBox = {
  kind: "vehicle" | "plate" | "other";
  label: string;
  label_vi: string;
  confidence: number;
  box: { x1: number; y1: number; x2: number; y2: number };
  box_pct: { x: number; y: number; w: number; h: number };
};

type GateAnalysis = {
  ok: boolean;
  lane_name: string;
  captured_at: string;
  inference_ms: number;
  ocr_ms?: number;
  detected_plate?: string;
  plate_candidates?: string[];
  preview_data_url?: string;
  image_size: { width: number; height: number };
  models_used: string[];
  counts: {
    cars: number;
    motorcycles: number;
    people: number;
    license_plates: number;
    total_objects: number;
  };
  dominant_vehicle_kind: "car" | "motorcycle" | null;
  overlapping_vehicles: boolean;
  detections: DetectionBox[];
};

type GateEvent = {
  id: string;
  timestamp: string;
  action: "open" | "close";
  lane_name: string;
  lot_id: string | null;
  lot_name: string;
  plate: string;
  booking_id: string | null;
  reason: string;
  actor: string;
  mode: "webhook" | "simulation";
  delivered: boolean;
  detail: string;
};

const AI_BASE_URL = (() => {
  const configured = (import.meta.env.VITE_AI_URL as string | undefined) ?? "";
  if (configured) return configured.replace(/\/smartpark-ai\/?$/, "");
  return import.meta.env.DEV ? "http://127.0.0.1:8787" : "";
})();

async function authHeaders(): Promise<Record<string, string>> {
  const {
    data: { session },
  } = await supabase.auth.getSession();
  return {
    "Content-Type": "application/json",
    ...(session?.access_token
      ? { Authorization: `Bearer ${session.access_token}` }
      : {}),
  };
}

function normalizePlate(value: string) {
  return value.toUpperCase().replace(/[^A-Z0-9]/g, "");
}

function createSampleGateImageDataUrl(): string {
  const canvas = document.createElement("canvas");
  canvas.width = 640;
  canvas.height = 400;
  const ctx = canvas.getContext("2d");
  if (!ctx) return "";
  ctx.fillStyle = "#1e293b";
  ctx.fillRect(0, 0, 640, 400);
  // Asphalt road + lane markers
  ctx.fillStyle = "#334155";
  ctx.fillRect(0, 220, 640, 180);
  ctx.strokeStyle = "#f8fafc";
  ctx.lineWidth = 4;
  ctx.setLineDash([18, 14]);
  ctx.beginPath();
  ctx.moveTo(40, 310);
  ctx.lineTo(600, 310);
  ctx.stroke();
  ctx.setLineDash([]);
  // Simple stylized vehicle front silhouette
  ctx.fillStyle = "#2563eb";
  ctx.fillRect(180, 140, 280, 140);
  ctx.fillStyle = "#93c5fd";
  ctx.fillRect(215, 155, 210, 52);
  ctx.fillStyle = "#f8fafc";
  ctx.fillRect(265, 232, 110, 32);
  ctx.fillStyle = "#0f172a";
  ctx.font = "bold 16px sans-serif";
  ctx.textAlign = "center";
  ctx.fillText("43A-123.45", 320, 254);
  ctx.fillStyle = "#e2e8f0";
  ctx.font = "13px sans-serif";
  ctx.textAlign = "left";
  ctx.fillText("SMARTPARK GATE CAM · SAMPLE FRAME", 16, 26);
  return canvas.toDataURL("image/jpeg", 0.9);
}

export function GateCameraPage() {
  const { data, notice } = useAdmin();
  const [sourceMode, setSourceMode] = useState<"webcam" | "upload" | "ip">(
    "upload",
  );
  const [selectedLotId, setSelectedLotId] = useState<string>("");
  const [laneName, setLaneName] = useState("Làn vào 1");
  const [snapshotUrl, setSnapshotUrl] = useState("");
  const [framePreview, setFramePreview] = useState<string>("");
  const [analysis, setAnalysis] = useState<GateAnalysis | null>(null);
  const [analyzing, setAnalyzing] = useState(false);
  const [cameraActive, setCameraActive] = useState(false);
  const [autoScan, setAutoScan] = useState(false);
  const [plateInput, setPlateInput] = useState("");
  const [triggerBusy, setTriggerBusy] = useState(false);
  const [barrierMode, setBarrierMode] = useState<"webhook" | "simulation">(
    "simulation",
  );
  const [events, setEvents] = useState<GateEvent[]>([]);
  const [errorText, setErrorText] = useState("");

  const videoRef = useRef<HTMLVideoElement | null>(null);
  const streamRef = useRef<MediaStream | null>(null);

  const activeLotId = selectedLotId || data.lots[0]?.id || "";
  const activeLot = useMemo(
    () => data.lots.find((l) => l.id === activeLotId) ?? data.lots[0] ?? null,
    [data.lots, activeLotId],
  );

  const lotActiveBookings = useMemo(
    () =>
      data.bookings.filter(
        (b) =>
          (!activeLot || b.lotId === activeLot.id) &&
          (b.status === "Đã xác nhận" || b.status === "Đang sử dụng"),
      ),
    [data.bookings, activeLot],
  );

  const matchedBooking = useMemo(() => {
    const clean = normalizePlate(plateInput);
    if (!clean) return null;
    return (
      lotActiveBookings.find((b) => normalizePlate(b.plate) === clean) ??
      data.bookings.find((b) => normalizePlate(b.plate) === clean) ??
      null
    );
  }, [plateInput, lotActiveBookings, data.bookings]);

  const loadGateEvents = useCallback(async () => {
    try {
      const resp = await fetch(`${AI_BASE_URL}/api/gate/events`, {
        headers: await authHeaders(),
      });
      if (!resp.ok) return;
      const json = (await resp.json()) as {
        barrier_mode?: "webhook" | "simulation";
        events?: GateEvent[];
      };
      if (json.barrier_mode) setBarrierMode(json.barrier_mode);
      if (Array.isArray(json.events)) setEvents(json.events);
    } catch {
      /* AI server offline — user gets actionable hint on analyze/trigger */
    }
  }, []);

  useEffect(() => {
    void loadGateEvents();
  }, [loadGateEvents]);

  const stopWebcam = useCallback(() => {
    setAutoScan(false);
    setCameraActive(false);
    if (streamRef.current) {
      for (const track of streamRef.current.getTracks()) track.stop();
      streamRef.current = null;
    }
    if (videoRef.current) videoRef.current.srcObject = null;
  }, []);

  useEffect(() => () => stopWebcam(), [stopWebcam]);

  async function startWebcam() {
    setErrorText("");
    if (!navigator.mediaDevices?.getUserMedia) {
      setErrorText(
        "Trình duyệt chưa hỗ trợ truy cập Webcam hoặc đang chạy trên kết nối không an toàn.",
      );
      return;
    }
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: "environment", width: { ideal: 960 } },
        audio: false,
      });
      streamRef.current = stream;
      if (videoRef.current) {
        videoRef.current.srcObject = stream;
        await videoRef.current.play();
      }
      setCameraActive(true);
    } catch (err) {
      setErrorText(
        `Không mở được Webcam: ${err instanceof Error ? err.message : String(err)}`,
      );
    }
  }

  const analyzeImage = useCallback(
    async (opts: { imageBase64?: string; ipUrl?: string }) => {
      if (analyzing) return;
      setAnalyzing(true);
      setErrorText("");
      try {
        const resp = await fetch(`${AI_BASE_URL}/api/gate/analyze`, {
          method: "POST",
          headers: await authHeaders(),
          body: JSON.stringify({
            lane_name: laneName,
            lot_id: activeLot?.id ?? null,
            ...(opts.imageBase64 ? { image_base64: opts.imageBase64 } : {}),
            ...(opts.ipUrl ? { snapshot_url: opts.ipUrl } : {}),
          }),
        });
        const json = (await resp.json()) as GateAnalysis & { error?: string };
        if (!resp.ok || json.error) {
          throw new Error(json.error || `AI server lỗi (${resp.status})`);
        }
        if (json.preview_data_url) setFramePreview(json.preview_data_url);
        if (json.detected_plate) setPlateInput(json.detected_plate);
        setAnalysis(json);
      } catch (err) {
        const msg =
          err instanceof TypeError
            ? "Không kết nối được AI Server cục bộ (mặc định http://127.0.0.1:8787). Hãy khởi động bằng Run-SmartPark.cmd hoặc node tools/ai-server/server.mjs."
            : err instanceof Error
              ? err.message
              : String(err);
        setErrorText(msg);
      } finally {
        setAnalyzing(false);
      }
    },
    [analyzing, laneName, activeLot],
  );

  const captureWebcamAndScan = useCallback(async () => {
    const video = videoRef.current;
    if (!video || !video.videoWidth || !video.videoHeight) return;
    const canvas = document.createElement("canvas");
    canvas.width = video.videoWidth;
    canvas.height = video.videoHeight;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    ctx.drawImage(video, 0, 0, canvas.width, canvas.height);
    const dataUrl = canvas.toDataURL("image/jpeg", 0.85);
    setFramePreview(dataUrl);
    await analyzeImage({ imageBase64: dataUrl });
  }, [analyzeImage]);

  useEffect(() => {
    if (!autoScan || !cameraActive) return;
    const timer = window.setInterval(() => {
      void captureWebcamAndScan();
    }, 3000);
    return () => window.clearInterval(timer);
  }, [autoScan, cameraActive, captureWebcamAndScan]);

  function onFileSelected(file: File | null) {
    if (!file) return;
    const reader = new FileReader();
    reader.onload = () => {
      const dataUrl = String(reader.result ?? "");
      setFramePreview(dataUrl);
      void analyzeImage({ imageBase64: dataUrl });
    };
    reader.readAsDataURL(file);
  }

  function runSampleFrame() {
    const sample = createSampleGateImageDataUrl();
    setFramePreview(sample);
    void analyzeImage({ imageBase64: sample });
  }

  async function triggerBarrier(action: "open" | "close") {
    setTriggerBusy(true);
    setErrorText("");
    try {
      const resp = await fetch(`${AI_BASE_URL}/api/gate/trigger`, {
        method: "POST",
        headers: await authHeaders(),
        body: JSON.stringify({
          action,
          lane_name: laneName,
          lot_id: activeLot?.id ?? null,
          lot_name: activeLot?.name ?? "",
          plate: normalizePlate(plateInput),
          booking_id: matchedBooking?.id ?? null,
          reason: matchedBooking
            ? `Khớp vé ${matchedBooking.id} (${matchedBooking.customer})`
            : "Điều khiển thủ công từ Camera làn xe",
        }),
      });
      const json = (await resp.json()) as {
        ok?: boolean;
        event?: GateEvent;
        error?: string;
      };
      if (!resp.ok || json.error) {
        throw new Error(json.error || `Không gửi được lệnh cổng (${resp.status})`);
      }
      if (json.event) {
        setBarrierMode(json.event.mode);
        setEvents((prev) => [json.event!, ...prev].slice(0, 50));
        notice(
          action === "open"
            ? `Đã phát lệnh MỞ thanh chắn (${laneName}).`
            : `Đã phát lệnh ĐÓNG thanh chắn (${laneName}).`,
        );
      }
    } catch (err) {
      setErrorText(
        err instanceof TypeError
          ? "Chưa kết nối được AI Server cục bộ để phát lệnh barrier."
          : err instanceof Error
            ? err.message
            : String(err),
      );
    } finally {
      setTriggerBusy(false);
    }
  }

  return (
    <>
      <PageHeading
        title="Camera làn xe & Barrier"
        subtitle="Giám sát khung hình cổng trực tiếp bằng YOLOv8 ONNX cục bộ, đối chiếu vé và điều khiển thanh chắn."
        action={
          <div className="gate-header-badges">
            <Badge tone={barrierMode === "webhook" ? "green" : "blue"}>
              {barrierMode === "webhook"
                ? "Barrier: Webhook thật"
                : "Barrier: Mô phỏng cục bộ"}
            </Badge>
          </div>
        }
      />

      <div className="gate-grid">
        <Panel className="gate-camera-panel">
          <div className="panel-heading">
            <div>
              <h2>Khung hình AI Vision (YOLOv8 ONNX)</h2>
              <p>
                Chạy trực tiếp model <code>yolov8n.onnx</code> +{" "}
                <code>license_plate_yolo.onnx</code> nội bộ (0 phí API).
              </p>
            </div>
            <div className="gate-mode-tabs" role="tablist" aria-label="Nguồn camera">
              <button
                type="button"
                role="tab"
                aria-selected={sourceMode === "upload"}
                className={sourceMode === "upload" ? "active" : ""}
                onClick={() => {
                  stopWebcam();
                  setSourceMode("upload");
                }}
              >
                Ảnh chụp
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={sourceMode === "webcam"}
                className={sourceMode === "webcam" ? "active" : ""}
                onClick={() => setSourceMode("webcam")}
              >
                Webcam
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={sourceMode === "ip"}
                className={sourceMode === "ip" ? "active" : ""}
                onClick={() => {
                  stopWebcam();
                  setSourceMode("ip");
                }}
              >
                Camera IP
              </button>
            </div>
          </div>

          <div className="gate-controls-row">
            {sourceMode === "upload" && (
              <>
                <label className="button gate-upload-btn">
                  Chọn ảnh từ máy
                  <input
                    type="file"
                    accept="image/*"
                    onChange={(e) => onFileSelected(e.target.files?.[0] ?? null)}
                  />
                </label>
                <Button
                  type="button"
                  secondary
                  disabled={analyzing}
                  onClick={runSampleFrame}
                >
                  {analyzing ? "Đang nhận diện…" : "Quét khung hình mẫu"}
                </Button>
              </>
            )}

            {sourceMode === "webcam" && (
              <>
                {!cameraActive ? (
                  <Button type="button" onClick={() => void startWebcam()}>
                    Bật Webcam làn xe
                  </Button>
                ) : (
                  <>
                    <Button
                      type="button"
                      disabled={analyzing}
                      onClick={() => void captureWebcamAndScan()}
                    >
                      {analyzing ? "Đang quét…" : "Chụp & nhận diện ngay"}
                    </Button>
                    <Button
                      type="button"
                      secondary
                      onClick={() => setAutoScan((v) => !v)}
                    >
                      {autoScan ? "Dừng tự quét (3s)" : "Tự quét mỗi 3s"}
                    </Button>
                    <Button type="button" secondary onClick={stopWebcam}>
                      Tắt Webcam
                    </Button>
                  </>
                )}
              </>
            )}

            {sourceMode === "ip" && (
              <div className="gate-ip-row">
                <input
                  aria-label="URL Camera IP (HTTP Snapshot hoặc RTSP)"
                  placeholder="http://192.168.1.50/snapshot.jpg hoặc rtsp://user:pass@192.168.1.50:554/stream1"
                  value={snapshotUrl}
                  onChange={(e) => setSnapshotUrl(e.target.value)}
                />
                <Button
                  type="button"
                  disabled={analyzing || !snapshotUrl.trim()}
                  onClick={() => {
                    const trimmed = snapshotUrl.trim();
                    if (/^https?:\/\//i.test(trimmed)) setFramePreview(trimmed);
                    void analyzeImage({ ipUrl: trimmed });
                  }}
                >
                  {analyzing ? "Đang tải…" : "Quét từ Camera IP / RTSP"}
                </Button>
              </div>
            )}
          </div>

          {errorText && (
            <p className="gate-error" role="alert">
              {errorText}
            </p>
          )}

          <div className="gate-viewport">
            <video
              ref={videoRef}
              className={`gate-video ${cameraActive && sourceMode === "webcam" ? "is-visible" : ""}`}
              muted
              playsInline
            />
            {framePreview && !(cameraActive && sourceMode === "webcam") && (
              <img
                src={framePreview}
                alt="Khung hình làn xe đang phân tích"
                className="gate-frame-img"
              />
            )}
            {!framePreview && !(cameraActive && sourceMode === "webcam") && (
              <div className="gate-placeholder">
                <strong>Chưa có khung hình làn xe</strong>
                <p>
                  Chọn ảnh chụp, bật Webcam hoặc bấm "Quét khung hình mẫu" để
                  chạy YOLOv8 ONNX.
                </p>
              </div>
            )}
            {analysis?.detections.map((d, idx) => (
              <div
                key={`${d.label}-${idx}`}
                className={`gate-box kind-${d.kind}`}
                style={{
                  left: `${d.box_pct.x}%`,
                  top: `${d.box_pct.y}%`,
                  width: `${d.box_pct.w}%`,
                  height: `${d.box_pct.h}%`,
                }}
              >
                <span>
                  {d.label_vi} · {Math.round(d.confidence * 100)}%
                </span>
              </div>
            ))}
          </div>

          <div className="gate-stats">
            <div className="gate-stat-chip">
              <small>Ô tô</small>
              <strong>{analysis?.counts.cars ?? 0}</strong>
            </div>
            <div className="gate-stat-chip">
              <small>Xe máy</small>
              <strong>{analysis?.counts.motorcycles ?? 0}</strong>
            </div>
            <div className="gate-stat-chip">
              <small>Biển số AI đọc</small>
              <strong>{analysis?.detected_plate || "—"}</strong>
            </div>
            <div className="gate-stat-chip">
              <small>Độ trễ ONNX / OCR</small>
              <strong>
                {analysis
                  ? `${analysis.inference_ms}ms${analysis.ocr_ms ? ` / ${analysis.ocr_ms}ms` : ""}`
                  : "—"}
              </strong>
            </div>
          </div>

          {analysis?.plate_candidates && analysis.plate_candidates.length > 0 && (
            <div className="gate-ocr-strip">
              <span>ALPR tự nhận diện biển số:</span>
              {analysis.plate_candidates.map((cand) => (
                <button
                  key={cand}
                  type="button"
                  className={
                    normalizePlate(plateInput) === cand ? "selected" : ""
                  }
                  onClick={() => setPlateInput(cand)}
                >
                  {cand}
                </button>
              ))}
            </div>
          )}
        </Panel>

        <Panel className="gate-control-panel">
          <div className="panel-heading">
            <div>
              <h2>Đối chiếu vé & Điều khiển cổng</h2>
              <p>Chọn bãi, làn xe và đối chiếu biển số trước khi mở barrier.</p>
            </div>
          </div>

          <div className="edit-form">
            <label>
              Bãi đỗ giám sát
              <select
                aria-label="Bãi đỗ giám sát"
                value={activeLotId}
                onChange={(e) => setSelectedLotId(e.target.value)}
              >
                {data.lots.map((l) => (
                  <option key={l.id} value={l.id}>
                    {l.name} ({Math.max(0, l.capacity - l.occupied)}/
                    {l.capacity} chỗ trống)
                  </option>
                ))}
              </select>
            </label>

            <label>
              Làn xe
              <select
                aria-label="Làn xe"
                value={laneName}
                onChange={(e) => setLaneName(e.target.value)}
              >
                <option value="Làn vào 1">Làn vào 1</option>
                <option value="Làn ra 1">Làn ra 1</option>
                <option value="Làn xe máy">Làn xe máy</option>
              </select>
            </label>

            <label>
              Biển số đối chiếu
              <input
                aria-label="Biển số đối chiếu"
                placeholder="VD: 43A12345"
                value={plateInput}
                onChange={(e) => setPlateInput(e.target.value.toUpperCase())}
              />
            </label>
          </div>

          {lotActiveBookings.length > 0 && (
            <div className="gate-quick-plates">
              <small>Vé đang hoạt động tại bãi:</small>
              <div>
                {lotActiveBookings.slice(0, 6).map((b) => (
                  <button
                    key={b.id}
                    type="button"
                    className={
                      normalizePlate(plateInput) === normalizePlate(b.plate)
                        ? "selected"
                        : ""
                    }
                    onClick={() => setPlateInput(b.plate)}
                  >
                    {b.plate} · {b.status}
                  </button>
                ))}
              </div>
            </div>
          )}

          <div className={`gate-match-card ${matchedBooking ? "matched" : ""}`}>
            {matchedBooking ? (
              <>
                <div className="gate-match-head">
                  <strong>Khớp vé {matchedBooking.id.slice(0, 8)}</strong>
                  <Badge>{matchedBooking.status}</Badge>
                </div>
                <p>
                  Khách: <b>{matchedBooking.customer}</b> · Biển số:{" "}
                  <b>{matchedBooking.plate}</b>
                </p>
                <small>
                  Bãi: {data.lotNames[matchedBooking.lotId] ?? activeLot?.name ?? "—"} · Khung giờ:{" "}
                  {matchedBooking.date} {matchedBooking.start}–{matchedBooking.end}
                </small>
              </>
            ) : (
              <p>
                {plateInput.trim()
                  ? `Không tìm thấy vé khớp biển số "${normalizePlate(plateInput)}".`
                  : "Nhập hoặc chọn biển số để đối chiếu nhanh với dữ liệu vé."}
              </p>
            )}
          </div>

          <div className="gate-actions">
            <Button
              type="button"
              disabled={triggerBusy}
              onClick={() => void triggerBarrier("open")}
            >
              {triggerBusy ? "Đang gửi lệnh…" : "Mở thanh chắn (Barrier)"}
            </Button>
            <Button
              type="button"
              secondary
              disabled={triggerBusy}
              onClick={() => void triggerBarrier("close")}
            >
              Đóng thanh chắn
            </Button>
          </div>
        </Panel>
      </div>

      <Panel className="gate-events-panel">
        <div className="panel-heading">
          <div>
            <h2>Nhật ký điều khiển làn xe</h2>
            <p>Lưu lịch sử mở/đóng cổng trong phiên chạy AI Server hiện tại.</p>
          </div>
          <Button
            type="button"
            secondary
            onClick={() => void loadGateEvents()}
          >
            Làm mới
          </Button>
        </div>

        <div className="table-scroll">
          <table>
            <thead>
              <tr>
                <th>THỜI GIAN</th>
                <th>LÀN XE</th>
                <th>HÀNH ĐỘNG</th>
                <th>BIỂN SỐ</th>
                <th>CHẾ ĐỘ</th>
                <th>CHI TIẾT</th>
              </tr>
            </thead>
            <tbody>
              {events.length === 0 ? (
                <tr>
                  <td colSpan={6} className="gate-empty-row">
                    Chưa có lệnh điều khiển barrier nào trong phiên này.
                  </td>
                </tr>
              ) : (
                events.map((ev) => (
                  <tr key={ev.id}>
                    <td>{new Date(ev.timestamp).toLocaleTimeString("vi-VN")}</td>
                    <td>{ev.lane_name}</td>
                    <td>
                      <Badge tone={ev.action === "open" ? "green" : "gray"}>
                        {ev.action === "open" ? "Mở cổng" : "Đóng cổng"}
                      </Badge>
                    </td>
                    <td>
                      <strong>{ev.plate || "—"}</strong>
                    </td>
                    <td>{ev.mode === "webhook" ? "Webhook" : "Mô phỏng"}</td>
                    <td>{ev.detail}</td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </Panel>
    </>
  );
}
