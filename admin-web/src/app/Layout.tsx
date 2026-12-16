import { lazy, Suspense, useDeferredValue, useMemo, useState } from "react";
import { NavLink, Outlet, useLocation, useNavigate } from "react-router-dom";
import { Asset, Dialog, Button, FrameContext } from "../components/ui";
import { useAdmin } from "../data/store";

const AdminAiDrawer = lazy(() =>
  import("../components/ai-assistant").then((m) => ({
    default: m.AdminAiDrawer,
  })),
);
export const nav = [
  { path: "/", label: "Tổng quan", icon: "IconHome", frame: "30:5" },
  {
    path: "/parking",
    label: "Quản lý bãi đỗ",
    icon: "IconBuilding",
    frame: "30:177",
  },
  { path: "/bookings", label: "Đặt chỗ", icon: "IconTicket", frame: "30:382" },
  { path: "/staff", label: "Nhân viên", icon: "IconUsers", frame: "30:553" },
  { path: "/incidents", label: "Sự cố tại bãi", icon: "IconInfo", frame: "30:553" },
  { path: "/gate", label: "Camera làn xe", icon: "IconCar1", frame: "30:382" },
  {
    path: "/reports",
    label: "Báo cáo doanh thu",
    icon: "IconChart",
    frame: "30:735",
  },
  {
    path: "/settings",
    label: "Cài đặt & giá vé",
    icon: "IconSettings",
    frame: "30:894",
  },
];

function GlobalSearch() {
  const navigate = useNavigate(),
    { data } = useAdmin(),
    [search, setSearch] = useState(""),
    deferred = useDeferredValue(search);
  const q = deferred.toLocaleLowerCase("vi").trim();
  const hits = useMemo(() => {
    if (!q) return [];
    const results: { label: string; kind: string; path: string }[] = [];
    for (const l of data.lots) {
      if ((l.name + " " + l.area).toLocaleLowerCase("vi").includes(q)) {
        results.push({
          label: l.name,
          kind: "Bãi đỗ",
          path: "/parking?q=" + encodeURIComponent(l.name),
        });
        if (results.length >= 3) break;
      }
    }
    let bookingHits = 0;
    for (const b of data.bookings) {
      if (
        (b.id + " " + b.customer + " " + b.plate)
          .toLocaleLowerCase("vi")
          .includes(q)
      ) {
        results.push({
          label: `${b.id} · ${b.customer}`,
          kind: "Đặt chỗ",
          path: "/bookings?q=" + encodeURIComponent(b.id),
        });
        if (++bookingHits >= 3) break;
      }
    }
    let staffHits = 0;
    for (const s of data.staff) {
      if ((s.name + " " + s.id).toLocaleLowerCase("vi").includes(q)) {
        results.push({
          label: s.name,
          kind: "Nhân viên",
          path: "/staff?q=" + encodeURIComponent(s.name),
        });
        if (++staffHits >= 3) break;
      }
    }
    return results;
  }, [q, data.lots, data.bookings, data.staff]);

  return (
    <div className="global-search">
      <Asset name="IconSearch" />
      <input
        aria-label="Tìm kiếm toàn hệ thống"
        placeholder="Tìm bãi đỗ, đặt chỗ, nhân viên..."
        value={search}
        onChange={(e) => setSearch(e.target.value)}
        onKeyDown={(e) => {
          if (e.key === "Escape") setSearch("");
        }}
      />
      {q && (
        <div className="global-results">
          {hits.length ? (
            hits.map((h) => (
              <button
                key={h.path}
                onClick={() => {
                  navigate(h.path);
                  setSearch("");
                }}
              >
                <span>{h.label}</span>
                <small>{h.kind}</small>
              </button>
            ))
          ) : (
            <p>Không tìm thấy kết quả.</p>
          )}
        </div>
      )}
    </div>
  );
}

export function Layout() {
  const { pathname } = useLocation(),
    navigate = useNavigate(),
    { data, refresh, signOut, profile, online, lastUpdated } = useAdmin();
  const [mobile, setMobile] = useState(false),
    [help, setHelp] = useState(false),
    [notifications, setNotifications] = useState(false),
    [account, setAccount] = useState(false),
    [aiOpen, setAiOpen] = useState(false);
  const frame = nav.find((n) => n.path === pathname)?.frame ?? "30:5";
  const ownerName = String(profile.name ?? "").trim() || "Admin SmartPark";
  const ownerInitials =
    ownerName
      .split(/\s+/)
      .filter(Boolean)
      .slice(0, 2)
      .map((part) => part[0]?.toUpperCase() ?? "")
      .join("") || "AD";
  const pendingBookings = useMemo(
    () => data.bookings.filter((b) => b.status === "Đã xác nhận").length,
    [data.bookings],
  );
  return (
    <FrameContext.Provider value={frame}>
      <div className="admin-app">
        <a className="skip-link" href="#main-content">
          Đến nội dung chính
        </a>
        {mobile && (
          <button
            className="sidebar-backdrop"
            aria-label="Đóng menu"
            onClick={() => setMobile(false)}
          />
        )}
        <aside
          className={`sidebar ${mobile ? "is-open" : ""}`}
          aria-label="Menu quản trị"
        >
          <NavLink to="/" className="brand" onClick={() => setMobile(false)}>
            <span className="brand-mark">
              <Asset name="IconCar" />
            </span>
            <span>
              <strong>SmartPark</strong>
              <small>ADMIN CONSOLE</small>
            </span>
          </NavLink>
          <div className="sidebar-line" />
          <p className="menu-label">MENU CHÍNH</p>
          <nav>
            {nav.map((n) => (
              <NavLink
                key={n.path}
                to={n.path}
                end={n.path === "/"}
                onClick={() => setMobile(false)}
                className={({ isActive }) =>
                  isActive ? "nav-item active" : "nav-item"
                }
              >
                <Asset
                  name={n.icon}
                  frame={
                    n.icon === "IconInfo"
                      ? "30:553"
                      : n.icon === "IconCar1"
                        ? "30:382"
                        : undefined
                  }
                />
                <span>{n.label}</span>
              </NavLink>
            ))}
          </nav>
          <div className="sidebar-bottom">
            <button className="support" onClick={() => setHelp(true)}>
              <span>
                <Asset name="IconHelp" />
                <strong>Trợ giúp quản lý</strong>
              </span>
              <small>
                Hỗ trợ vận hành bãi đỗ
                <br />
                và quản lý hệ thống.
              </small>
            </button>
            <button
              className="sidebar-account"
              onClick={() => setAccount(true)}
            >
              <span className="admin-initials">{ownerInitials}</span>
              <span>
                <strong>{ownerName}</strong>
                <small>Chủ bãi</small>
              </span>
            </button>
          </div>
        </aside>
        <div className="workspace">
          <header className="topbar">
            <button
              className="mobile-menu"
              aria-label="Mở menu quản trị"
              onClick={() => setMobile(true)}
            >
              ☰
            </button>
            <GlobalSearch />
            <div className="topbar-actions">
              <button
                type="button"
                className="ai-trigger-btn"
                aria-label="Mở Trợ lý AI"
                onClick={() => setAiOpen(true)}
              >
                ✦ Trợ lý AI
              </button>
              <span className="demo-label" title={lastUpdated}>
                {online ? "Supabase · đã kết nối" : "Chưa kết nối"}
              </span>
              <button
                aria-label="Đổi giao diện sáng tối"
                onClick={() => {
                  const dark =
                    document.documentElement.classList.toggle("dark");
                  try {
                    localStorage.setItem(
                      "smartpark-theme",
                      dark ? "dark" : "light",
                    );
                  } catch {
                    /* Storage may be unavailable in restricted contexts. */
                  }
                }}
              >
                ◐
              </button>
              <button
                className="notification-button"
                aria-label="Xem thông báo"
                onClick={() => setNotifications(true)}
              >
                <Asset name="IconBell" />
                <Asset name="NotificationDot" className="notification-dot" />
              </button>
              <button className="admin-chip" onClick={() => setAccount(true)}>
                <span className="avatar">
                  <Asset name="Avatar" />
                  <b>{ownerInitials[0] || "A"}</b>
                </span>
                <span>Quản trị</span>
              </button>
            </div>
          </header>
          <main
            id="main-content"
            className={`main-content page-${pathname.slice(1) || "overview"}`}
          >
            <Outlet />
          </main>
        </div>
        {help && (
          <Dialog
            title="Trợ giúp quản lý"
            onClose={() => setHelp(false)}
            footer={<Button onClick={() => setHelp(false)}>Đã hiểu</Button>}
          >
            <p>
              Quản lý bãi đỗ, phân công nhân viên, tra cứu vé và xuất báo cáo từ
              dữ liệu Supabase Cloud.
            </p>
            <p>
              Nhân viên quét QR và nhận diện biển số trên ứng dụng di động.
              Doanh thu được ghi nhận khi nhân viên xác nhận thu tiền mặt và
              check-out.
            </p>
          </Dialog>
        )}
        {notifications && (
          <Dialog
            title="Thông báo hệ thống"
            onClose={() => setNotifications(false)}
          >
            <ul className="notification-list">
              <li>
                <strong>{pendingBookings} vé đang chờ xe vào</strong>
                <p>Theo dõi chi tiết tại mục Đặt chỗ.</p>
              </li>
              <li>
                <strong>
                  {online ? "Đã kết nối Supabase" : "Chưa kết nối máy chủ"}
                </strong>
                <p>
                  Cập nhật gần nhất: {lastUpdated || "chưa tải được dữ liệu"}.
                </p>
              </li>
            </ul>
          </Dialog>
        )}
        {account && (
          <Dialog
            title="Tài khoản chủ bãi"
            onClose={() => setAccount(false)}
            footer={
              <Button
                secondary
                onClick={() => {
                  void refresh();
                  setAccount(false);
                  navigate("/");
                }}
              >
                Tải lại dữ liệu
              </Button>
            }
          >
            <p>
              <strong>{String(profile.name ?? "")}</strong> · Chủ bãi
            </p>
            <p>
              {String(profile.email ?? "")}. Chỉ có quyền quản lý các bãi thuộc
              tài khoản này.
            </p>
            <Button
              secondary
              onClick={() => {
                void signOut();
                setAccount(false);
              }}
            >
              Đăng xuất
            </Button>
          </Dialog>
        )}
        {aiOpen && (
          <Suspense fallback={null}>
            <AdminAiDrawer onClose={() => setAiOpen(false)} />
          </Suspense>
        )}
      </div>
    </FrameContext.Provider>
  );
}
