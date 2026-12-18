import { test, expect, type Page } from "@playwright/test";

const SUPABASE = "https://odpxmbkzdqutxitsdfaw.supabase.co";
const OWNER = "11111111-1111-4111-8111-111111111111";
const CUSTOMER = "22222222-2222-4222-8222-222222222222";
const LOT_ID = "33333333-3333-4333-8333-333333333333";

function mockSession() {
  return {
    access_token: "test-token",
    refresh_token: "test-refresh",
    expires_in: 3600,
    expires_at: Math.floor(Date.now() / 1000) + 3600,
    token_type: "bearer",
    user: { id: OWNER, email: "owner@test.invalid", role: "authenticated" },
  };
}

function mockSnapshot() {
  const now = new Date();
  const ymd = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, "0")}-${String(now.getDate()).padStart(2, "0")}`;
  return {
    profiles: [
      { id: OWNER, name: "Chủ bãi Demo", email: "owner@test.invalid", role: "owner" },
      { id: CUSTOMER, name: "Nguyễn Văn A", email: "customer@test.invalid", role: "customer" },
    ],
    lots: [
      {
        id: LOT_ID,
        owner_id: OWNER,
        name: "Bãi Cầu Rồng",
        area: "Sơn Trà",
        enabled: true,
        car_capacity: 20,
        motorcycle_capacity: 40,
        version: 1,
        created_at: `${ymd}T00:00:00Z`,
      },
    ],
    capacities: [
      { lot_id: LOT_ID, vehicle_kind: "car", capacity: 20, remaining: 18 },
      { lot_id: LOT_ID, vehicle_kind: "motorcycle", capacity: 40, remaining: 38 },
    ],
    slots: [],
    pricing: [
      { lot_id: LOT_ID, car_rate: 20000, motorcycle_rate: 5000, free_minutes: 0, version: 1 },
    ],
    vehicles: [
      { id: "v-1", user_id: CUSTOMER, label: "Mazda 3", plate: "43A12345", kind: "car" },
    ],
    bookings: [
      {
        id: "bk-100001",
        customer_id: CUSTOMER,
        lot_id: LOT_ID,
        vehicle_id: "v-1",
        vehicle_kind: "car",
        plate: "43A12345",
        starts_at: `${ymd}T08:00:00`,
        ends_at: `${ymd}T11:00:00`,
        status: "confirmed",
        hourly_rate: 20000,
        free_minutes: 0,
        amount: 60000,
        version: 1,
        created_at: `${ymd}T07:30:00`,
      },
    ],
    payments: [
      {
        id: "pay-100001",
        booking_id: "bk-100001",
        amount: 60000,
        method: "cash",
        paid_at: `${ymd}T10:15:00`,
        received_by: OWNER,
      },
      {
        id: "pay-100002",
        booking_id: "bk-100001",
        amount: 40000,
        method: "wallet",
        paid_at: `${ymd}T10:30:00`,
        received_by: OWNER,
      },
    ],
    notifications: [],
    reports: [
      {
        id: "rep-1",
        lot_id: LOT_ID,
        plate: "43A12345",
        description: "Đỗ lấn vạch làn ô tô",
        status: "open",
        version: 1,
        created_at: `${ymd}T09:00:00`,
      },
    ],
    report_events: [],
  };
}

async function setupAdmin(page: Page) {
  await page.addInitScript((session) => {
    localStorage.setItem(
      "sb-odpxmbkzdqutxitsdfaw-auth-token",
      JSON.stringify(session),
    );
  }, mockSession());

  await page.routeWebSocket(`${SUPABASE.replace("https://", "wss://")}/**`, (ws) => {
    ws.onMessage(() => {});
  });
  await page.route(`${SUPABASE}/**`, async (route) => {
    const url = new URL(route.request().url());
    const name = url.pathname.split("/").pop();
    if (url.pathname.includes("/auth/v1/token")) {
      return route.fulfill({ json: mockSession() });
    }
    if (name === "park_snapshot") {
      return route.fulfill({ json: mockSnapshot() });
    }
    return route.fulfill({ json: null });
  });
}

test("Lane Camera & Barrier detects vehicle, reads plate, matches booking, opens barrier, and stays responsive", async ({
  page,
}) => {
  await setupAdmin(page);
  await page.goto("/lane-camera");
  await expect(
    page.getByRole("heading", { name: "Camera làn xe & Barrier", exact: true }),
  ).toBeVisible();

  // Simulate scanning confirmed booking plate 43A12345
  await page.getByRole("button", { name: /Quét xe vé đặt trước \(43A12345\)/ }).click();
  await expect(
    page.getByText(/Khớp vé đặt trước — Tự động mở barrier/).first(),
  ).toBeVisible();
  await expect(page.getByText("BARRIER MỞ — MỜI XE QUA")).toBeVisible();

  // Close barrier manually
  await page.getByRole("button", { name: "Đóng barrier ngay" }).click();
  await expect(page.getByText("BARRIER ĐÓNG")).toBeVisible();

  for (const width of [390, 1440]) {
    await page.setViewportSize({ width, height: 900 });
    expect(
      await page.evaluate(
        () => document.documentElement.scrollWidth <= window.innerWidth + 1,
      ),
    ).toBe(true);
  }
});

test("Cashier Reconciliation computes shift totals, variance, saves handover, and exports CSV", async ({
  page,
}) => {
  await setupAdmin(page);
  await page.goto("/cashier");
  await expect(
    page.getByRole("heading", { name: "Đối soát ca thu ngân", exact: true }),
  ).toBeVisible();

  // Cash 60.000 + Wallet 40.000 = 100.000đ net total
  await expect(page.getByText("100.000đ").first()).toBeVisible();

  await page.getByPlaceholder("Họ tên người giao ca").fill("Trần Thu Ngân");
  await page.getByPlaceholder("Họ tên người nhận ca").fill("Lê Quản Lý");
  await page.getByLabel("Tiền mặt kiểm đếm thực tế (VND)").fill("570000");

  // Opening 500k + Cash 60k = 560k expected -> 570k actual = +10.000đ variance
  await expect(page.getByText("+10.000đ")).toBeVisible();

  await page.getByRole("button", { name: "Chốt ca & lưu biên bản" }).click();
  await expect(page.getByText("Trần Thu Ngân → Lê Quản Lý")).toBeVisible();

  const downloadPromise = page.waitForEvent("download");
  await page.getByRole("button", { name: "Xuất Excel / CSV" }).click();
  const download = await downloadPromise;
  expect(download.suggestedFilename()).toContain("doi-soat-ca-");

  for (const width of [390, 1440]) {
    await page.setViewportSize({ width, height: 900 });
    expect(
      await page.evaluate(
        () => document.documentElement.scrollWidth <= window.innerWidth + 1,
      ),
    ).toBe(true);
  }
});

test("Local Admin AI Assistant answers revenue and incident questions offline without API keys", async ({
  page,
}) => {
  await setupAdmin(page);
  await page.goto("/");
  await page.getByRole("button", { name: "Mở trợ lý AI quản trị" }).click();
  await expect(
    page.getByRole("heading", { name: "Trợ lý AI Quản trị" }),
  ).toBeVisible();

  await page.getByRole("button", { name: "Doanh thu hôm nay bao nhiêu?" }).click();
  await expect(page.getByText(/Tổng thực thu hôm nay đạt 100\.000đ/)).toBeVisible();

  await page.getByRole("button", { name: "Có sự cố nào chưa xử lý?" }).click();
  await expect(page.getByText(/Hiện có 1 sự cố đang mở/)).toBeVisible();

  // Navigate to incidents via AI link and verify search/clear filter
  await page.getByRole("button", { name: "Mở trang Báo cáo đỗ sai →" }).click();
  await expect(
    page.getByRole("heading", { name: "Báo cáo đỗ sai", exact: true }),
  ).toBeVisible();
  await page.getByPlaceholder("Tìm biển số, mô tả, bãi đỗ...").fill("NOPE");
  await expect(page.getByText("Không có báo cáo phù hợp bộ lọc.")).toBeVisible();
  await page.getByRole("button", { name: "Xóa bộ lọc" }).first().click();
  await expect(page.getByText("Đỗ lấn vạch làn ô tô")).toBeVisible();
});
