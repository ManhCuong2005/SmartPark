import { useMemo, useState } from "react";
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
  buildHandoverPrintHtml,
  buildShiftExportRows,
  computeShiftReconciliation,
  SHIFT_PRESETS,
  type ClosedShiftRecord,
  type ShiftPreset,
} from "../data/local-ai";
import { formatDateTime, localDate, money } from "../data/models";
import { exportCsv, useAdmin } from "../data/store";

const SHIFTS_STORAGE_KEY = "smartpark:cashier-shifts";

function loadClosedShifts(): ClosedShiftRecord[] {
  try {
    const raw = localStorage.getItem(SHIFTS_STORAGE_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? (parsed as ClosedShiftRecord[]) : [];
  } catch {
    return [];
  }
}

function parseVndInput(raw: string): number {
  const digits = raw.replace(/[^\d]/g, "");
  return digits ? Number(digits) : 0;
}

export function CashierReconciliationPage() {
  const { data, profile, notice } = useAdmin();
  const [date, setDate] = useState(() => localDate());
  const [shift, setShift] = useState<ShiftPreset>("all_day");
  const [lotId, setLotId] = useState("");
  const [cashierName, setCashierName] = useState(
    () => String(profile.full_name ?? profile.email ?? ""),
  );
  const [receiverName, setReceiverName] = useState("");
  const [openingFloatRaw, setOpeningFloatRaw] = useState("500000");
  const [actualCashRaw, setActualCashRaw] = useState("");
  const [note, setNote] = useState("");
  const [history, setHistory] = useState<ClosedShiftRecord[]>(loadClosedShifts);
  const [historySearch, setHistorySearch] = useState("");

  const summary = useMemo(
    () => computeShiftReconciliation(data.payments, data.lots, date || localDate(), shift, lotId),
    [data.payments, data.lots, date, shift, lotId],
  );

  const openingFloat = parseVndInput(openingFloatRaw);
  const expectedCashInDrawer = openingFloat + summary.cashTotal;
  const actualCashCounted =
    actualCashRaw.trim() === ""
      ? expectedCashInDrawer
      : parseVndInput(actualCashRaw);
  const variance = actualCashCounted - expectedCashInDrawer;

  function saveClosedShift() {
    if (!cashierName.trim()) {
      notice("Vui lòng nhập tên thu ngân giao ca trước khi chốt ca.");
      return;
    }
    const record: ClosedShiftRecord = {
      id: `CA-${Date.now().toString(36).toUpperCase()}`,
      closedAt: new Date().toISOString(),
      date: summary.date,
      shift: summary.shift,
      lotId: summary.lotId,
      lotName: summary.lotName,
      cashierName: cashierName.trim(),
      receiverName: receiverName.trim() || "Quản lý ca kế tiếp",
      openingFloat,
      expectedCashInDrawer,
      actualCashCounted,
      variance,
      cashTotal: summary.cashTotal,
      walletTotal: summary.walletTotal,
      qrTotal: summary.qrTotal,
      refundTotal: summary.refundTotal,
      netSystemTotal: summary.netSystemTotal,
      transactionCount: summary.transactions.length,
      note: note.trim(),
    };
    const next = [record, ...history].slice(0, 50);
    setHistory(next);
    try {
      localStorage.setItem(SHIFTS_STORAGE_KEY, JSON.stringify(next));
    } catch {
      /* ignore */
    }
    notice(`Đã chốt ${SHIFT_PRESETS[shift].label} (${record.id}) thành công.`);
  }

  function handleExportCsv() {
    const { headers, rows } = buildShiftExportRows(
      summary,
      cashierName.trim(),
      receiverName.trim(),
      openingFloat,
      actualCashCounted,
      note.trim(),
    );
    exportCsv(`doi-soat-ca-${summary.date}-${summary.shift}.csv`, headers, rows);
    notice("Đã xuất file Excel/CSV đối soát ca thu ngân.");
  }

  function printHandover(record?: ClosedShiftRecord) {
    const payload = record
      ? {
          date: record.date,
          shift: record.shift,
          lotName: record.lotName,
          cashierName: record.cashierName,
          receiverName: record.receiverName,
          openingFloat: record.openingFloat,
          actualCashCounted: record.actualCashCounted,
          cashTotal: record.cashTotal,
          walletTotal: record.walletTotal,
          qrTotal: record.qrTotal,
          refundTotal: record.refundTotal,
          netSystemTotal: record.netSystemTotal,
          transactionCount: record.transactionCount,
          note: record.note,
          printedAt: formatDateTime(new Date()),
        }
      : {
          date: summary.date,
          shift: summary.shift,
          lotName: summary.lotName,
          cashierName: cashierName.trim(),
          receiverName: receiverName.trim(),
          openingFloat,
          actualCashCounted,
          cashTotal: summary.cashTotal,
          walletTotal: summary.walletTotal,
          qrTotal: summary.qrTotal,
          refundTotal: summary.refundTotal,
          netSystemTotal: summary.netSystemTotal,
          transactionCount: summary.transactions.length,
          note: note.trim(),
          printedAt: formatDateTime(new Date()),
        };

    const html = buildHandoverPrintHtml(payload);
    const win = window.open("", "_blank", "width=820,height=900");
    if (!win) {
      notice("Trình duyệt đang chặn cửa sổ in. Hãy cho phép pop-up để in phiếu bàn giao.");
      return;
    }
    win.document.open();
    win.document.write(html);
    win.document.close();
    win.focus();
    setTimeout(() => win.print(), 180);
  }

  const filteredHistory = useMemo(() => {
    const q = historySearch.trim().toLocaleLowerCase("vi");
    if (!q) return history;
    return history.filter((item) =>
      `${item.id} ${item.date} ${item.lotName} ${item.cashierName} ${item.receiverName} ${item.note}`
        .toLocaleLowerCase("vi")
        .includes(q),
    );
  }, [history, historySearch]);

  const hasFilters = date !== localDate() || shift !== "all_day" || lotId !== "";

  return (
    <div className="page">
      <PageHeading
        title="Đối soát ca thu ngân"
        subtitle="Chốt tiền theo ca làm việc, kiểm đếm chênh lệch tiền mặt, xuất Excel/CSV và in phiếu bàn giao"
        action={
          <div className="row-actions">
            <Button secondary onClick={handleExportCsv}>
              Xuất Excel / CSV
            </Button>
            <Button secondary onClick={() => printHandover()}>
              In phiếu bàn giao
            </Button>
            <Button onClick={saveClosedShift}>Chốt ca & lưu biên bản</Button>
          </div>
        }
      />

      <Panel className="cashier-filter-bar">
        <div className="filters">
          <label className="date-filter">
            <span>Ngày</span>
            <input
              type="date"
              value={date}
              onChange={(e) => setDate(e.target.value || localDate())}
            />
          </label>
          <select
            aria-label="Chọn ca làm việc"
            className="select"
            value={shift}
            onChange={(e) => setShift(e.target.value as ShiftPreset)}
          >
            {(Object.keys(SHIFT_PRESETS) as ShiftPreset[]).map((key) => (
              <option key={key} value={key}>
                {SHIFT_PRESETS[key].label} ({SHIFT_PRESETS[key].rangeText})
              </option>
            ))}
          </select>
          <select
            aria-label="Lọc bãi đỗ đối soát"
            className="select"
            value={lotId}
            onChange={(e) => setLotId(e.target.value)}
          >
            <option value="">Tất cả bãi đỗ</option>
            {data.lots.map((l) => (
              <option key={l.id} value={l.id}>
                {l.name}
              </option>
            ))}
          </select>
          {hasFilters && (
            <Button
              secondary
              onClick={() => {
                setDate(localDate());
                setShift("all_day");
                setLotId("");
              }}
            >
              Xóa bộ lọc
            </Button>
          )}
        </div>
      </Panel>

      <div className="metrics four">
        <Metric
          label="Doanh thu thuần ca"
          value={money(summary.netSystemTotal)}
          tone="blue"
          uiIcon="wallet"
          detail={`${summary.transactions.length} giao dịch · Ô tô ${summary.carCount} / Xe máy ${summary.motorcycleCount}`}
        />
        <Metric
          label="Thu tiền mặt"
          value={money(summary.cashTotal)}
          tone="green"
          uiIcon="receipt"
          detail={`Định mức két: ${money(expectedCashInDrawer)}`}
        />
        <Metric
          label="Ví & QR / VietQR"
          value={money(summary.walletTotal + summary.qrTotal)}
          tone="blue"
          uiIcon="trend-up"
          detail={`Ví: ${money(summary.walletTotal)} · QR: ${money(summary.qrTotal)}`}
        />
        <Metric
          label="Chênh lệch tiền mặt"
          value={
            variance === 0
              ? "Khớp 0đ"
              : variance > 0
                ? `+${money(variance)}`
                : money(variance)
          }
          tone={variance === 0 ? "green" : "amber"}
          uiIcon="alert"
          detail={
            variance === 0
              ? "Tiền thực tế khớp sổ hệ thống"
              : variance > 0
                ? "Dư tiền mặt so với định mức"
                : "Thiếu tiền mặt cần giải trình"
          }
        />
      </div>

      <div className="cashier-grid">
        <Panel className="cashier-form-panel">
          <h2>Kiểm đếm & thông tin bàn giao ca</h2>
          <div className="cashier-form-grid">
            <label>
              Thu ngân giao ca
              <input
                type="text"
                value={cashierName}
                onChange={(e) => setCashierName(e.target.value)}
                placeholder="Họ tên người giao ca"
              />
            </label>
            <label>
              Người nhận bàn giao
              <input
                type="text"
                value={receiverName}
                onChange={(e) => setReceiverName(e.target.value)}
                placeholder="Họ tên người nhận ca"
              />
            </label>
            <label>
              Quỹ tiền mặt đầu ca (VND)
              <input
                type="text"
                inputMode="numeric"
                value={openingFloatRaw}
                onChange={(e) => setOpeningFloatRaw(e.target.value)}
                placeholder="500000"
              />
            </label>
            <label>
              Tiền mặt kiểm đếm thực tế (VND)
              <input
                type="text"
                inputMode="numeric"
                value={actualCashRaw}
                onChange={(e) => setActualCashRaw(e.target.value)}
                placeholder={String(expectedCashInDrawer)}
              />
            </label>
          </div>
          <label className="cashier-note-field">
            Ghi chú bàn giao / giải trình chênh lệch
            <textarea
              rows={3}
              value={note}
              onChange={(e) => setNote(e.target.value)}
              placeholder="Ghi nhận tình trạng két tiền, thẻ/barrier hoặc khoản chênh lệch nếu có..."
            />
          </label>
          <div className="cashier-summary-strip">
            <div>
              <span>Hoàn tiền trong ca:</span>
              <strong>-{money(summary.refundTotal)}</strong>
            </div>
            <div>
              <span>Tiền mặt định mức:</span>
              <strong>{money(expectedCashInDrawer)}</strong>
            </div>
            <div>
              <span>Thực đếm:</span>
              <strong>{money(actualCashCounted)}</strong>
            </div>
          </div>
        </Panel>

        <Panel className="table-panel">
          <div className="table-heading">
            <div>
              <h2>Giao dịch trong ca ({summary.transactions.length})</h2>
              <p className="muted-sm">
                {SHIFT_PRESETS[summary.shift].label} · {summary.lotName}
              </p>
            </div>
          </div>
          {summary.transactions.length === 0 ? (
            <Empty
              message="Không có giao dịch trong ca này"
              hint="Thử đổi ngày, chọn 'Cả ngày' hoặc chọn tất cả bãi để xem giao dịch."
            />
          ) : (
            <div className="table-scroll">
              <table>
                <thead>
                  <tr>
                    <th>Giờ</th>
                    <th>Biển số</th>
                    <th>Phương thức</th>
                    <th>Số tiền</th>
                  </tr>
                </thead>
                <tbody>
                  {summary.transactions.slice(0, 12).map((p) => (
                    <tr key={p.id}>
                      <td>{formatDateTime(p.paidAt)}</td>
                      <td>
                        <strong>{p.plate || "—"}</strong>
                      </td>
                      <td>
                        <Badge
                          tone={
                            p.method === "wallet_refund"
                              ? "amber"
                              : p.method === "wallet"
                                ? "blue"
                                : p.method === "qr"
                                  ? "teal"
                                  : "green"
                          }
                        >
                          {p.method === "wallet"
                            ? "Ví"
                            : p.method === "qr"
                              ? "QR/VietQR"
                              : p.method === "wallet_refund"
                                ? "Hoàn tiền"
                                : "Tiền mặt"}
                        </Badge>
                      </td>
                      <td>
                        <strong>{money(p.amount)}</strong>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </Panel>
      </div>

      <Panel className="table-panel">
        <div className="table-heading">
          <div>
            <h2>Biên bản chốt ca đã lưu ({history.length})</h2>
            <p className="muted-sm">Lưu cục bộ trên trình duyệt, sẵn sàng in lại bất cứ lúc nào</p>
          </div>
          <div className="filters">
            <SearchField
              icon="IconSearch"
              value={historySearch}
              onChange={setHistorySearch}
              placeholder="Tìm mã ca, thu ngân, bãi..."
            />
            {historySearch && (
              <Button secondary onClick={() => setHistorySearch("")}>
                Xóa bộ lọc
              </Button>
            )}
          </div>
        </div>
        {filteredHistory.length === 0 ? (
          <Empty
            message="Chưa có biên bản chốt ca"
            hint="Bấm 'Chốt ca & lưu biên bản' sau khi kiểm đếm để lưu lịch sử bàn giao."
          />
        ) : (
          <div className="table-scroll">
            <table>
              <thead>
                <tr>
                  <th>Mã ca</th>
                  <th>Thời điểm chốt</th>
                  <th>Ca / Bãi</th>
                  <th>Thu ngân</th>
                  <th>Doanh thu thuần</th>
                  <th>Chênh lệch</th>
                  <th>Thao tác</th>
                </tr>
              </thead>
              <tbody>
                {filteredHistory.map((item) => (
                  <tr key={item.id}>
                    <td>
                      <strong>{item.id}</strong>
                    </td>
                    <td>{formatDateTime(item.closedAt)}</td>
                    <td>
                      {SHIFT_PRESETS[item.shift].label} · {item.lotName}
                    </td>
                    <td>
                      {item.cashierName} → {item.receiverName}
                    </td>
                    <td>{money(item.netSystemTotal)}</td>
                    <td>
                      <Badge tone={item.variance === 0 ? "green" : "amber"}>
                        {item.variance === 0
                          ? "Khớp sổ"
                          : item.variance > 0
                            ? `+${money(item.variance)}`
                            : money(item.variance)}
                      </Badge>
                    </td>
                    <td>
                      <button
                        type="button"
                        className="table-link"
                        onClick={() => printHandover(item)}
                      >
                        In phiếu
                      </button>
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
