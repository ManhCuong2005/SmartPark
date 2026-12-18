import { useMemo, useRef, useState } from "react";
import { useSearchParams } from "react-router-dom";
import { useAdmin } from "../data/store";
import { formatDateTime } from "../data/models";
import type { Row } from "../data/models";
import { Badge, Button, Empty, Panel, SearchField } from "../components/ui";

const labels: Record<string, string> = {
  open: "Mới gửi",
  move_requested: "Đã yêu cầu di chuyển",
  assigned: "Đã tiếp nhận",
  in_progress: "Đang xử lý",
  resolved: "Đã giải quyết",
  rejected: "Đã từ chối",
};

export function IncidentsPage() {
  const { data, command } = useAdmin();
  const [params] = useSearchParams();
  const [query, setQuery] = useState(params.get("q") ?? "");
  const [statusFilter, setStatusFilter] = useState("all");
  const [lotFilter, setLotFilter] = useState("");
  const lotNames = useMemo(
    () => new Map(data.lots.map((l) => [l.id, l.name])),
    [data.lots],
  );
  const events = useMemo(() => {
    const byReport = new Map<unknown, Row[]>();
    for (const event of data.reportEvents) {
      const list = byReport.get(event.report_id) ?? [];
      list.push(event);
      byReport.set(event.report_id, list);
    }
    return byReport;
  }, [data.reportEvents]);

  const filteredReports = useMemo(() => {
    const q = query.trim().toLocaleLowerCase("vi");
    return data.reports.filter((r) => {
      const st = String(r.status ?? "open");
      const lotId = String(r.lot_id ?? "");
      if (statusFilter === "active" && ["resolved", "rejected"].includes(st)) {
        return false;
      }
      if (
        statusFilter !== "all" &&
        statusFilter !== "active" &&
        st !== statusFilter
      ) {
        return false;
      }
      if (lotFilter && lotId !== lotFilter) return false;
      if (!q) return true;
      const lotName = lotNames.get(lotId) ?? "";
      return `${String(r.plate ?? "")} ${String(r.description ?? "")} ${lotName}`
        .toLocaleLowerCase("vi")
        .includes(q);
    });
  }, [data.reports, lotFilter, lotNames, query, statusFilter]);

  const hasFilters = Boolean(query.trim() || statusFilter !== "all" || lotFilter);

  const [busy, setBusy] = useState(false);
  const attempts = useRef(new Map<string, string>());
  async function act(r: Row, kind: string, extra: Row = {}) {
    const payload = { report_id: r.id, expected_version: r.version, ...extra };
    const key = JSON.stringify({ kind, payload });
    const id = attempts.current.get(key) ?? crypto.randomUUID();
    attempts.current.set(key, id);
    setBusy(true);
    try {
      if (
        await command("apply_operation", {
          p_operation_id: id,
          p_kind: kind,
          p_payload: payload,
        })
      )
        attempts.current.delete(key);
    } finally {
      setBusy(false);
    }
  }
  return (
    <>
      <div className="page-heading">
        <div>
          <h1>Báo cáo đỗ sai</h1>
          <p>
            Theo dõi báo cáo, yêu cầu chủ xe di chuyển và cập nhật kết quả xử
            lý.
          </p>
        </div>
      </div>

      <Panel className="incident-filter-panel">
        <div className="filters">
          <SearchField
            value={query}
            onChange={setQuery}
            placeholder="Tìm biển số, mô tả, bãi đỗ..."
          />
          <select
            aria-label="Lọc trạng thái báo cáo"
            className="select"
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
          >
            <option value="all">Tất cả trạng thái</option>
            <option value="active">Đang mở / chưa xong</option>
            <option value="open">Mới gửi</option>
            <option value="move_requested">Đã yêu cầu di chuyển</option>
            <option value="in_progress">Đang xử lý</option>
            <option value="resolved">Đã giải quyết</option>
            <option value="rejected">Đã từ chối</option>
          </select>
          <select
            aria-label="Lọc bãi báo cáo"
            className="select"
            value={lotFilter}
            onChange={(e) => setLotFilter(e.target.value)}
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
                setQuery("");
                setStatusFilter("all");
                setLotFilter("");
              }}
            >
              Xóa bộ lọc
            </Button>
          )}
        </div>
      </Panel>

      {!data.reports.length ? (
        <Panel className="incident-panel">
          <p>Chưa có báo cáo.</p>
        </Panel>
      ) : !filteredReports.length ? (
        <Panel className="incident-panel">
          <Empty
            message="Không có báo cáo phù hợp bộ lọc."
            hint="Thử xóa từ khóa hoặc chọn lại trạng thái."
            action={
              <Button
                secondary
                onClick={() => {
                  setQuery("");
                  setStatusFilter("all");
                  setLotFilter("");
                }}
              >
                Xóa bộ lọc
              </Button>
            }
          />
        </Panel>
      ) : null}

      {filteredReports.map((r) => {
        const statusKey = String(r.status ?? "open");
        const statusLabel = labels[statusKey] ?? statusKey;
        const description =
          r.description == null || String(r.description).trim() === ""
            ? "Không có mô tả chi tiết."
            : String(r.description);
        return (
          <Panel key={String(r.id)} className="incident-panel">
            <div className="incident-panel-top">
              <h2>
                {String(r.plate ?? "—")} · {statusLabel}
              </h2>
              <Badge
                tone={
                  statusKey === "resolved"
                    ? "green"
                    : statusKey === "rejected"
                      ? "gray"
                      : "amber"
                }
              >
                {statusLabel}
              </Badge>
            </div>
            <p>
              {lotNames.get(r.lot_id as string) ?? "Bãi đỗ"} ·{" "}
              {formatDateTime(String(r.created_at ?? ""))}
            </p>
            <p>{description}</p>
            {!["resolved", "rejected"].includes(statusKey) && (
              <div className="report-actions">
                <Button
                  disabled={busy}
                  onClick={() => void act(r, "report.request_move")}
                >
                  Yêu cầu chủ xe di chuyển
                </Button>
                <Button
                  secondary
                  disabled={busy}
                  onClick={() =>
                    void act(r, "report.progress", { status: "in_progress" })
                  }
                >
                  Bắt đầu xử lý
                </Button>
                <Button
                  secondary
                  disabled={busy}
                  onClick={() =>
                    void act(r, "report.progress", { status: "resolved" })
                  }
                >
                  Đã giải quyết
                </Button>
                <Button
                  secondary
                  disabled={busy}
                  onClick={() =>
                    void act(r, "report.progress", { status: "rejected" })
                  }
                >
                  Từ chối báo cáo
                </Button>
              </div>
            )}
            <details>
              <summary>Lịch sử xử lý</summary>
              <ol>
                {(events.get(r.id) ?? []).map((e) => {
                  const evStatus = String(e.status ?? "");
                  return (
                    <li key={String(e.id)}>
                      {formatDateTime(String(e.created_at ?? ""))} ·{" "}
                      {labels[evStatus] ?? evStatus}{" "}
                      {e.note ? String(e.note) : ""}
                    </li>
                  );
                })}
              </ol>
            </details>
          </Panel>
        );
      })}
    </>
  );
}
