import {
  createContext,
  lazy,
  Suspense,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import type { ReactNode } from "react";
import type { Session } from "@supabase/supabase-js";
import { supabase } from "./supabase";
import { authErrorMessage, isAuthError } from "./auth-error";
import {
  emptyData,
  formatDateTime,
  formatTime,
  localDate,
  statusLabels,
} from "./models";
import type { AdminData, Row } from "./models";

const AdminLogin = lazy(() =>
  import("../components/admin-auth").then((m) => ({ default: m.AdminLogin })),
);

type Store = {
  data: AdminData;
  profile: Row;
  notice: (text: string) => void;
  refresh: () => Promise<void>;
  command: (name: string, params: Row) => Promise<boolean>;
  signOut: () => Promise<void>;
  online: boolean;
  lastUpdated: string;
};
const Context = createContext<Store | null>(null);

function normalize(raw: Record<string, Row[]>, userId: string): AdminData {
  const profileById = new Map<unknown, Row>();
  for (const p of raw.profiles ?? []) profileById.set(p.id, p);

  const own = (raw.lots ?? []).filter((l) => l.owner_id === userId);
  const lotIds = new Set(own.map((l) => l.id));
  const lotNames: Record<string, string> = {};
  for (const l of own) lotNames[String(l.id)] = String(l.name);

  const slots: Row[] = [];
  const slotCountByLot = new Map<unknown, number>();
  for (const s of raw.slots ?? []) {
    if (!lotIds.has(s.lot_id)) continue;
    slots.push(s);
    slotCountByLot.set(s.lot_id, (slotCountByLot.get(s.lot_id) ?? 0) + 1);
  }

  const bookings: Row[] = [];
  const bookingIds = new Set<unknown>();
  const vehicleIds = new Set<unknown>();
  const occupiedCountByLot = new Map<unknown, number>();
  for (const b of raw.bookings ?? []) {
    if (!lotIds.has(b.lot_id)) continue;
    bookings.push(b);
    bookingIds.add(b.id);
    if (b.vehicle_id != null) vehicleIds.add(b.vehicle_id);
    if (b.status === "parked") {
      occupiedCountByLot.set(
        b.lot_id,
        (occupiedCountByLot.get(b.lot_id) ?? 0) + 1,
      );
    }
  }

  return {
    lots: own.map((l) => ({
      id: String(l.id),
      name: String(l.name),
      area: String(l.area),
      enabled: l.enabled === true,
      capacity: slotCountByLot.get(l.id) ?? 0,
      occupied: occupiedCountByLot.get(l.id) ?? 0,
      version: Number(l.version),
      latitude: l.latitude == null ? null : Number(l.latitude),
      longitude: l.longitude == null ? null : Number(l.longitude),
    })),
    lotNames,
    bookings: bookings.map((b) => ({
      id: String(b.id),
      customer: String(profileById.get(b.customer_id)?.name ?? ""),
      plate: String(b.plate),
      lotId: String(b.lot_id),
      date: localDate(String(b.starts_at)),
      start: formatTime(String(b.starts_at)),
      end: formatTime(String(b.ends_at)),
      status: statusLabels[String(b.status)],
      amount: Number(b.amount),
      version: Number(b.version),
      checkedIn: b.checked_in_at == null ? null : String(b.checked_in_at),
      checkedOut: b.checked_out_at == null ? null : String(b.checked_out_at),
    })),
    staff: (raw.memberships ?? [])
      .filter((s) => lotIds.has(s.lot_id))
      .map((s) => {
        const p = profileById.get(s.user_id);
        return {
          id: `${s.lot_id}:${s.user_id}`,
          userId: String(s.user_id),
          lotId: String(s.lot_id),
          name: String(p?.name ?? ""),
          email: String(p?.email ?? ""),
          shift: s.shift as "morning" | "afternoon" | "night",
          active: s.active === true,
        };
      }),
    pricing: Object.fromEntries(
      own.map((l) => [
        String(l.id),
        {
          car: Number(l.car_rate),
          motorcycle: Number(l.motorcycle_rate),
          freeMinutes: Number(l.free_minutes),
          version: Number(l.version),
        },
      ]),
    ),
    payments: (raw.payments ?? [])
      .filter((p) => bookingIds.has(p.booking_id))
      .map((p) => ({
        id: String(p.id),
        bookingId: String(p.booking_id),
        amount: Number(p.amount),
        paidAt: String(p.paid_at),
      })),
    slots: slots.map((s) => ({
      id: String(s.id),
      lotId: String(s.lot_id),
      code: String(s.code),
      enabled: s.enabled === true,
      occupied: s.occupied === true,
    })),
    vehicles: (raw.vehicles ?? []).filter((v) => vehicleIds.has(v.id)),
    incidents: (raw.incidents ?? [])
      .filter((i) => lotIds.has(i.lot_id))
      .map((i) => ({
        id: String(i.id),
        lotId: String(i.lot_id),
        reporter: String(profileById.get(i.reporter_id)?.name ?? "Nhân viên"),
        bookingId: i.booking_id == null ? null : String(i.booking_id),
        category: String(i.category),
        description: String(i.description),
        status: i.status as "open" | "in_progress" | "resolved",
        resolution: String(i.resolution ?? ""),
        createdAt: String(i.created_at),
        updatedAt: String(i.updated_at),
      })),
  };
}

export function AdminProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null),
    [ready, setReady] = useState(false),
    [loaded, setLoaded] = useState(false),
    [profile, setProfile] = useState<Row>({}),
    [data, setData] = useState(emptyData),
    [toast, setToast] = useState(""),
    [online, setOnline] = useState(false),
    [lastUpdated, setLastUpdated] = useState(""),
    [busy, setBusy] = useState(false),
    [recovery, setRecovery] = useState(false),
    [newPassword, setNewPassword] = useState("");
  const generation = useRef(0),
    refreshing = useRef(false),
    pendingRefresh = useRef(false),
    currentUser = useRef<string | null>(null);
  const userId = session?.user.id ?? null;

  useEffect(() => {
    let active = true;
    void supabase.auth
      .getSession()
      .then(({ data }) => {
        if (!active) return;
        currentUser.current = data.session?.user.id ?? null;
        setSession(data.session);
        setReady(true);
      })
      .catch(() => {
        if (active) setReady(true);
      });
    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((event, next) => {
      if (event === "PASSWORD_RECOVERY") setRecovery(true);
      const nextId = next?.user.id ?? null;
      if (currentUser.current !== nextId) {
        generation.current++;
        refreshing.current = false;
        pendingRefresh.current = false;
        setData(emptyData);
        setProfile({});
        setOnline(false);
        setLoaded(false);
        currentUser.current = nextId;
      }
      setSession(next);
      setReady(true);
    });
    return () => {
      active = false;
      subscription.unsubscribe();
    };
  }, []);

  const refresh = useCallback(async () => {
    if (!userId) return;
    if (refreshing.current) {
      pendingRefresh.current = true;
      return;
    }
    refreshing.current = true;
    pendingRefresh.current = false;
    const requestGeneration = generation.current;
    try {
      const { data: raw, error } = await supabase.rpc("park_snapshot");
      if (error) throw error;
      if (generation.current !== requestGeneration) return;
      const rows = raw as Record<string, Row[]>;
      setProfile((rows.profiles ?? []).find((p) => p.id === userId) ?? {});
      setData(normalize(rows, userId));
      setOnline(true);
      setLoaded(true);
      setLastUpdated(formatDateTime(new Date()));
    } catch (e) {
      if (generation.current === requestGeneration) {
        setOnline(false);
        setLoaded(true);
        setToast(message(e));
      }
    } finally {
      if (generation.current === requestGeneration) {
        refreshing.current = false;
        if (pendingRefresh.current) {
          pendingRefresh.current = false;
          void refresh();
        }
      }
    }
  }, [userId]);

  useEffect(() => {
    if (!userId) return;
    void refresh();
    let timer: ReturnType<typeof setTimeout> | undefined;
    let hadSubscribed = false;
    const update = () => {
      clearTimeout(timer);
      timer = setTimeout(() => void refresh(), 350);
    };
    const channel = supabase.channel(`admin:${userId}`);
    for (const table of [
      "parking_lots",
      "parking_slots",
      "lot_staff",
      "bookings",
      "vehicles",
      "payments",
      "incident_reports",
    ]) {
      channel.on(
        "postgres_changes",
        { event: "*", schema: "public", table },
        update,
      );
    }
    channel.subscribe((status) => {
      if (status === "SUBSCRIBED") {
        if (hadSubscribed) update();
        else hadSubscribed = true;
      }
    });
    const interval = setInterval(() => {
      if (!document.hidden) void refresh();
    }, 60000);
    window.addEventListener("online", update);
    window.addEventListener("focus", update);
    return () => {
      clearTimeout(timer);
      clearInterval(interval);
      window.removeEventListener("online", update);
      window.removeEventListener("focus", update);
      void supabase.removeChannel(channel);
    };
  }, [userId, refresh]);

  const command = useCallback(
    async (name: string, params: Row) => {
      try {
        const { error } = await supabase.rpc(name, params);
        if (error) throw error;
        await refresh();
        return true;
      } catch (e) {
        setToast(message(e));
        return false;
      }
    },
    [refresh],
  );

  const signOut = useCallback(async () => {
    const { error } = await supabase.auth.signOut({ scope: "local" });
    if (error) setToast(authErrorMessage(error, "signOut"));
  }, []);

  const storeValue = useMemo<Store>(
    () => ({
      data,
      profile,
      notice: setToast,
      refresh,
      command,
      signOut,
      online,
      lastUpdated,
    }),
    [data, profile, refresh, command, signOut, online, lastUpdated],
  );

  if (recovery && session)
    return (
      <main className="auth-page">
        <form
          className="panel auth-panel"
          onSubmit={async (e) => {
            e.preventDefault();
            setBusy(true);
            try {
              const { error } = await supabase.auth.updateUser({
                password: newPassword,
              });
              if (error) throw error;
              await signOut();
              setRecovery(false);
              setNewPassword("");
              setToast("Đã đổi mật khẩu. Có thể đăng nhập lại trong app.");
            } catch (e) {
              setToast(authErrorMessage(e, "passwordUpdate"));
            } finally {
              setBusy(false);
            }
          }}
        >
          <h1>Đặt mật khẩu mới</h1>
          <label>
            Mật khẩu mới
            <input
              type="password"
              required
              minLength={8}
              autoComplete="new-password"
              value={newPassword}
              onChange={(e) => setNewPassword(e.target.value)}
            />
          </label>
          <button className="button" disabled={busy}>
            Lưu mật khẩu
          </button>
          <p role="status">{toast}</p>
        </form>
      </main>
    );
  if (!ready)
    return <main className="auth-page">Đang khôi phục phiên đăng nhập…</main>;
  if (!session)
    return (
      <Suspense
        fallback={<main className="auth-page">Đang tải màn hình đăng nhập…</main>}
      >
        <AdminLogin
          notice={toast}
          onSignIn={async (email, password) => {
            setToast("");
            const { error } = await supabase.auth.signInWithPassword({
              email,
              password,
            });
            if (error) throw error;
          }}
          onResetPassword={async (email) => {
            const { error } = await supabase.auth.resetPasswordForEmail(email);
            if (error) throw error;
          }}
          onResendConfirmation={async (email) => {
            const { error } = await supabase.auth.resend({
              type: "signup",
              email,
            });
            if (error) throw error;
          }}
        />
      </Suspense>
    );
  if (!loaded)
    return <main className="auth-page">Đang tải dữ liệu quản trị…</main>;
  if (profile.role !== "owner")
    return (
      <main className="auth-page">
        <section className="panel auth-panel">
          <h1>SmartPark</h1>
          <p role="alert">
            {toast ||
              "Tài khoản chưa có quyền chủ bãi hoặc backend chưa được thiết lập."}
          </p>
          <button className="button" onClick={() => void refresh()}>
            Tải lại
          </button>
          <button className="button secondary" onClick={() => void signOut()}>
            Đăng xuất
          </button>
        </section>
      </main>
    );
  return (
    <Context.Provider value={storeValue}>
      {children}
      {toast && (
        <div className="toast" role="status">
          <span>{toast}</span>
          <button onClick={() => setToast("")} aria-label="Đóng thông báo">
            ×
          </button>
        </div>
      )}
    </Context.Provider>
  );
}
function message(e: unknown) {
  if (isAuthError(e)) return authErrorMessage(e);
  const text =
    e && typeof e === "object" && "message" in e
      ? String(e.message)
      : String(e);
  if (text.includes("park_snapshot") || text.includes("schema cache"))
    return "Chưa có backend SmartPark. Chạy migration trong Supabase SQL Editor rồi tải lại.";
  if (text.includes("VERSION_CONFLICT"))
    return "Dữ liệu đã thay đổi trên thiết bị khác. Tải lại trước khi sửa.";
  if (text.includes("USER_MUST_REGISTER_FIRST"))
    return "Nhân viên cần đăng ký tài khoản trong app trước khi phân công.";
  return text;
}
export function useAdmin() {
  const value = useContext(Context);
  if (!value) throw new Error("AdminProvider is required");
  return value;
}
export function exportCsv(
  filename: string,
  headers: string[],
  rows: (string | number)[][],
) {
  const cell = (value: string | number) => {
    let s = String(value);
    if (/^[=+@-]/.test(s)) s = "'" + s;
    return '"' + s.replaceAll('"', '""') + '"';
  };
  const blob = new Blob(
    [
      "\uFEFF" +
        [headers, ...rows].map((r) => r.map(cell).join(",")).join("\r\n"),
    ],
    { type: "text/csv;charset=utf-8" },
  );
  const url = URL.createObjectURL(blob),
    a = document.createElement("a");
  a.href = url;
  a.download = filename;
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}
