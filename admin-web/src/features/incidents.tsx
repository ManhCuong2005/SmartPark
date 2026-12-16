import { useMemo, useState } from "react";
import { Button, Dialog, Empty, PageHeading, Pagination, Panel } from "../components/ui";
import { useAdmin } from "../data/store";
import { formatDateTime } from "../data/models";
import type { Incident } from "../data/models";

const PAGE_SIZE = 20;
const labels: Record<string, string> = {
  wrong_slot: "Xe đỗ sai ô",
  ticket_mismatch: "Vé không khớp",
  vehicle_damage: "Hư hỏng phương tiện",
  equipment: "Thiết bị",
  safety: "An toàn / an ninh",
  other: "Khác",
};
const states: Record<Incident["status"], string> = {
  open: "Mới",
  in_progress: "Đang xử lý",
  resolved: "Đã xử lý",
};

export function IncidentsPage() {
  const { data, command, online } = useAdmin();
  const [filter, setFilter] = useState("all"),
    [page, setPage] = useState(1),
    [selected, setSelected] = useState<Incident | null>(null),
    [resolution, setResolution] = useState(""),
    [busy, setBusy] = useState(false);

  const counts = useMemo(() => {
    let open = 0,
      inProgress = 0,
      resolved = 0;
    for (const i of data.incidents) {
      if (i.status === "open") open++;
      else if (i.status === "in_progress") inProgress++;
      else resolved++;
    }
    return { open, inProgress, resolved, active: open + inProgress };
  }, [data.incidents]);

  const rows = useMemo(
    () => data.incidents.filter((i) => filter === "all" || i.status === filter),
    [data.incidents, filter],
  );
  const safePage = Math.min(page, Math.max(1, Math.ceil(rows.length / PAGE_SIZE)));
  const visibleRows = useMemo(
    () => rows.slice((safePage - 1) * PAGE_SIZE, safePage * PAGE_SIZE),
    [rows, safePage],
  );

  async function update(i: Incident, status: Incident["status"]) {
    setBusy(true);
    const ok = await command("update_incident", {
      p_id: i.id,
      p_status: status,
      p_resolution: resolution,
    });
    setBusy(false);
    if (ok) {
      setSelected(null);
      setResolution("");
    }
  }

  return (
    <>
      <PageHeading
        title="Sự cố tại bãi"
        subtitle={`${counts.active} sự cố cần theo dõi · Cập nhật theo Realtime và đồng bộ định kỳ`}
      />
      <div className="metrics three incident-metrics">
        <Panel>
          <strong>{counts.open}</strong>
          <p>Sự cố mới</p>
        </Panel>
        <Panel>
          <strong>{counts.inProgress}</strong>
          <p>Đang xử lý</p>
        </Panel>
        <Panel>
          <strong>{counts.resolved}</strong>
          <p>Đã xử lý</p>
        </Panel>
      </div>
      <label>
        Lọc trạng thái{" "}
        <select
          value={filter}
          onChange={(e) => {
            setFilter(e.target.value);
            setPage(1);
          }}
        >
          <option value="all">Tất cả</option>
          <option value="open">Mới</option>
          <option value="in_progress">Đang xử lý</option>
          <option value="resolved">Đã xử lý</option>
        </select>
      </label>
      {!online && (
        <p role="status">
          Mất kết nối Supabase. Dữ liệu hiển thị là lần tải gần nhất.
        </p>
      )}
      <Panel>
        {rows.length ? (
          <div className="table-scroll">
            <table>
              <thead>
                <tr>
                  <th>Thời gian</th>
                  <th>Bãi</th>
                  <th>Loại</th>
                  <th>Nhân viên</th>
                  <th>Mô tả</th>
                  <th>Trạng thái</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                {visibleRows.map((i) => (
                  <tr key={i.id}>
                    <td>{formatDateTime(i.createdAt)}</td>
                    <td>{data.lotNames[i.lotId] ?? "—"}</td>
                    <td>{labels[i.category] ?? i.category}</td>
                    <td>{i.reporter}</td>
                    <td>
                      {i.description}
                      {i.resolution && (
                        <p>
                          <b>Cách xử lý:</b> {i.resolution}
                        </p>
                      )}
                    </td>
                    <td>{states[i.status]}</td>
                    <td>
                      <Button
                        secondary
                        onClick={() => {
                          setSelected(i);
                          setResolution(i.resolution);
                        }}
                      >
                        Cập nhật
                      </Button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : (
          <Empty message="Chưa có báo cáo sự cố." />
        )}
        {rows.length > PAGE_SIZE && (
          <Pagination
            page={safePage}
            count={rows.length}
            pageSize={PAGE_SIZE}
            onChange={setPage}
            noun="sự cố"
          />
        )}
      </Panel>
      {selected && (
        <Dialog
          title="Cập nhật sự cố"
          onClose={() => setSelected(null)}
          footer={
            <>
              <Button secondary onClick={() => setSelected(null)}>
                Đóng
              </Button>
              <Button
                disabled={
                  busy ||
                  !online ||
                  (selected.status === "resolved" &&
                    resolution.trim().length < 3)
                }
                onClick={() => void update(selected, selected.status)}
              >
                {busy ? "Đang lưu…" : "Lưu cập nhật"}
              </Button>
            </>
          }
        >
          <div className="live-form">
            <p>
              <strong>{labels[selected.category] ?? selected.category}</strong>{" "}
              · {selected.description}
            </p>
            <label>
              Trạng thái
              <select
                value={selected.status}
                onChange={(e) =>
                  setSelected({
                    ...selected,
                    status: e.target.value as Incident["status"],
                  })
                }
              >
                <option value="open">Mới</option>
                <option value="in_progress">Đang xử lý</option>
                <option value="resolved">Đã xử lý</option>
              </select>
            </label>
            {selected.status === "resolved" && (
              <label>
                Cách xử lý (tối thiểu 3 ký tự)
                <textarea
                  minLength={3}
                  required
                  value={resolution}
                  onChange={(e) => setResolution(e.target.value)}
                />
              </label>
            )}
          </div>
        </Dialog>
      )}
    </>
  );
}
