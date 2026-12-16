import { useDeferredValue, useEffect, useMemo, useState } from "react";
import { useSearchParams } from "react-router-dom";
import {
  Panel,
  PageHeading,
  Badge,
  Button,
  Dialog,
  Empty,
  Pagination,
  SearchField,
} from "../components/ui";
import { useAdmin, exportCsv } from "../data/store";
import { money, shifts } from "../data/models";
import type { Booking, Staff } from "../data/models";

const PAGE_SIZE = 20;

export function BookingsPage() {
  const { data, command, notice } = useAdmin(),
    [params] = useSearchParams(),
    [query, setQuery] = useState(params.get("q") ?? ""),
    deferredQuery = useDeferredValue(query),
    [status, setStatus] = useState(""),
    [date, setDate] = useState(""),
    [page, setPage] = useState(1),
    [vehiclePage, setVehiclePage] = useState(1),
    [detail, setDetail] = useState<Booking | null>(null),
    [busy, setBusy] = useState(false);

  useEffect(() => {
    const q = params.get("q");
    if (q !== null) setQuery(q);
  }, [params]);

  const rows = useMemo(() => {
    const q = deferredQuery.toLowerCase();
    return data.bookings.filter(
      (b) =>
        (!q ||
          (b.id + " " + b.customer + " " + b.plate)
            .toLowerCase()
            .includes(q)) &&
        (!status || b.status === status) &&
        (!date || b.date === date),
    );
  }, [data.bookings, deferredQuery, status, date]);

  const safePage = Math.min(page, Math.max(1, Math.ceil(rows.length / PAGE_SIZE)));
  const visibleRows = useMemo(
    () => rows.slice((safePage - 1) * PAGE_SIZE, safePage * PAGE_SIZE),
    [rows, safePage],
  );
  const safeVehiclePage = Math.min(
    vehiclePage,
    Math.max(1, Math.ceil(data.vehicles.length / PAGE_SIZE)),
  );
  const visibleVehicles = useMemo(
    () =>
      data.vehicles.slice(
        (safeVehiclePage - 1) * PAGE_SIZE,
        safeVehiclePage * PAGE_SIZE,
      ),
    [data.vehicles, safeVehiclePage],
  );
  return (
    <>
      <PageHeading
        title="Quản lý đặt chỗ"
        subtitle="Vé khách hàng, phương tiện và trạng thái từ máy chủ."
        action={
          <Button
            secondary
            onClick={() =>
              exportCsv(
                "smartpark-dat-cho.csv",
                [
                  "Mã vé",
                  "Khách",
                  "Biển số",
                  "Bãi",
                  "Ngày",
                  "Trạng thái",
                  "Đã thu",
                ],
                rows.map((b) => [
                  b.id,
                  b.customer,
                  b.plate,
                  data.lotNames[b.lotId] ?? "",
                  b.date,
                  b.status,
                  b.amount,
                ]),
              )
            }
          >
            Xuất CSV
          </Button>
        }
      />
      <Panel>
        <div className="live-filters">
          <SearchField
            value={query}
            onChange={(v) => {
              setQuery(v);
              setPage(1);
            }}
            placeholder="Tìm mã vé, khách hoặc biển số"
          />
          <select
            aria-label="Trạng thái vé"
            value={status}
            onChange={(e) => {
              setStatus(e.target.value);
              setPage(1);
            }}
          >
            <option value="">Tất cả trạng thái</option>
            {["Đã xác nhận", "Đang sử dụng", "Hoàn thành", "Đã hủy"].map(
              (s) => (
                <option key={s}>{s}</option>
              ),
            )}
          </select>
          <input
            type="date"
            aria-label="Ngày đặt chỗ"
            value={date}
            onChange={(e) => {
              setDate(e.target.value);
              setPage(1);
            }}
          />
          {(query || status || date) && (
            <Button
              type="button"
              secondary
              onClick={() => {
                setQuery("");
                setStatus("");
                setDate("");
                setPage(1);
              }}
            >
              Xóa bộ lọc
            </Button>
          )}
        </div>
        <div className="table-scroll">
          <table>
            <thead>
              <tr>
                <th>MÃ VÉ</th>
                <th>KHÁCH HÀNG</th>
                <th>BIỂN SỐ</th>
                <th>BÃI ĐỖ</th>
                <th>THỜI GIAN</th>
                <th>TRẠNG THÁI</th>
                <th>ĐÃ THU</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {visibleRows.map((b) => (
                <tr key={b.id}>
                  <td>{b.id.slice(0, 8)}</td>
                  <td>{b.customer}</td>
                  <td>{b.plate}</td>
                  <td>{data.lotNames[b.lotId]}</td>
                  <td>
                    {b.date}
                    <br />
                    {b.start}–{b.end}
                  </td>
                  <td>
                    <Badge>{b.status}</Badge>
                  </td>
                  <td>{money(b.amount)}</td>
                  <td>
                    <Button secondary onClick={() => setDetail(b)}>
                      Chi tiết
                    </Button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          {!rows.length && <Empty message="Chưa có đặt chỗ phù hợp." />}
        </div>
        {rows.length > PAGE_SIZE && (
          <Pagination
            page={safePage}
            count={rows.length}
            pageSize={PAGE_SIZE}
            onChange={setPage}
            noun="vé"
          />
        )}
      </Panel>
      <Panel>
        <h2>Phương tiện đã sử dụng bãi</h2>
        <div className="table-scroll">
          <table>
            <thead>
              <tr>
                <th>TÊN PHƯƠNG TIỆN</th>
                <th>BIỂN SỐ</th>
                <th>LOẠI</th>
              </tr>
            </thead>
            <tbody>
              {visibleVehicles.map((v) => (
                <tr key={String(v.id)}>
                  <td>{String(v.label)}</td>
                  <td>{String(v.plate)}</td>
                  <td>{v.kind === "car" ? "Ô tô" : "Xe máy"}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        {data.vehicles.length > PAGE_SIZE && (
          <Pagination
            page={safeVehiclePage}
            count={data.vehicles.length}
            pageSize={PAGE_SIZE}
            onChange={setVehiclePage}
            noun="phương tiện"
          />
        )}
        <p>
          Khách quản lý biển số trong ứng dụng. Nhân viên kiểm tra biển số thực
          tế khi xe vào/ra.
        </p>
      </Panel>
      {detail && (
        <Dialog
          title="Chi tiết vé"
          onClose={() => setDetail(null)}
          footer={
            <>
              <Button secondary onClick={() => setDetail(null)}>
                Đóng
              </Button>
              {detail.status === "Đã xác nhận" && (
                <Button
                  disabled={busy}
                  onClick={async () => {
                    if (!window.confirm("Hủy đặt chỗ này?")) return;
                    setBusy(true);
                    const ok = await command("apply_operation", {
                      p_operation_id: crypto.randomUUID(),
                      p_kind: "booking.cancel",
                      p_payload: {
                        booking_id: detail.id,
                        expected_version: detail.version,
                      },
                    });
                    setBusy(false);
                    if (ok) {
                      notice("Máy chủ đã hủy vé.");
                      setDetail(null);
                    }
                  }}
                >
                  Hủy đặt chỗ
                </Button>
              )}
            </>
          }
        >
          <dl className="details">
            <dt>Mã vé</dt>
            <dd>{detail.id}</dd>
            <dt>Khách hàng</dt>
            <dd>{detail.customer}</dd>
            <dt>Biển số</dt>
            <dd>{detail.plate}</dd>
            <dt>Trạng thái</dt>
            <dd>{detail.status}</dd>
            <dt>Đã thu</dt>
            <dd>{money(detail.amount)}</dd>
          </dl>
        </Dialog>
      )}
    </>
  );
}
export function StaffPage() {
  const { data } = useAdmin(),
    [params] = useSearchParams(),
    [query, setQuery] = useState(params.get("q") ?? ""),
    deferredQuery = useDeferredValue(query),
    [page, setPage] = useState(1),
    [editor, setEditor] = useState<Staff | null | undefined>();
  useEffect(() => {
    const q = params.get("q");
    if (q !== null) setQuery(q);
  }, [params]);
  const rows = useMemo(() => {
    const q = deferredQuery.toLowerCase();
    if (!q) return data.staff;
    return data.staff.filter((s) =>
      (s.name + " " + s.email).toLowerCase().includes(q),
    );
  }, [data.staff, deferredQuery]);
  const safePage = Math.min(page, Math.max(1, Math.ceil(rows.length / PAGE_SIZE)));
  const visibleRows = useMemo(
    () => rows.slice((safePage - 1) * PAGE_SIZE, safePage * PAGE_SIZE),
    [rows, safePage],
  );
  return (
    <>
      <PageHeading
        title="Quản lý nhân viên"
        subtitle="Cấp quyền theo bãi. Nhân viên phải đăng ký tài khoản trước."
        action={
          <Button disabled={!data.lots.length} onClick={() => setEditor(null)}>
            + Phân công nhân viên
          </Button>
        }
      />
      <Panel>
        <SearchField
          value={query}
          onChange={setQuery}
          placeholder="Tìm nhân viên"
        />
        <div className="table-scroll">
          <table>
            <thead>
              <tr>
                <th>NHÂN VIÊN</th>
                <th>EMAIL</th>
                <th>BÃI ĐỖ</th>
                <th>CA</th>
                <th>QUYỀN TRUY CẬP</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {visibleRows.map((s) => (
                <tr key={s.id}>
                  <td>{s.name}</td>
                  <td>{s.email}</td>
                  <td>{data.lotNames[s.lotId]}</td>
                  <td>{shifts[s.shift]}</td>
                  <td>
                    <Badge>{s.active ? "Hoạt động" : "Tạm ngưng"}</Badge>
                  </td>
                  <td>
                    <Button secondary onClick={() => setEditor(s)}>
                      Phân công
                    </Button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          {!rows.length && <Empty message="Chưa có nhân viên phù hợp." />}
        </div>
        {rows.length > PAGE_SIZE && (
          <Pagination
            page={safePage}
            count={rows.length}
            pageSize={PAGE_SIZE}
            onChange={setPage}
            noun="nhân viên"
          />
        )}
      </Panel>
      {editor !== undefined && (
        <StaffEditor staff={editor} onClose={() => setEditor(undefined)} />
      )}
    </>
  );
}
function StaffEditor({
  staff,
  onClose,
}: {
  staff: Staff | null;
  onClose: () => void;
}) {
  const { data, command, notice } = useAdmin(),
    [email, setEmail] = useState(staff?.email ?? ""),
    [lot, setLot] = useState(staff?.lotId ?? data.lots[0]?.id ?? ""),
    [shift, setShift] = useState(staff?.shift ?? "morning"),
    [active, setActive] = useState(staff?.active ?? true),
    [busy, setBusy] = useState(false);
  return (
    <Dialog
      title="Phân công nhân viên"
      onClose={onClose}
      footer={
        <>
          <Button secondary onClick={onClose}>
            Hủy
          </Button>
          <Button disabled={busy || !lot} form="staff-editor">
            Lưu phân công
          </Button>
        </>
      }
    >
      <form
        id="staff-editor"
        className="live-form"
        onSubmit={async (e) => {
          e.preventDefault();
          setBusy(true);
          const ok = await command("manage_staff", {
            p_lot_id: lot,
            p_email: email.trim(),
            p_shift: shift,
            p_active: active,
          });
          setBusy(false);
          if (ok) {
            notice("Đã cập nhật quyền nhân viên trên máy chủ.");
            onClose();
          }
        }}
      >
        <label>
          Email đã đăng ký
          <input
            aria-label="Email nhân viên"
            type="email"
            value={email}
            onChange={(e) => setEmail(e.target.value)}
            required
            readOnly={!!staff}
          />
        </label>
        <label>
          Bãi đỗ
          <select
            aria-label="Bãi phân công"
            value={lot}
            onChange={(e) => setLot(e.target.value)}
            disabled={!!staff}
          >
            {data.lots.map((l) => (
              <option value={l.id} key={l.id}>
                {l.name}
              </option>
            ))}
          </select>
        </label>
        <label>
          Ca làm việc
          <select
            value={shift}
            onChange={(e) => setShift(e.target.value as Staff["shift"])}
          >
            {Object.entries(shifts).map(([key, label]) => (
              <option value={key} key={key}>
                {label}
              </option>
            ))}
          </select>
        </label>
        <label>
          <input
            type="checkbox"
            checked={active}
            onChange={(e) => setActive(e.target.checked)}
          />{" "}
          Cấp quyền truy cập bãi
        </label>
        <p>
          Tên và email lấy từ tài khoản thật. Thu hồi quyền tại đây sẽ ngăn các
          thao tác tiếp theo trên máy chủ, kể cả thao tác offline gửi lên sau
          đó.
        </p>
      </form>
    </Dialog>
  );
}
