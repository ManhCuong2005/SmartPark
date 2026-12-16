import { createRoot } from "react-dom/client";
import { BrowserRouter, Route, Routes, Navigate } from "react-router-dom";
import { Component, lazy, Suspense } from "react";
import type { ReactNode } from "react";
import { AdminProvider } from "./data/store";
import { Layout } from "./app/Layout";

class ErrorBoundary extends Component<
  { children: ReactNode },
  { hasError: boolean }
> {
  state = { hasError: false };
  static getDerivedStateFromError() {
    return { hasError: true };
  }
  render() {
    if (this.state.hasError) {
      return (
        <main className="auth-page">
          <section className="panel auth-panel">
            <h1>Đã xảy ra lỗi hiển thị</h1>
            <p role="alert">
              Một thành phần gặp sự cố hoặc phiên bản mới vừa được cập nhật.
            </p>
            <button
              className="button"
              onClick={() => window.location.reload()}
            >
              Tải lại trang
            </button>
          </section>
        </main>
      );
    }
    return this.props.children;
  }
}
const OverviewPage = lazy(() =>
  import("./features/parking").then((m) => ({ default: m.OverviewPage })),
);
const ParkingPage = lazy(() =>
  import("./features/parking").then((m) => ({ default: m.ParkingPage })),
);
const BookingsPage = lazy(() =>
  import("./features/operations").then((m) => ({ default: m.BookingsPage })),
);
const StaffPage = lazy(() =>
  import("./features/operations").then((m) => ({ default: m.StaffPage })),
);
const IncidentsPage = lazy(() =>
  import("./features/incidents").then((m) => ({ default: m.IncidentsPage })),
);
const GateCameraPage = lazy(() =>
  import("./features/gate").then((m) => ({ default: m.GateCameraPage })),
);
const ReportsPage = lazy(() =>
  import("./features/reports-settings").then((m) => ({
    default: m.ReportsPage,
  })),
);
const SettingsPage = lazy(() =>
  import("./features/reports-settings").then((m) => ({
    default: m.SettingsPage,
  })),
);
import "./styles.css";
try {
  const theme = localStorage.getItem("smartpark-theme");
  document.documentElement.classList.toggle(
    "dark",
    theme === "dark" ||
      (!theme && window.matchMedia("(prefers-color-scheme: dark)").matches),
  );
} catch {
  /* System theme remains available without browser storage. */
}
createRoot(document.getElementById("root")!).render(
  <ErrorBoundary>
    <BrowserRouter>
      <AdminProvider>
        <Suspense
          fallback={
            <div className="auth-page" role="status">
              Đang tải màn hình…
            </div>
          }
        >
          <Routes>
            <Route element={<Layout />}>
              <Route index element={<OverviewPage />} />
              <Route path="parking" element={<ParkingPage />} />
              <Route path="bookings" element={<BookingsPage />} />
              <Route path="staff" element={<StaffPage />} />
              <Route path="incidents" element={<IncidentsPage />} />
              <Route path="gate" element={<GateCameraPage />} />
              <Route path="reports" element={<ReportsPage />} />
              <Route path="settings" element={<SettingsPage />} />
              <Route path="*" element={<Navigate to="/" replace />} />
            </Route>
          </Routes>
        </Suspense>
      </AdminProvider>
    </BrowserRouter>
  </ErrorBoundary>,
);
