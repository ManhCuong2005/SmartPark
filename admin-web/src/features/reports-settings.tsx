import { useMemo, useState } from "react";
import {
  Panel,
  PageHeading,
  Metric,
  Button,
  Empty,
  Dialog,
  Badge,
} from "../components/ui";
import { LiveBars } from "../components/live-charts";
import { useAdmin, exportCsv } from "../data/store";
import { localDate, money, shifts } from "../data/models";
import type { Pricing } from "../data/models";

const SHIFT_DEFS = [
  { key: "morning", label: shifts.morning, window: "06:00 – 13:59" },
  { key: "afternoon", label: shifts.afternoon, window: "14:00 – 21:59" },
  { key: "night", label: shifts.night, window: "22:00 – 05:59" },
] as const;

function classifyShift(paidAt: string): "morning" | "afternoon" | "night" {
  const hour = new Date(paidAt).getHours();
  if (hour >= 6 && hour < 14) return "morning";
  if (hour >= 14 && hour < 22) return "afternoon";
  return "night";
}

export function ReportsPage() {
  const { data } = useAdmin(),
    [month, setMonth] = useState(() => localDate().slice(0, 7)),
    [shiftDate, setShiftDate] = useState(() => localDate()),
    [shiftLotId, setShiftLotId] = useState(""),
    [handoverOpen, setHandoverOpen] = useState(false);

  const { paid, revenue, dailyPoints, ranking, shiftSummary } = useMemo(() => {
    const lotIdByBookingId = new Map<string, string>();
    for (const b of data.bookings) lotIdByBookingId.set(b.id, b.lotId);

    const daysInMonth = new Date(
      Number(month.slice(0, 4)),
      Number(month.slice(5, 7)),
      0,
    ).getDate();
    const dailyTotals = new Array<number>(daysInMonth).fill(0);
    const revenueByLot = new Map<string, number>();
    const monthPaid = [];
    let totalRevenue = 0;

    const shiftTotals = {
      morning: { count: 0, revenue: 0 },
      afternoon: { count: 0, revenue: 0 },
      night: { count: 0, revenue: 0 },
    };

    for (const p of data.payments) {
      const paidDate = localDate(p.paidAt);
      const lotId = lotIdByBookingId.get(p.bookingId);
      if (paidDate === shiftDate && (!shiftLotId || lotId === shiftLotId)) {
        const sKey = classifyShift(p.paidAt);
        shiftTotals[sKey].count += 1;
        shiftTotals[sKey].revenue += p.amount;
      }
      if (!paidDate.startsWith(month)) continue;
      monthPaid.push(p);
      totalRevenue += p.amount;
      const dayIdx = Number(paidDate.slice(8, 10)) - 1;
      if (dayIdx >= 0 && dayIdx < daysInMonth) {
        dailyTotals[dayIdx] += p.amount;
      }
      if (lotId) {
        revenueByLot.set(lotId, (revenueByLot.get(lotId) ?? 0) + p.amount);
      }
    }

    const points = dailyTotals.map((value, i) => ({
      label: String(i + 1),
      value,
    }));
    const lotRanking = data.lots
      .map((l) => ({
        id: l.id,
        label: l.name,
        value: revenueByLot.get(l.id) ?? 0,
      }))
      .sort((a, b) => b.value - a.value);

    const shiftRows = SHIFT_DEFS.map((def) => {
      const assignedStaff = data.staff
        .filter(
          (s) =>
            s.active &&
            s.shift === def.key &&
            (!shiftLotId || s.lotId === shiftLotId),
        )
        .map((s) => s.name);
      const stat = shiftTotals[def.key];
      return {
        ...def,
        staffNames: assignedStaff,
        transactions: stat.count,
        revenue: stat.revenue,
        average: stat.count ? Math.round(stat.revenue / stat.count) : 0,
      };
    });
    const shiftDayTransactions = shiftRows.reduce(
      (sum, r) => sum + r.transactions,
      0,
    );
    const shiftDayRevenue = shiftRows.reduce((sum, r) => sum + r.revenue, 0);

    return {
      paid: monthPaid,
      revenue: totalRevenue,
      dailyPoints: points,
      ranking: lotRanking,
      shiftSummary: {
        rows: shiftRows,
        totalTransactions: shiftDayTransactions,
        totalRevenue: shiftDayRevenue,
      },
    };
  }, [data.bookings, data.lots, data.payments, data.staff, month, shiftDate, shiftLotId]);

  return (
    <>
      <PageHeading
        title="Báo cáo & doanh thu"
        subtitle="Chỉ tổng hợp các khoản tiền mặt đã được máy chủ ghi nhận."
        action={
          <Button
            secondary
            onClick={() =>
              exportCsv(
                "smartpark-doanh-thu.csv",
                ["Mã giao dịch", "Mã vé", "Ngày thu", "Số tiền"],
                paid.map((p) => [p.id, p.bookingId, p.paidAt, p.amount]),
              )
            }
          >
            Xuất báo cáo
          </Button>
        }
      />
      <label>
        Tháng báo cáo{" "}
        <input
          aria-label="Tháng báo cáo"
          type="month"
          value={month}
          onChange={(e) => setMonth(e.target.value)}
        />
      </label>
      <div className="metrics three">
        <Metric
          label="Doanh thu tháng"
          value={money(revenue)}
          detail={month}
          icon="IconChart1"
          tone="green"
        />
        <Metric
          label="Lượt đã thanh toán"
          value={paid.length}
          detail="Mỗi vé tối đa một khoản thu"
          icon="IconTicket1"
        />
        <Metric
          label="Trung bình / lượt"
          value={money(paid.length ? Math.round(revenue / paid.length) : 0)}
          detail="Thanh toán tiền mặt tại bãi"
          icon="IconCredit"
        />
      </div>
      <div className="report-charts">
        <Panel className="revenue-panel">
          <h2>Doanh thu theo ngày</h2>
          <LiveBars points={dailyPoints} />
        </Panel>
        <Panel className="payment-panel">
          <h2>Phương thức thanh toán</h2>
          <p>
            Tiền mặt: {paid.length} giao dịch · {money(revenue)}
          </p>
        </Panel>
      </div>
      <Panel className="reconciliation-panel">
        <div className="panel-heading">
          <div>
            <h2>Đối soát ca thu ngân</h2>
            <p>
              Tổng hợp tiền mặt bàn giao theo ca Sáng / Chiều / Đêm từ các giao
              dịch đã xác nhận.
            </p>
          </div>
          <div className="reconciliation-actions">
            <Button
              type="button"
              secondary
              onClick={() =>
                exportCsv(
                  `smartpark-doi-soat-ca-${shiftDate}.csv`,
                  [
                    "Ngày",
                    "Bãi đỗ",
                    "Ca làm việc",
                    "Khung giờ",
                    "Nhân viên phân ca",
                    "Số lượt thu",
                    "Tiền mặt bàn giao (VND)",
                  ],
                  shiftSummary.rows.map((r) => [
                    shiftDate,
                    shiftLotId ? data.lotNames[shiftLotId] ?? "" : "Tất cả bãi",
                    r.label,
                    r.window,
                    r.staffNames.join(", ") || "Chưa phân công",
                    r.transactions,
                    r.revenue,
                  ]),
                )
              }
            >
              Xuất CSV đối soát ca
            </Button>
            <Button type="button" onClick={() => setHandoverOpen(true)}>
              In phiếu bàn giao
            </Button>
          </div>
        </div>
        <div className="reconciliation-filters">
          <label>
            Ngày đối soát
            <input
              aria-label="Ngày đối soát ca"
              type="date"
              value={shiftDate}
              onChange={(e) => setShiftDate(e.target.value)}
            />
          </label>
          <label>
            Bãi đỗ
            <select
              aria-label="Bãi đỗ đối soát ca"
              value={shiftLotId}
              onChange={(e) => setShiftLotId(e.target.value)}
            >
              <option value="">Tất cả bãi</option>
              {data.lots.map((l) => (
                <option key={l.id} value={l.id}>
                  {l.name}
                </option>
              ))}
            </select>
          </label>
        </div>
        <div className="table-scroll">
          <table>
            <thead>
              <tr>
                <th>CA LÀM VIỆC</th>
                <th>KHUNG GIỜ</th>
                <th>NHÂN VIÊN PHÂN CA</th>
                <th>SỐ LƯỢT THU</th>
                <th>TIỀN MẶT BÀN GIAO</th>
                <th>TRUNG BÌNH / LƯỢT</th>
              </tr>
            </thead>
            <tbody>
              {shiftSummary.rows.map((row) => (
                <tr key={row.key}>
                  <td>
                    <strong>{row.label}</strong>
                  </td>
                  <td>{row.window}</td>
                  <td>
                    {row.staffNames.length ? (
                      row.staffNames.join(", ")
                    ) : (
                      <Badge tone="gray">Chưa phân công</Badge>
                    )}
                  </td>
                  <td>{row.transactions}</td>
                  <td>
                    <strong>{money(row.revenue)}</strong>
                  </td>
                  <td>{money(row.average)}</td>
                </tr>
              ))}
              <tr className="reconciliation-total-row">
                <td colSpan={3}>
                  <strong>Tổng cộng ngày {shiftDate}</strong>
                </td>
                <td>
                  <strong>{shiftSummary.totalTransactions}</strong>
                </td>
                <td>
                  <strong>{money(shiftSummary.totalRevenue)}</strong>
                </td>
                <td>
                  <strong>
                    {money(
                      shiftSummary.totalTransactions
                        ? Math.round(
                            shiftSummary.totalRevenue /
                              shiftSummary.totalTransactions,
                          )
                        : 0,
                    )}
                  </strong>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </Panel>
      <Panel>
        <h2>Doanh thu theo bãi</h2>
        {ranking.length ? (
          ranking.map((l, i) => (
            <div className="rank-card" key={l.id}>
              <b>{i + 1}</b>
              <strong>{l.label}</strong>
              <span>{money(l.value)}</span>
            </div>
          ))
        ) : (
          <Empty message="Chưa có bãi đỗ." />
        )}
      </Panel>
      {handoverOpen && (
        <Dialog
          title={`Phiếu bàn giao ca · ${shiftDate}`}
          onClose={() => setHandoverOpen(false)}
          footer={
            <>
              <Button secondary onClick={() => setHandoverOpen(false)}>
                Đóng
              </Button>
              <Button onClick={() => window.print()}>In phiếu</Button>
            </>
          }
        >
          <p>
            <strong>Phạm vi:</strong>{" "}
            {shiftLotId ? data.lotNames[shiftLotId] : "Tất cả bãi thuộc quyền quản lý"}
          </p>
          <ul className="handover-list">
            {shiftSummary.rows.map((r) => (
              <li key={r.key}>
                <strong>
                  {r.label} ({r.window}):
                </strong>{" "}
                {r.transactions} lượt · <b>{money(r.revenue)}</b> (NV:{" "}
                {r.staffNames.join(", ") || "Chưa phân công"})
              </li>
            ))}
          </ul>
          <p>
            <strong>Tổng tiền mặt bàn giao trong ngày:</strong>{" "}
            {money(shiftSummary.totalRevenue)} ({shiftSummary.totalTransactions}{" "}
            giao dịch)
          </p>
          <div className="handover-signatures">
            <div>
              <strong>Nhân viên giao ca</strong>
              <small>(Ký, ghi rõ họ tên)</small>
            </div>
            <div>
              <strong>Chủ bãi / Quản lý xác nhận</strong>
              <small>(Ký, ghi rõ họ tên)</small>
            </div>
          </div>
        </Dialog>
      )}
    </>
  );
}
export function SettingsPage() {
  const { data } = useAdmin(),
    [selected, setSelected] = useState("");
  const id = data.lots.some((l) => l.id === selected)
    ? selected
    : data.lots[0]?.id;
  if (!id)
    return (
      <>
        <PageHeading
          title="Cài đặt & giá vé"
          subtitle="Tạo bãi đỗ trước khi cấu hình giá."
        />
        <Empty message="Chưa có bãi đỗ." />
      </>
    );
  return (
    <>
      <PageHeading
        title="Cài đặt & giá vé"
        subtitle="Giá mới áp dụng cho vé tạo sau khi lưu; vé hiện có giữ bảng giá đã chốt."
      />
      <select
        aria-label="Bãi đỗ áp dụng giá vé"
        value={id}
        onChange={(e) => setSelected(e.target.value)}
      >
        {data.lots.map((l) => (
          <option value={l.id} key={l.id}>
            {l.name}
          </option>
        ))}
      </select>
      <PricingEditor
        key={id + ":" + data.pricing[id].version}
        id={id}
        initial={data.pricing[id]}
      />
    </>
  );
}
function PricingEditor({ id, initial }: { id: string; initial: Pricing }) {
  const { command, notice } = useAdmin(),
    [draft, setDraft] = useState(initial),
    [busy, setBusy] = useState(false);
  const fields = [
    ["car", "Phí ô tô / giờ"],
    ["motorcycle", "Phí xe máy / giờ"],
    ["freeMinutes", "Số phút miễn phí"],
  ] as const;
  return (
    <form
      className="settings-grid"
      onSubmit={async (e) => {
        e.preventDefault();
        setBusy(true);
        const ok = await command("set_pricing", {
          p_lot_id: id,
          p_car: draft.car,
          p_motorcycle: draft.motorcycle,
          p_free_minutes: draft.freeMinutes,
          p_expected_version: initial.version,
        });
        setBusy(false);
        if (ok) notice("Đã lưu bảng giá trên Supabase.");
      }}
    >
      <Panel className="pricing-panel">
        <h2>Cấu hình giá vé</h2>
        <div className="price-fields">
          {fields.map(([key, label]) => (
            <label key={key}>
              {label}
              <input
                aria-label={label}
                type="number"
                required
                min={0}
                max={key === "freeMinutes" ? 120 : 10000000}
                step={1}
                value={draft[key]}
                onChange={(e) =>
                  setDraft({ ...draft, [key]: Number(e.target.value) })
                }
              />
            </label>
          ))}
        </div>
        <p>
          Trong thời gian miễn phí: 0đ. Sau đó tính tròn lên mỗi giờ từ lúc
          check-in, không trừ phút miễn phí khỏi thời gian tính tiền.
        </p>
        <Button disabled={busy}>Lưu thay đổi</Button>
      </Panel>
      <Panel className="rules-panel">
        <h2>Quy tắc vận hành</h2>
        <p>
          Đặt trước cần máy chủ xác nhận. Vé QR được kiểm tra khi xe vào/ra.
          Thanh toán tiền mặt khi check-out.
        </p>
        <p>
          Đơn vị giá là VND. Phiên bản dữ liệu bảo vệ thay đổi đồng thời từ
          nhiều thiết bị.
        </p>
        <h2>Phân quyền và sao lưu</h2>
        <p>
          Nhân viên được cấp quyền theo bãi. Quản lý sao lưu và khôi phục tại
          Supabase Dashboard theo gói dịch vụ của project.
        </p>
      </Panel>
    </form>
  );
}
