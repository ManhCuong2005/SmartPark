import { test, expect } from "@playwright/test";
import type { Page } from "@playwright/test";

const actor = "10000000-0000-0000-0000-000000000004",
  lot = "20000000-0000-0000-0000-000000000001";
const today = new Date().toLocaleDateString("en-CA");
function session() {
  const exp = Math.floor(Date.now() / 1000) + 3600;
  const encode = (value: unknown) =>
    Buffer.from(JSON.stringify(value)).toString("base64url");
  return {
    access_token: `${encode({ alg: "HS256" })}.${encode({ sub: actor, exp, role: "authenticated" })}.test`,
    refresh_token: "test-refresh",
    expires_in: 3600,
    expires_at: exp,
    token_type: "bearer",
    user: {
      id: actor,
      aud: "authenticated",
      email: "owner@test.invalid",
      created_at: new Date().toISOString(),
      app_metadata: {},
      user_metadata: {},
    },
  };
}
async function connect(
  page: Page,
  { loggedIn = true, owner = true, conflict = false } = {},
) {
  const raw: Record<string, any> = {
    server_time: new Date().toISOString(),
    profiles: [
      {
        id: actor,
        email: "owner@test.invalid",
        name: "Chủ bãi thử nghiệm",
        role: owner ? "owner" : "customer",
      },
    ],
    lots: [
      {
        id: lot,
        owner_id: actor,
        name: "Bãi kiểm thử",
        area: "Địa chỉ kiểm thử",
        enabled: true,
        car_rate: 15000,
        motorcycle_rate: 5000,
        free_minutes: 10,
        version: 1,
        latitude: 16.05,
        longitude: 108.2,
      },
      {
        id: "other-lot",
        owner_id: "other-owner",
        name: "Bãi của người khác",
        enabled: true,
        car_rate: 20000,
        motorcycle_rate: 5000,
        free_minutes: 0,
        version: 1,
      },
    ],
    slots: [
      {
        id: "slot-one",
        lot_id: lot,
        code: "A001",
        enabled: true,
        occupied: false,
      },
    ],
    memberships: [],
    vehicles: [],
    notifications: [],
    bookings: [
      {
        id: "60000000-0000-0000-0000-000000000001",
        customer_id: actor,
        lot_id: lot,
        plate: "43A12345",
        starts_at: `${today}T08:00:00`,
        ends_at: `${today}T10:00:00`,
        status: "completed",
        checked_in_at: `${today}T08:00:00`,
        checked_out_at: `${today}T10:00:00`,
        amount: 30000,
        version: 3,
      },
    ],
    payments: [
      {
        id: "payment",
        booking_id: "60000000-0000-0000-0000-000000000001",
        amount: 30000,
        paid_at: `${today}T10:00:00`,
      },
    ],
  };
  const calls: { name: string; params: Record<string, any> }[] = [];
  await page.routeWebSocket(
    "wss://odpxmbkzdqutxitsdfaw.supabase.co/**",
    (socket) => socket.close(),
  );
  await page.route(
    "https://odpxmbkzdqutxitsdfaw.supabase.co/**",
    async (route) => {
      const url = new URL(route.request().url()),
        name = url.pathname.split("/").pop()!,
        params = route.request().postDataJSON() ?? {};
      if (url.pathname === "/auth/v1/token")
        return route.fulfill({ json: session() });
      if (name === "park_snapshot") return route.fulfill({ json: raw });
      calls.push({ name, params });
      if (conflict)
        return route.fulfill({
          status: 400,
          json: { code: "P0001", message: "VERSION_CONFLICT" },
        });
      if (name === "manage_lot") {
        raw.lots.push({
          id: params.p_id,
          owner_id: actor,
          name: params.p_name,
          area: params.p_area,
          enabled: params.p_enabled,
          car_rate: 15000,
          motorcycle_rate: 5000,
          free_minutes: 0,
          version: 1,
        });
        for (let i = 0; i < params.p_capacity; i++)
          raw.slots.push({
            id: params.p_id + i,
            lot_id: params.p_id,
            code: `A00${i + 1}`,
            enabled: true,
            occupied: false,
          });
      }
      if (name === "manage_slot")
        raw.slots.find((s: any) => s.id === params.p_id).enabled =
          params.p_enabled;
      if (name === "set_pricing")
        Object.assign(raw.lots[0], {
          car_rate: params.p_car,
          motorcycle_rate: params.p_motorcycle,
          free_minutes: params.p_free_minutes,
          version: 2,
        });
      return route.fulfill({ json: null });
    },
  );
  if (loggedIn)
    await page.addInitScript(
      ({ key, value }) => localStorage.setItem(key, JSON.stringify(value)),
      {
        key: "sb-odpxmbkzdqutxitsdfaw-auth-token",
        value: session(),
      },
    );
  return { raw, calls };
}
test("requires real authentication before showing admin pages", async ({
  page,
}) => {
  const { calls } = await connect(page, { loggedIn: false });
  await page.goto("/");
  await expect(
    page.getByRole("heading", { name: "Đăng nhập chủ bãi" }),
  ).toBeVisible();
  await page.getByLabel("Email", { exact: true }).fill("owner@test.invalid");
  await page.getByLabel("Mật khẩu", { exact: true }).fill("test-password");
  await page.getByRole("button", { name: "Đăng nhập", exact: true }).click();
  await expect(
    page.getByRole("heading", { name: "Tổng quan hệ thống" }),
  ).toBeVisible();
  expect(calls).toHaveLength(0);
});
test("customer role cannot open owner dashboard", async ({ page }) => {
  await connect(page, { owner: false });
  await page.goto("/");
  await expect(
    page.getByRole("heading", { name: "Tổng quan hệ thống" }),
  ).toHaveCount(0);
  await expect(
    page.getByRole("button", { name: "Đăng xuất", exact: true }),
  ).toBeVisible();
});
test("dashboard derives receipts and scopes lots to the current owner", async ({
  page,
}) => {
  await connect(page);
  await page.goto("/");
  await expect(page.getByText("30.000đ", { exact: true })).toBeVisible();
  await expect(page.getByText("Bãi của người khác")).toHaveCount(0);
  await expect(page.getByText("Supabase · đã kết nối")).toBeVisible();
});
test("lot form sends versioned RPC and waits for cloud response", async ({
  page,
}) => {
  const { calls } = await connect(page);
  await page.goto("/parking");
  await page.getByRole("button", { name: "+ Thêm bãi đỗ" }).click();
  await page.getByLabel("Tên bãi", { exact: true }).fill("Bãi mới");
  await page.getByLabel("Địa chỉ", { exact: true }).fill("Địa chỉ mới");
  await page.getByLabel("Số vị trí", { exact: true }).fill("2");
  await page.getByRole("button", { name: "Lưu bãi đỗ", exact: true }).click();
  await expect(page.getByRole("dialog")).toHaveCount(0);
  expect(calls[0].name).toBe("manage_lot");
  expect(calls[0].params.p_capacity).toBe(2);
  await expect(
    page.getByRole("cell", { name: "Bãi mới", exact: true }),
  ).toBeVisible();
});
test("price updates carry expected version and conflicts never report success", async ({
  page,
}) => {
  const { calls } = await connect(page, { conflict: true });
  await page.goto("/settings");
  await page.getByLabel("Phí ô tô / giờ").fill("20000");
  await page.getByRole("button", { name: "Lưu thay đổi", exact: true }).click();
  await expect(
    page.getByText(
      "Dữ liệu đã thay đổi trên thiết bị khác. Tải lại trước khi sửa.",
    ),
  ).toBeVisible();
  expect(calls[0].params.p_expected_version).toBe(1);
  await expect(page.getByText("Đã lưu bảng giá trên Supabase.")).toHaveCount(0);
});
for (const width of [390, 768, 1440])
  for (const route of [
    "/",
    "/parking",
    "/bookings",
    "/staff",
    "/incidents",
    "/gate",
    "/reports",
    "/settings",
  ]) {
    test(`${route} responsive at ${width}`, async ({ page }) => {
      await connect(page);
      await page.setViewportSize({ width, height: 950 });
      await page.goto(route);
      await expect(page.locator("main h1")).toBeVisible();
      const overflow = await page.evaluate(
        () => document.documentElement.scrollWidth > window.innerWidth + 1,
      );
      expect(overflow).toBeFalsy();
    });
  }
test("AI assistant drawer opens, queries local AI endpoint and renders model reply", async ({
  page,
}) => {
  await connect(page);
  await page.route("http://127.0.0.1:8787/smartpark-ai", async (route) => {
    const body = route.request().postDataJSON() ?? {};
    expect(body.mode).toBe("admin_chat");
    return route.fulfill({
      json: {
        reply: "Tổng quan: 1 bãi hoạt động, doanh thu hôm nay 30.000đ.",
        interaction_id: "local-test-1",
        provider: "local-onnx",
        model: "SmartPark Local Engine (0 API)",
      },
    });
  });
  await page.goto("/");
  await page.getByRole("button", { name: "Mở Trợ lý AI" }).click();
  await expect(
    page.getByRole("dialog", { name: "Trợ lý AI vận hành SmartPark" }),
  ).toBeVisible();
  await page
    .getByRole("button", { name: "Tóm tắt tình hình vận hành hôm nay" })
    .click();
  await expect(
    page.getByText("Tổng quan: 1 bãi hoạt động, doanh thu hôm nay 30.000đ."),
  ).toBeVisible();
  await expect(page.getByText(/Model cục bộ SmartPark/)).toBeVisible();
  await page.screenshot({
    path: "test-results/admin-ai-drawer.png",
    fullPage: true,
  });
  await page.getByRole("button", { name: "Đóng trợ lý AI" }).click();
  await expect(
    page.getByRole("dialog", { name: "Trợ lý AI vận hành SmartPark" }),
  ).toHaveCount(0);
});
test("dark mode remains usable and captures review artifacts", async ({
  page,
}) => {
  await connect(page);
  await page.goto("/");
  await page.getByRole("button", { name: "Đổi giao diện sáng tối" }).click();
  await expect(page.locator("html")).toHaveClass(/dark/);
  await page.screenshot({
    path: "test-results/admin-dark.png",
    fullPage: true,
  });
  await page.getByRole("button", { name: "Đổi giao diện sáng tối" }).click();
  await page.screenshot({
    path: "test-results/admin-light.png",
    fullPage: true,
  });
});
test("gate camera page runs ONNX scan overlay, matches booking plate and triggers barrier", async ({
  page,
}) => {
  await connect(page);
  await page.route("http://127.0.0.1:8787/api/gate/events", (route) =>
    route.fulfill({
      json: { ok: true, barrier_mode: "simulation", events: [] },
    }),
  );
  await page.route("http://127.0.0.1:8787/api/gate/analyze", async (route) => {
    const body = route.request().postDataJSON() ?? {};
    expect(body.lane_name).toBe("Làn vào 1");
    expect(String(body.image_base64 ?? "").length).toBeGreaterThan(50);
    return route.fulfill({
      json: {
        ok: true,
        lane_name: "Làn vào 1",
        captured_at: new Date().toISOString(),
        inference_ms: 48,
        ocr_ms: 142,
        detected_plate: "43A12345",
        plate_candidates: ["43A12345"],
        image_size: { width: 640, height: 400 },
        models_used: [
          "models/yolov8n.onnx",
          "models/license_plate_yolo.onnx",
          "models/eng.traineddata.gz",
        ],
        counts: {
          cars: 1,
          motorcycles: 0,
          people: 0,
          license_plates: 1,
          total_objects: 1,
        },
        dominant_vehicle_kind: "car",
        overlapping_vehicles: false,
        detections: [
          {
            kind: "vehicle",
            label: "car",
            label_vi: "ô tô",
            confidence: 0.92,
            box: { x1: 180, y1: 140, x2: 460, y2: 280 },
            box_pct: { x: 28.1, y: 35, w: 43.8, h: 35 },
          },
          {
            kind: "plate",
            label: "license_plate",
            label_vi: "biển số xe",
            confidence: 0.88,
            box: { x1: 265, y1: 232, x2: 375, y2: 264 },
            box_pct: { x: 41.4, y: 58, w: 17.2, h: 8 },
          },
        ],
      },
    });
  });
  await page.route("http://127.0.0.1:8787/api/gate/trigger", async (route) => {
    const body = route.request().postDataJSON() ?? {};
    return route.fulfill({
      json: {
        ok: true,
        event: {
          id: "gate-test-1",
          timestamp: new Date().toISOString(),
          action: body.action,
          lane_name: body.lane_name,
          lot_id: body.lot_id,
          lot_name: body.lot_name,
          plate: body.plate,
          booking_id: body.booking_id,
          reason: body.reason,
          actor: "owner@test.invalid",
          mode: "simulation",
          delivered: true,
          detail: "Chế độ mô phỏng cục bộ (chưa cấu hình BARRIER_WEBHOOK_URL).",
        },
      },
    });
  });

  await page.goto("/gate");
  await expect(
    page.getByRole("heading", { name: "Camera làn xe & Barrier" }),
  ).toBeVisible();
  await page.getByRole("button", { name: "Quét khung hình mẫu" }).click();
  await expect(page.getByText("ô tô · 92%")).toBeVisible();
  await expect(page.getByText("biển số xe · 88%")).toBeVisible();
  await expect(page.getByText("48ms / 142ms")).toBeVisible();
  await expect(page.getByLabel("Biển số đối chiếu")).toHaveValue("43A12345");
  await expect(page.getByText("Khớp vé 60000000")).toBeVisible();
  await page.getByRole("button", { name: "Mở thanh chắn (Barrier)" }).click();
  await expect(page.getByText("Mở cổng")).toBeVisible();
  await page.screenshot({
    path: "test-results/admin-gate.png",
    fullPage: true,
  });
});
test("high-volume bookings stress test renders and filters 1200 records cleanly", async ({
  page,
}) => {
  const { raw } = await connect(page);
  raw.bookings = Array.from({ length: 1200 }, (_, i) => ({
    id: `70000000-0000-0000-0000-${String(i + 1).padStart(12, "0")}`,
    customer_id: actor,
    lot_id: lot,
    plate: i === 1199 ? "99Z99999" : `43A${String(10000 + i)}`,
    starts_at: `${today}T08:00:00`,
    ends_at: `${today}T10:00:00`,
    status: i % 3 === 0 ? "confirmed" : i % 3 === 1 ? "parked" : "completed",
    amount: 30000,
    version: 1,
  }));

  const t0 = Date.now();
  await page.goto("/bookings");
  await expect(page.getByText(/\/ 1200 vé/)).toBeVisible();
  const loadMs = Date.now() - t0;
  expect(loadMs).toBeLessThan(8000);

  await page.getByPlaceholder("Tìm mã vé, khách hoặc biển số").fill("99Z99999");
  await expect(page.getByRole("cell", { name: "99Z99999" })).toBeVisible();
  await page.getByRole("button", { name: "Xóa bộ lọc" }).click();
  await expect(page.getByText(/\/ 1200 vé/)).toBeVisible();
});
test("reports page displays shift reconciliation table and handover dialog", async ({
  page,
}) => {
  await connect(page);
  await page.goto("/reports");
  await expect(
    page.getByRole("heading", { name: "Đối soát ca thu ngân" }),
  ).toBeVisible();
  await expect(page.getByRole("cell", { name: "Ca sáng" })).toBeVisible();
  await expect(
    page.getByRole("cell", { name: `Tổng cộng ngày ${today}` }),
  ).toBeVisible();
  await page.getByRole("button", { name: "In phiếu bàn giao" }).click();
  await expect(
    page.getByRole("dialog", { name: `Phiếu bàn giao ca · ${today}` }),
  ).toBeVisible();
  await page.getByRole("button", { name: "Đóng", exact: true }).click();
  await expect(page.getByRole("dialog")).toHaveCount(0);
});
