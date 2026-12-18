import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  Badge,
  Button,
  Empty,
  Metric,
  PageHeading,
  Panel,
  SearchField,
} from "../components/ui";
import {
  analyzeLaneCanvas,
  formatPlateDisplay,
  isValidPlate,
  matchPlateWithSystem,
  normalizePlate,
  readPlateOnDevice,
  renderSampleLaneFrame,
  type GateMatchResult,
  type LaneDirection,
  type LaneVisionResult,
} from "../data/local-ai";
import { formatDateTime, money, vehicleKindLabel, type VehicleKind } from "../data/models";
import { useAdmin } from "../data/store";

type GateEvent = {
  id: string;
  at: string;
  lotName: string;
  direction: LaneDirection;
  plate: string;
  vehicleKind: VehicleKind;
  matchStatus: GateMatchResult["status"];
  headline: string;
  barrierAction: "AUTO_OPEN" | "MANUAL_OPEN" | "HELD_CLOSED";
  fee: number;
};

const LOG_STORAGE_KEY = "smartpark:admin-lane-events";

function loadGateEvents(): GateEvent[] {
  try {
    const raw = localStorage.getItem(LOG_STORAGE_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? (parsed as GateEvent[]).slice(0, 60) : [];
  } catch {
    return [];
  }
}

export function LaneCameraPage() {
  const { data, notice } = useAdmin();
  const [lotId, setLotId] = useState<string>(() => data.lots[0]?.id ?? "");
  const [direction, setDirection] = useState<LaneDirection>("entry");
  const [autoOpen, setAutoOpen] = useState(true);
  const [barrierOpen, setBarrierOpen] = useState(false);
  const [cameraActive, setCameraActive] = useState(false);
  const [scanning, setScanning] = useState(false);
  const [plateInput, setPlateInput] = useState("");
  const [ocrEngine, setOcrEngine] = useState("SmartPark Vision AI (On-device)");
  const [vision, setVision] = useState<LaneVisionResult | null>(null);
  const [matchResult, setMatchResult] = useState<GateMatchResult | null>(null);
  const [events, setEvents] = useState<GateEvent[]>(loadGateEvents);
  const [logSearch, setLogSearch] = useState("");
  const [logFilter, setLogFilter] = useState<"all" | LaneDirection>("all");

  const videoRef = useRef<HTMLVideoElement | null>(null);
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const barrierTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(() => {
    if (!lotId && data.lots.length > 0) {
      setLotId(data.lots[0].id);
    }
  }, [data.lots, lotId]);

  const activeLot = useMemo(
    () => data.lots.find((l) => l.id === lotId) ?? data.lots[0] ?? null,
    [data.lots, lotId],
  );

  const persistEvent = useCallback((event: GateEvent) => {
    setEvents((prev) => {
      const next = [event, ...prev].slice(0, 60);
      try {
        localStorage.setItem(LOG_STORAGE_KEY, JSON.stringify(next));
      } catch {
        /* Ignore storage quota errors. */
      }
      return next;
    });
  }, []);

  const triggerBarrier = useCallback((open: boolean) => {
    if (barrierTimerRef.current) clearTimeout(barrierTimerRef.current);
    setBarrierOpen(open);
    if (open) {
      barrierTimerRef.current = setTimeout(() => {
        setBarrierOpen(false);
      }, 6500);
    }
  }, []);

  const stopCamera = useCallback(() => {
    if (streamRef.current) {
      for (const track of streamRef.current.getTracks()) track.stop();
      streamRef.current = null;
    }
    if (videoRef.current) videoRef.current.srcObject = null;
    setCameraActive(false);
  }, []);

  useEffect(() => {
    return () => {
      stopCamera();
      if (barrierTimerRef.current) clearTimeout(barrierTimerRef.current);
    };
  }, [stopCamera]);

  async function startWebcam() {
    if (!navigator.mediaDevices?.getUserMedia) {
      notice("Trình duyệt chưa hỗ trợ webcam trực tiếp. Bạn có thể tải ảnh hoặc chạy khung hình làn mẫu.");
      return;
    }
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: "environment", width: { ideal: 640 }, height: { ideal: 360 } },
        audio: false,
      });
      streamRef.current = stream;
      if (videoRef.current) {
        videoRef.current.srcObject = stream;
        await videoRef.current.play();
      }
      setCameraActive(true);
      notice("Đã kết nối camera làn xe chạy trực tiếp trên máy.");
    } catch {
      notice("Không truy cập được webcam. Vui lòng cấp quyền hoặc dùng chế độ ảnh/làn mẫu.");
    }
  }

  const runDetectionPipeline = useCallback(
    async (hintPlate?: string) => {
      const canvas = canvasRef.current;
      if (!canvas) return;
      setScanning(true);
      try {
        if (cameraActive && videoRef.current && videoRef.current.videoWidth > 0) {
          canvas.width = 640;
          canvas.height = 360;
          const ctx = canvas.getContext("2d");
          ctx?.drawImage(videoRef.current, 0, 0, canvas.width, canvas.height);
        }

        const analyzed = analyzeLaneCanvas(canvas);
        setVision(analyzed);

        const ocr = await readPlateOnDevice(canvas, hintPlate);
        setOcrEngine(ocr.engine);

        const resolvedPlate =
          ocr.plate ||
          (hintPlate ? normalizePlate(hintPlate) : "") ||
          normalizePlate(plateInput);

        if (resolvedPlate) setPlateInput(resolvedPlate);

        const matched = matchPlateWithSystem(
          resolvedPlate,
          data,
          direction,
          activeLot?.id ?? "",
          analyzed.vehicleKind,
        );
        setMatchResult(matched);

        const shouldAutoOpen = autoOpen && matched.shouldOpenBarrier;
        if (shouldAutoOpen) triggerBarrier(true);
        else setBarrierOpen(false);

        persistEvent({
          id: `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
          at: new Date().toISOString(),
          lotName: matched.lot?.name ?? activeLot?.name ?? "Bãi đỗ",
          direction,
          plate: matched.plate || "CHƯA RÕ",
          vehicleKind: matched.vehicleKind,
          matchStatus: matched.status,
          headline: matched.headline,
          barrierAction: shouldAutoOpen ? "AUTO_OPEN" : "HELD_CLOSED",
          fee: matched.estimatedFee,
        });
      } finally {
        setScanning(false);
      }
    },
    [activeLot, autoOpen, cameraActive, data, direction, persistEvent, plateInput, triggerBarrier],
  );

  function handleUploadImage(file: File | null) {
    if (!file || !canvasRef.current) return;
    stopCamera();
    const url = URL.createObjectURL(file);
    const img = new Image();
    img.onload = () => {
      const canvas = canvasRef.current;
      if (canvas) {
        canvas.width = 640;
        canvas.height = 360;
        const ctx = canvas.getContext("2d");
        ctx?.drawImage(img, 0, 0, canvas.width, canvas.height);
        void runDetectionPipeline();
      }
      URL.revokeObjectURL(url);
    };
    img.onerror = () => {
      URL.revokeObjectURL(url);
      notice("Không đọc được tệp ảnh đã chọn.");
    };
    img.src = url;
  }

  function simulateFromBooking(kind: VehicleKind, plate: string) {
    stopCamera();
    const canvas = canvasRef.current;
    if (!canvas) return;
    renderSampleLaneFrame(
      canvas,
      plate,
      kind,
      direction,
      activeLot?.name ?? "SmartPark",
    );
    void runDetectionPipeline(plate);
  }

  function handleManualVerify() {
    const clean = normalizePlate(plateInput);
    if (!clean) {
      notice("Vui lòng nhập biển số cần kiểm tra.");
      return;
    }
    const matched = matchPlateWithSystem(
      clean,
      data,
      direction,
      activeLot?.id ?? "",
      vision?.vehicleKind ?? "unknown",
    );
    setMatchResult(matched);
    const shouldAutoOpen = autoOpen && matched.shouldOpenBarrier;
    if (shouldAutoOpen) triggerBarrier(true);
    persistEvent({
      id: `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
      at: new Date().toISOString(),
      lotName: matched.lot?.name ?? activeLot?.name ?? "Bãi đỗ",
      direction,
      plate: clean,
      vehicleKind: matched.vehicleKind,
      matchStatus: matched.status,
      headline: matched.headline,
      barrierAction: shouldAutoOpen ? "AUTO_OPEN" : "HELD_CLOSED",
      fee: matched.estimatedFee,
    });
  }

  function handleManualBarrierToggle() {
    const next = !barrierOpen;
    triggerBarrier(next);
    if (next) {
      persistEvent({
        id: `${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
        at: new Date().toISOString(),
        lotName: activeLot?.name ?? "Bãi đỗ",
        direction,
        plate: normalizePlate(plateInput) || "MỞ THỦ CÔNG",
        vehicleKind: matchResult?.vehicleKind ?? "unknown",
        matchStatus: matchResult?.status ?? "WALKIN_ALLOWED",
        headline: "Quản trị mở barrier thủ công",
        barrierAction: "MANUAL_OPEN",
        fee: matchResult?.estimatedFee ?? 0,
      });
      notice("Đã gửi lệnh mở barrier thủ công (tự đóng sau 6,5 giây).");
    }
  }

  // Pick quick real plates from current system bookings for 1-click AI demo/testing
  const sampleBookings = useMemo(() => {
    const confirmed = data.bookings.find(
      (b) => b.status === "Đã xác nhận" && (!lotId || b.lotId === lotId),
    );
    const parked = data.bookings.find(
      (b) => b.status === "Đang sử dụng" && (!lotId || b.lotId === lotId),
    );
    return {
      confirmedPlate: confirmed?.plate ?? "43A12345",
      confirmedKind: confirmed?.vehicleKind ?? ("car" as VehicleKind),
      parkedPlate: parked?.plate ?? "59X299881",
      parkedKind: parked?.vehicleKind ?? ("motorcycle" as VehicleKind),
    };
  }, [data.bookings, lotId]);

  const filteredEvents = useMemo(() => {
    const q = logSearch.trim().toLocaleLowerCase("vi");
    return events.filter((ev) => {
      if (logFilter !== "all" && ev.direction !== logFilter) return false;
      if (!q) return true;
      return `${ev.plate} ${ev.lotName} ${ev.headline}`
        .toLocaleLowerCase("vi")
        .includes(q);
    });
  }, [events, logFilter, logSearch]);

  const autoOpenCount = useMemo(
    () => events.filter((e) => e.barrierAction === "AUTO_OPEN").length,
    [events],
  );
  const heldCount = useMemo(
    () => events.filter((e) => e.barrierAction === "HELD_CLOSED").length,
    [events],
  );

  return (
    <div className="page">
      <PageHeading
        title="Camera làn xe & Barrier"
        subtitle="AI nhận diện xe, đọc biển số trực tiếp trên máy, tự khớp vé đặt trước và điều khiển barrier"
        action={
          <div className="row-actions">
            <select
              aria-label="Chọn bãi điều khiển làn"
              className="select"
              value={lotId}
              onChange={(e) => setLotId(e.target.value)}
            >
              {data.lots.length === 0 ? (
                <option value="">Chưa có bãi đỗ</option>
              ) : (
                data.lots.map((l) => (
                  <option key={l.id} value={l.id}>
                    {l.name} ({l.occupied}/{l.capacity})
                  </option>
                ))
              )}
            </select>
            <div className="lane-dir-tabs" role="tablist" aria-label="Chọn chiều làn">
              <button
                type="button"
                role="tab"
                aria-selected={direction === "entry"}
                className={`tab-btn${direction === "entry" ? " active" : ""}`}
                onClick={() => setDirection("entry")}
              >
                Làn xe vào
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={direction === "exit"}
                className={`tab-btn${direction === "exit" ? " active" : ""}`}
                onClick={() => setDirection("exit")}
              >
                Làn xe ra
              </button>
            </div>
          </div>
        }
      />

      <div className="metrics four">
        <Metric
          label="Trạng thái Barrier"
          value={barrierOpen ? "Đang mở" : "Đang đóng"}
          tone={barrierOpen ? "green" : "blue"}
          uiIcon="car"
          detail={autoOpen ? "Chế độ tự động bật" : "Chế độ xác nhận tay"}
        />
        <Metric
          label="Chỗ trống hiện tại"
          value={activeLot ? `${activeLot.availableSlots}/${activeLot.capacity}` : "—"}
          tone="blue"
          uiIcon="lot"
          detail={
            activeLot
              ? `Ô tô: ${activeLot.carRemaining} · Xe máy: ${activeLot.motorcycleRemaining}`
              : "Chọn bãi đỗ"
          }
        />
        <Metric
          label="Mở tự động hôm nay"
          value={String(autoOpenCount)}
          tone="green"
          uiIcon="trend-up"
          detail="Khớp vé / xe hợp lệ"
        />
        <Metric
          label="Cảnh báo giữ cổng"
          value={String(heldCount)}
          tone="amber"
          uiIcon="alert"
          detail="Sai chiều / chưa rõ biển"
        />
      </div>

      <div className="lane-grid">
        <Panel className="lane-stage-panel">
          <div className="panel-head">
            <div>
              <h2>Khung hình AI nhận diện làn ({direction === "entry" ? "Làn vào" : "Làn ra"})</h2>
              <p className="muted-sm">{ocrEngine} · Không cần API key</p>
            </div>
            <Badge tone={cameraActive ? "green" : "blue"}>
              {cameraActive ? "Camera trực tiếp" : "Chế độ ảnh / Mô phỏng"}
            </Badge>
          </div>

          <div className="lane-viewport">
            <video
              ref={videoRef}
              muted
              playsInline
              className={cameraActive ? "lane-video active" : "lane-video"}
            />
            <canvas
              ref={canvasRef}
              width={640}
              height={360}
              className={cameraActive ? "lane-canvas hidden" : "lane-canvas"}
            />
            {vision?.vehicleBox && (
              <div
                className="lane-bbox"
                style={{
                  left: `${vision.vehicleBox.x * 100}%`,
                  top: `${vision.vehicleBox.y * 100}%`,
                  width: `${vision.vehicleBox.w * 100}%`,
                  height: `${vision.vehicleBox.h * 100}%`,
                }}
              >
                <span>
                  {vehicleKindLabel(vision.vehicleKind)} · {vision.confidence}%
                </span>
              </div>
            )}
            <div className={`barrier-arm${barrierOpen ? " is-open" : ""}`}>
              <span>{barrierOpen ? "BARRIER MỞ — MỜI XE QUA" : "BARRIER ĐÓNG"}</span>
            </div>
          </div>

          <div className="lane-controls">
            <Button
              secondary={cameraActive}
              onClick={cameraActive ? stopCamera : () => void startWebcam()}
            >
              {cameraActive ? "Tắt webcam" : "Bật webcam làn"}
            </Button>
            <Button
              secondary
              disabled={scanning}
              onClick={() => void runDetectionPipeline()}
            >
              {scanning ? "Đang nhận diện AI…" : "Chụp & đọc biển số AI"}
            </Button>
            <label className="button secondary lane-upload-btn">
              Tải ảnh xe
              <input
                type="file"
                accept="image/*"
                hidden
                onChange={(e) => handleUploadImage(e.target.files?.[0] ?? null)}
              />
            </label>
          </div>

          <div className="lane-quick-tests">
            <span className="muted-sm">Kiểm tra nhanh làn xe bằng AI cục bộ:</span>
            <div className="chip-row">
              <button
                type="button"
                className="quick-chip"
                onClick={() =>
                  simulateFromBooking(
                    sampleBookings.confirmedKind,
                    sampleBookings.confirmedPlate,
                  )
                }
              >
                Quét xe vé đặt trước ({sampleBookings.confirmedPlate})
              </button>
              <button
                type="button"
                className="quick-chip"
                onClick={() =>
                  simulateFromBooking(
                    sampleBookings.parkedKind,
                    sampleBookings.parkedPlate,
                  )
                }
              >
                Quét xe đang gửi ({sampleBookings.parkedPlate})
              </button>
              <button
                type="button"
                className="quick-chip"
                onClick={() => simulateFromBooking("car", "30G88668")}
              >
                Quét xe vãng lai (30G88668)
              </button>
            </div>
          </div>
        </Panel>

        <Panel className="lane-control-panel">
          <div className="panel-head">
            <div>
              <h2>Khớp vé & điều khiển Barrier</h2>
              <p className="muted-sm">Tự đối chiếu danh sách vé trực tiếp từ hệ thống</p>
            </div>
            <label className="toggle-inline">
              <input
                type="checkbox"
                checked={autoOpen}
                onChange={(e) => setAutoOpen(e.target.checked)}
              />
              <span>Tự mở khi khớp</span>
            </label>
          </div>

          <div className="plate-verify-box">
            <label htmlFor="lane-plate-input">Biển số nhận diện / nhập tay</label>
            <div className="plate-input-row">
              <input
                id="lane-plate-input"
                type="text"
                value={plateInput}
                onChange={(e) => setPlateInput(e.target.value.toUpperCase())}
                onKeyDown={(e) => {
                  if (e.key === "Enter") handleManualVerify();
                }}
                placeholder="VD: 43A12345 hoặc 59X212345"
                className="plate-text-input"
              />
              {plateInput && (
                <button
                  type="button"
                  className="icon-clear-btn"
                  aria-label="Xóa biển số"
                  onClick={() => {
                    setPlateInput("");
                    setMatchResult(null);
                  }}
                >
                  ×
                </button>
              )}
              <Button onClick={handleManualVerify}>Khớp vé</Button>
            </div>
            {plateInput && (
              <span className="muted-sm">
                Định dạng chuẩn:{" "}
                <strong>
                  {isValidPlate(plateInput)
                    ? formatPlateDisplay(plateInput)
                    : "Chưa đúng định dạng biển số VN"}
                </strong>
              </span>
            )}
          </div>

          {matchResult ? (
            <div
              className={`match-card ${
                matchResult.shouldOpenBarrier ? "is-ok" : "is-warn"
              }`}
              role="status"
            >
              <div className="match-card-top">
                <strong>{matchResult.headline}</strong>
                <Badge tone={matchResult.shouldOpenBarrier ? "green" : "amber"}>
                  {matchResult.shouldOpenBarrier ? "Cho phép mở" : "Giữ đóng"}
                </Badge>
              </div>
              <p>{matchResult.detail}</p>
              <div className="match-meta">
                <span>Loại xe: {vehicleKindLabel(matchResult.vehicleKind)}</span>
                <span>
                  Phí/đơn giá:{" "}
                  <strong>{money(matchResult.estimatedFee)}</strong>
                </span>
              </div>
            </div>
          ) : (
            <div className="info-note">
              Bấm <strong>Chụp & đọc biển số AI</strong> hoặc chọn xe kiểm thử để xem AI nhận diện và tự khớp vé.
            </div>
          )}

          {vision && (
            <div className="vision-telemetry">
              <div>
                <span>Độ sáng</span>
                <strong>{vision.brightness}/255</strong>
              </div>
              <div>
                <span>Độ nét</span>
                <strong>{vision.sharpness}%</strong>
              </div>
              <div>
                <span>Phát hiện xe</span>
                <strong>{vision.vehicleDetected ? "Có xe" : "Làn trống"}</strong>
              </div>
              <p className="muted-sm">{vision.qualityNote}</p>
            </div>
          )}

          <div className="barrier-actions">
            <Button
              secondary={barrierOpen}
              onClick={handleManualBarrierToggle}
            >
              {barrierOpen ? "Đóng barrier ngay" : "Mở barrier thủ công"}
            </Button>
            <Button
              secondary
              onClick={() => {
                setBarrierOpen(false);
                setMatchResult(null);
                setVision(null);
                setPlateInput("");
              }}
            >
              Đặt lại làn
            </Button>
          </div>
        </Panel>
      </div>

      <Panel className="table-panel">
        <div className="table-heading">
          <div>
            <h2>Nhật ký nhận diện & đóng/mở Barrier</h2>
            <p className="muted-sm">Lưu cục bộ trên máy trạm điều hành</p>
          </div>
          <div className="filters">
            <SearchField
              icon="IconSearch"
              value={logSearch}
              onChange={setLogSearch}
              placeholder="Tìm biển số, bãi, kết quả..."
            />
            <select
              aria-label="Lọc chiều làn"
              className="select"
              value={logFilter}
              onChange={(e) => setLogFilter(e.target.value as "all" | LaneDirection)}
            >
              <option value="all">Tất cả chiều</option>
              <option value="entry">Làn vào</option>
              <option value="exit">Làn ra</option>
            </select>
            {(logSearch || logFilter !== "all") && (
              <Button
                secondary
                onClick={() => {
                  setLogSearch("");
                  setLogFilter("all");
                }}
              >
                Xóa bộ lọc
              </Button>
            )}
            {events.length > 0 && (
              <Button
                secondary
                onClick={() => {
                  setEvents([]);
                  try {
                    localStorage.removeItem(LOG_STORAGE_KEY);
                  } catch {
                    /* ignore */
                  }
                }}
              >
                Xóa nhật ký
              </Button>
            )}
          </div>
        </div>

        {filteredEvents.length === 0 ? (
          <Empty
            message="Chưa có lượt nhận diện nào"
            hint="Bật camera hoặc chạy nhận diện mẫu để ghi nhận lượt đóng/mở barrier."
          />
        ) : (
          <div className="table-scroll">
            <table>
              <thead>
                <tr>
                  <th>Thời gian</th>
                  <th>Chiều</th>
                  <th>Biển số</th>
                  <th>Bãi đỗ</th>
                  <th>Kết quả đối chiếu</th>
                  <th>Barrier</th>
                </tr>
              </thead>
              <tbody>
                {filteredEvents.slice(0, 20).map((ev) => (
                  <tr key={ev.id}>
                    <td>{formatDateTime(ev.at)}</td>
                    <td>
                      <Badge tone={ev.direction === "entry" ? "blue" : "teal"}>
                        {ev.direction === "entry" ? "Làn vào" : "Làn ra"}
                      </Badge>
                    </td>
                    <td>
                      <strong>{ev.plate}</strong>
                    </td>
                    <td>{ev.lotName}</td>
                    <td>{ev.headline}</td>
                    <td>
                      <Badge
                        tone={
                          ev.barrierAction === "AUTO_OPEN"
                            ? "green"
                            : ev.barrierAction === "MANUAL_OPEN"
                              ? "blue"
                              : "amber"
                        }
                      >
                        {ev.barrierAction === "AUTO_OPEN"
                          ? "Tự mở"
                          : ev.barrierAction === "MANUAL_OPEN"
                            ? "Mở tay"
                            : "Giữ đóng"}
                      </Badge>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Panel>
    </div>
  );
}
