import { GoogleGenAI } from "@google/genai";
import { createClient, type SupabaseClient } from "@supabase/supabase-js";

const DEFAULT_MODEL = Deno.env.get("GEMINI_MODEL") || "gemini-4-hydrogen";
const MAX_TOOL_ROUNDS = 4;
const MAX_IMAGE_BASE64_CHARS = 5_500_000; // ~4 MB binary image

const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

type JsonRecord = Record<string, unknown>;

type InteractionStep = {
  type?: string;
  id?: string;
  name?: string;
  arguments?: JsonRecord;
};

type ToolDeclaration = {
  type: "function";
  name: string;
  description: string;
  parameters: JsonRecord;
};

function jsonResponse(body: JsonRecord, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function localDateIso(value: string | Date = new Date()): string {
  const d = new Date(value);
  const y = d.getUTCFullYear();
  const m = String(d.getUTCMonth() + 1).padStart(2, "0");
  const day = String(d.getUTCDate()).padStart(2, "0");
  return `${y}-${m}-${day}`;
}

function haversineKm(
  lat1: number,
  lon1: number,
  lat2: number,
  lon2: number,
): number {
  const toRad = (deg: number) => (deg * Math.PI) / 180;
  const R = 6371;
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) ** 2;
  return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

function extractFunctionCalls(interaction: {
  steps?: InteractionStep[];
}): Array<{ id: string; name: string; arguments: JsonRecord }> {
  const calls: Array<{ id: string; name: string; arguments: JsonRecord }> = [];
  for (const step of interaction.steps ?? []) {
    if (step.type === "function_call" && step.id && step.name) {
      calls.push({
        id: step.id,
        name: step.name,
        arguments: (step.arguments ?? {}) as JsonRecord,
      });
    }
  }
  return calls;
}

async function runToolLoop(params: {
  ai: GoogleGenAI;
  model: string;
  systemInstruction: string;
  tools: ToolDeclaration[];
  input: string;
  previousInteractionId?: string;
  executeTool: (name: string, args: JsonRecord) => Promise<unknown>;
}) {
  let interaction = await params.ai.interactions.create({
    model: params.model,
    system_instruction: params.systemInstruction,
    tools: params.tools as never,
    input: params.input,
    ...(params.previousInteractionId
      ? { previous_interaction_id: params.previousInteractionId }
      : {}),
  });

  for (let round = 0; round < MAX_TOOL_ROUNDS; round++) {
    const calls = extractFunctionCalls(
      interaction as { steps?: InteractionStep[] },
    );
    if (calls.length === 0) break;

    const results = await Promise.all(
      calls.map(async (call) => {
        try {
          const data = await params.executeTool(call.name, call.arguments);
          return {
            type: "function_result" as const,
            call_id: call.id,
            name: call.name,
            result: JSON.stringify(data),
          };
        } catch (err) {
          return {
            type: "function_result" as const,
            call_id: call.id,
            name: call.name,
            is_error: true,
            result: JSON.stringify({
              error: err instanceof Error ? err.message : String(err),
            }),
          };
        }
      }),
    );

    interaction = await params.ai.interactions.create({
      model: params.model,
      system_instruction: params.systemInstruction,
      tools: params.tools as never,
      previous_interaction_id: interaction.id,
      input: results as never,
    });
  }

  return interaction;
}

// ============================================================================
// MODE 1: Admin Web Operations Assistant (Owner Only)
// ============================================================================
const adminTools: ToolDeclaration[] = [
  {
    type: "function",
    name: "get_owner_overview",
    description:
      "Lấy tổng quan vận hành các bãi xe của chủ bãi: số bãi hoạt động, tỷ lệ lấp đầy, số xe đang đỗ, doanh thu ngày/tháng và số sự cố chưa xử lý.",
    parameters: {
      type: "object",
      properties: {
        date: {
          type: "string",
          description: "Ngày cần xem theo định dạng YYYY-MM-DD (mặc định hôm nay).",
        },
      },
    },
  },
  {
    type: "function",
    name: "get_revenue_breakdown",
    description:
      "Thống kê doanh thu tiền mặt theo tháng và xếp hạng doanh thu từng bãi đỗ của chủ bãi.",
    parameters: {
      type: "object",
      properties: {
        month: {
          type: "string",
          description: "Tháng theo định dạng YYYY-MM (mặc định tháng hiện tại).",
        },
      },
    },
  },
  {
    type: "function",
    name: "list_incidents",
    description:
      "Lấy danh sách sự cố tại các bãi đỗ của chủ bãi để theo dõi và đề xuất ưu tiên xử lý.",
    parameters: {
      type: "object",
      properties: {
        status: {
          type: "string",
          enum: ["all", "open", "in_progress", "resolved"],
          description: "Trạng thái sự cố cần lọc (mặc định 'all').",
        },
      },
    },
  },
  {
    type: "function",
    name: "list_recent_bookings",
    description: "Lấy danh sách vé đặt chỗ gần đây thuộc các bãi của chủ bãi.",
    parameters: {
      type: "object",
      properties: {
        status: {
          type: "string",
          enum: ["all", "confirmed", "parked", "completed", "cancelled"],
          description: "Trạng thái vé cần lọc.",
        },
        limit: {
          type: "integer",
          description: "Số lượng vé tối đa (từ 1 đến 30, mặc định 15).",
        },
      },
    },
  },
];

async function handleAdminChat(
  ai: GoogleGenAI,
  supabase: SupabaseClient,
  userId: string,
  body: JsonRecord,
): Promise<Response> {
  const message = String(body.message ?? "").trim();
  if (!message) return jsonResponse({ error: "Vui lòng nhập câu hỏi." }, 400);

  const { data: profile } = await supabase
    .from("profiles")
    .select("role, name")
    .eq("id", userId)
    .maybeSingle();

  if (profile?.role !== "owner") {
    return jsonResponse(
      { error: "Chỉ tài khoản chủ bãi mới sử dụng được Trợ lý vận hành." },
      403,
    );
  }

  // Load owner-scoped snapshot once per request so tool calls are fast & consistent.
  const { data: rawSnap, error: snapErr } = await supabase.rpc("park_snapshot");
  if (snapErr) {
    return jsonResponse(
      { error: `Không tải được dữ liệu SmartPark: ${snapErr.message}` },
      500,
    );
  }
  const snap = (rawSnap ?? {}) as Record<string, JsonRecord[]>;
  const lots = (snap.lots ?? []).filter((l) => l.owner_id === userId);
  const lotIds = new Set(lots.map((l) => String(l.id)));
  const lotNameById = new Map(lots.map((l) => [String(l.id), String(l.name)]));
  const slots = (snap.slots ?? []).filter((s) => lotIds.has(String(s.lot_id)));
  const bookings = (snap.bookings ?? []).filter((b) =>
    lotIds.has(String(b.lot_id)),
  );
  const bookingLotById = new Map(
    bookings.map((b) => [String(b.id), String(b.lot_id)]),
  );
  const payments = (snap.payments ?? []).filter((p) =>
    bookingLotById.has(String(p.booking_id)),
  );
  const incidents = (snap.incidents ?? []).filter((i) =>
    lotIds.has(String(i.lot_id)),
  );
  const staff = (snap.memberships ?? []).filter((m) =>
    lotIds.has(String(m.lot_id)),
  );

  const executeTool = async (name: string, args: JsonRecord) => {
    if (name === "get_owner_overview") {
      const targetDate =
        typeof args.date === "string" && /^\d{4}-\d{2}-\d{2}$/.test(args.date)
          ? args.date
          : localDateIso();
      const targetMonth = targetDate.slice(0, 7);
      const enabledSlots = slots.filter((s) => s.enabled === true);
      const occupiedSlots = enabledSlots.filter((s) => s.occupied === true);
      const parkedBookings = bookings.filter((b) => b.status === "parked");
      const confirmedBookings = bookings.filter(
        (b) => b.status === "confirmed",
      );
      const dayRevenue = payments
        .filter((p) => localDateIso(String(p.paid_at)) === targetDate)
        .reduce((sum, p) => sum + Number(p.amount ?? 0), 0);
      const monthRevenue = payments
        .filter((p) => localDateIso(String(p.paid_at)).startsWith(targetMonth))
        .reduce((sum, p) => sum + Number(p.amount ?? 0), 0);

      return {
        date: targetDate,
        total_lots: lots.length,
        active_lots: lots.filter((l) => l.enabled === true).length,
        total_enabled_slots: enabledSlots.length,
        occupied_slots: occupiedSlots.length,
        occupancy_percent: enabledSlots.length
          ? Math.round((occupiedSlots.length / enabledSlots.length) * 100)
          : 0,
        parked_vehicles: parkedBookings.length,
        confirmed_waiting: confirmedBookings.length,
        active_staff_assignments: staff.filter((s) => s.active === true).length,
        day_revenue_vnd: dayRevenue,
        month_revenue_vnd: monthRevenue,
        open_incidents: incidents.filter((i) => i.status === "open").length,
        in_progress_incidents: incidents.filter(
          (i) => i.status === "in_progress",
        ).length,
        lots: lots.map((l) => {
          const lotSlots = enabledSlots.filter((s) => s.lot_id === l.id);
          const lotBusy = lotSlots.filter((s) => s.occupied === true).length;
          return {
            id: l.id,
            name: l.name,
            area: l.area,
            enabled: l.enabled,
            enabled_slots: lotSlots.length,
            occupied_slots: lotBusy,
            free_slots: Math.max(0, lotSlots.length - lotBusy),
            car_rate: l.car_rate,
            motorcycle_rate: l.motorcycle_rate,
          };
        }),
      };
    }

    if (name === "get_revenue_breakdown") {
      const month =
        typeof args.month === "string" && /^\d{4}-\d{2}$/.test(args.month)
          ? args.month
          : localDateIso().slice(0, 7);
      const monthPayments = payments.filter((p) =>
        localDateIso(String(p.paid_at)).startsWith(month),
      );
      const byLot = new Map<string, { revenue: number; count: number }>();
      let total = 0;
      for (const p of monthPayments) {
        const amt = Number(p.amount ?? 0);
        total += amt;
        const lid = bookingLotById.get(String(p.booking_id));
        if (lid) {
          const cur = byLot.get(lid) ?? { revenue: 0, count: 0 };
          cur.revenue += amt;
          cur.count += 1;
          byLot.set(lid, cur);
        }
      }
      return {
        month,
        total_revenue_vnd: total,
        paid_transactions: monthPayments.length,
        average_ticket_vnd: monthPayments.length
          ? Math.round(total / monthPayments.length)
          : 0,
        by_lot: lots
          .map((l) => {
            const stat = byLot.get(String(l.id)) ?? { revenue: 0, count: 0 };
            return {
              lot_name: l.name,
              revenue_vnd: stat.revenue,
              transactions: stat.count,
            };
          })
          .sort((a, b) => b.revenue_vnd - a.revenue_vnd),
      };
    }

    if (name === "list_incidents") {
      const status = typeof args.status === "string" ? args.status : "all";
      const filtered = incidents
        .filter((i) => status === "all" || i.status === status)
        .slice(0, 25);
      return {
        total: filtered.length,
        incidents: filtered.map((i) => ({
          id: i.id,
          lot_name: lotNameById.get(String(i.lot_id)) ?? "Không rõ",
          category: i.category,
          status: i.status,
          description: i.description,
          resolution: i.resolution,
          created_at: i.created_at,
        })),
      };
    }

    if (name === "list_recent_bookings") {
      const status = typeof args.status === "string" ? args.status : "all";
      const limit = Math.min(30, Math.max(1, Number(args.limit ?? 15)));
      const filtered = bookings
        .filter((b) => status === "all" || b.status === status)
        .slice(0, limit);
      return {
        total_matching: filtered.length,
        bookings: filtered.map((b) => ({
          id: String(b.id).slice(0, 8),
          lot_name: lotNameById.get(String(b.lot_id)) ?? "Không rõ",
          plate: b.plate,
          status: b.status,
          starts_at: b.starts_at,
          ends_at: b.ends_at,
          amount_vnd: b.amount,
        })),
      };
    }

    return { error: `Unknown tool: ${name}` };
  };

  const interaction = await runToolLoop({
    ai,
    model: DEFAULT_MODEL,
    systemInstruction:
      "Bạn là Trợ lý AI vận hành của SmartPark Admin dành cho chủ bãi đỗ xe. " +
      "Luôn trả lời bằng tiếng Việt ngắn gọn, rõ ràng, có gạch đầu dòng dễ đọc và định dạng tiền theo VND (ví dụ 30.000đ). " +
      "CHỈ sử dụng số liệu thật trả về từ các tool; tuyệt đối không tự bịa số liệu. " +
      "Nếu số liệu trống hoặc bằng 0, hãy nêu rõ và đề xuất bước hành động thực tế cho chủ bãi.",
    tools: adminTools,
    input: message,
    previousInteractionId:
      typeof body.previous_interaction_id === "string"
        ? body.previous_interaction_id
        : undefined,
    executeTool,
  });

  return jsonResponse({
    reply: interaction.output_text ?? "Chưa nhận được phản hồi từ trợ lý AI.",
    interaction_id: interaction.id,
    model: DEFAULT_MODEL,
  });
}

// ============================================================================
// MODE 2: Staff Incident Photo Vision Triage (Staff / Owner)
// ============================================================================
async function handleIncidentTriage(
  ai: GoogleGenAI,
  supabase: SupabaseClient,
  userId: string,
  body: JsonRecord,
): Promise<Response> {
  const imageBase64 = String(body.image_base64 ?? "").trim();
  const mimeType = String(body.mime_type ?? "image/jpeg").trim();
  const note = String(body.note ?? "").trim();
  const lotName = String(body.lot_name ?? "").trim();

  if (!imageBase64) {
    return jsonResponse({ error: "Thiếu dữ liệu ảnh để phân tích." }, 400);
  }
  if (imageBase64.length > MAX_IMAGE_BASE64_CHARS) {
    return jsonResponse(
      { error: "Ảnh quá lớn (tối đa ~4MB). Hãy chụp lại ở độ phân giải vừa." },
      400,
    );
  }
  if (!["image/jpeg", "image/png", "image/webp"].includes(mimeType)) {
    return jsonResponse(
      { error: "Chỉ hỗ trợ định dạng ảnh JPEG, PNG hoặc WebP." },
      400,
    );
  }

  // Verify caller is staff or owner
  const [{ data: profile }, { data: staffRows }] = await Promise.all([
    supabase.from("profiles").select("role").eq("id", userId).maybeSingle(),
    supabase
      .from("lot_staff")
      .select("lot_id")
      .eq("user_id", userId)
      .eq("active", true)
      .limit(1),
  ]);
  const canStaff =
    profile?.role === "owner" || (staffRows && staffRows.length > 0);
  if (!canStaff) {
    return jsonResponse(
      { error: "Chỉ nhân viên hoặc chủ bãi mới sử dụng được tính năng này." },
      403,
    );
  }

  const promptParts = [
    "Phân tích bức ảnh sự cố tại bãi đỗ xe SmartPark để hỗ trợ nhân viên lập báo cáo nhanh.",
    lotName ? `Bãi đỗ: ${lotName}.` : "",
    note ? `Ghi chú thêm của nhân viên: ${note}.` : "",
    "Hãy phân loại vào đúng 1 trong 6 mã category: wrong_slot (xe đỗ sai ô/lấn vạch), ticket_mismatch (biển số hoặc vé không khớp), vehicle_damage (xe trầy xước/va quẹt/hư hỏng), equipment (hỏng thanh chắn, đèn, bảng hiệu, camera, vạch kẻ), safety (nguy cơ cháy nổ, vật cản nguy hiểm, ngập nước, mất an ninh), other (khác).",
    "Viết description ngắn gọn, khách quan bằng tiếng Việt (30-400 ký tự) chỉ mô tả những gì thực sự thấy trong ảnh, không bịa biển số nếu không đọc rõ.",
    "Đề xuất 1 câu hành động xử lý trước mắt (suggested_action) cho nhân viên.",
  ]
    .filter(Boolean)
    .join(" ");

  const interaction = await ai.interactions.create({
    model: DEFAULT_MODEL,
    input: [
      { type: "text", text: promptParts },
      { type: "image", data: imageBase64, mime_type: mimeType },
    ],
    response_format: {
      type: "text",
      mime_type: "application/json",
      schema: {
        type: "object",
        properties: {
          category: {
            type: "string",
            enum: [
              "wrong_slot",
              "ticket_mismatch",
              "vehicle_damage",
              "equipment",
              "safety",
              "other",
            ],
          },
          priority: {
            type: "string",
            enum: ["low", "medium", "high", "urgent"],
          },
          description: {
            type: "string",
            description: "Mô tả sự cố ngắn gọn bằng tiếng Việt (30-400 ký tự).",
          },
          suggested_action: {
            type: "string",
            description: "Hướng xử lý ngay lập tức cho nhân viên bãi xe.",
          },
        },
        required: ["category", "priority", "description", "suggested_action"],
      },
    } as never,
  });

  const rawText = interaction.output_text ?? "{}";
  let parsed: JsonRecord;
  try {
    parsed = JSON.parse(rawText) as JsonRecord;
  } catch {
    parsed = {
      category: "other",
      priority: "medium",
      description: rawText.slice(0, 400),
      suggested_action: "Kiểm tra thực tế hiện trường và báo chủ bãi.",
    };
  }

  return jsonResponse({
    category: String(parsed.category ?? "other"),
    priority: String(parsed.priority ?? "medium"),
    description: String(parsed.description ?? "").trim(),
    suggested_action: String(parsed.suggested_action ?? "").trim(),
    model: DEFAULT_MODEL,
  });
}

// ============================================================================
// MODE 3: Customer Smart Parking Assistant (Function Calling + Live Lots)
// ============================================================================
const customerTools: ToolDeclaration[] = [
  {
    type: "function",
    name: "list_parking_lots",
    description:
      "Tìm kiếm danh sách các bãi đỗ xe đang hoạt động trên SmartPark kèm số chỗ còn trống hiện tại, giá ô tô/xe máy, phút miễn phí và khoảng cách (nếu có tọa độ).",
    parameters: {
      type: "object",
      properties: {
        area_query: {
          type: "string",
          description: "Từ khóa tên bãi hoặc khu vực cần tìm (không bắt buộc).",
        },
        vehicle_kind: {
          type: "string",
          enum: ["car", "motorcycle"],
          description: "Loại phương tiện (mặc định 'car').",
        },
        max_hourly_rate: {
          type: "integer",
          description: "Mức giá tối đa mỗi giờ (VND), không bắt buộc.",
        },
        hours: {
          type: "number",
          description: "Số giờ dự kiến đỗ xe để ước tính tổng chi phí (không bắt buộc).",
        },
      },
    },
  },
  {
    type: "function",
    name: "check_slot_availability",
    description:
      "Kiểm tra chính xác số ô trống của một bãi đỗ cụ thể trong khung thời gian [start_iso, end_iso).",
    parameters: {
      type: "object",
      properties: {
        lot_id: { type: "string", description: "UUID của bãi đỗ." },
        start_iso: {
          type: "string",
          description: "Thời gian bắt đầu ISO-8601 (UTC hoặc có múi giờ).",
        },
        end_iso: {
          type: "string",
          description: "Thời gian kết thúc ISO-8601 (UTC hoặc có múi giờ).",
        },
      },
      required: ["lot_id", "start_iso", "end_iso"],
    },
  },
];

async function handleCustomerFinder(
  ai: GoogleGenAI,
  supabase: SupabaseClient,
  body: JsonRecord,
): Promise<Response> {
  const message = String(body.message ?? "").trim();
  if (!message) return jsonResponse({ error: "Vui lòng nhập yêu cầu tìm bãi." }, 400);

  const userLat =
    typeof body.latitude === "number" ? body.latitude : null;
  const userLng =
    typeof body.longitude === "number" ? body.longitude : null;

  const { data: rawSnap, error: snapErr } = await supabase.rpc("park_snapshot");
  if (snapErr) {
    return jsonResponse(
      { error: `Không tải được danh sách bãi đỗ: ${snapErr.message}` },
      500,
    );
  }
  const snap = (rawSnap ?? {}) as Record<string, JsonRecord[]>;
  const enabledLots = (snap.lots ?? []).filter((l) => l.enabled === true);
  const slots = snap.slots ?? [];

  const freeByLot = new Map<string, number>();
  const totalByLot = new Map<string, number>();
  for (const s of slots) {
    if (s.enabled !== true) continue;
    const lid = String(s.lot_id);
    totalByLot.set(lid, (totalByLot.get(lid) ?? 0) + 1);
    if (s.occupied !== true) {
      freeByLot.set(lid, (freeByLot.get(lid) ?? 0) + 1);
    }
  }

  const recommendedMap = new Map<string, JsonRecord>();

  const executeTool = async (name: string, args: JsonRecord) => {
    if (name === "list_parking_lots") {
      const q = String(args.area_query ?? "").toLowerCase().trim();
      const kind = args.vehicle_kind === "motorcycle" ? "motorcycle" : "car";
      const maxRate =
        typeof args.max_hourly_rate === "number" ? args.max_hourly_rate : null;
      const hours =
        typeof args.hours === "number" && args.hours > 0 ? args.hours : null;

      let matched = enabledLots.map((l) => {
        const id = String(l.id);
        const carRate = Number(l.car_rate ?? 0);
        const motoRate = Number(l.motorcycle_rate ?? 0);
        const freeMinutes = Number(l.free_minutes ?? 0);
        const rate = kind === "motorcycle" ? motoRate : carRate;
        const minutes = hours != null ? Math.ceil(hours * 60) : null;
        const estimatedFee =
          minutes == null
            ? null
            : minutes <= freeMinutes
              ? 0
              : Math.ceil(minutes / 60) * rate;
        const lat = l.latitude == null ? null : Number(l.latitude);
        const lng = l.longitude == null ? null : Number(l.longitude);
        const distanceKm =
          userLat != null && userLng != null && lat != null && lng != null
            ? Number(haversineKm(userLat, userLng, lat, lng).toFixed(2))
            : null;
        return {
          id,
          name: String(l.name ?? ""),
          area: String(l.area ?? ""),
          free_slots: freeByLot.get(id) ?? 0,
          total_slots: totalByLot.get(id) ?? 0,
          car_rate: carRate,
          motorcycle_rate: motoRate,
          free_minutes: freeMinutes,
          active_rate: rate,
          estimated_fee: estimatedFee,
          distance_km: distanceKm,
        };
      });

      if (q) {
        const filtered = matched.filter((l) =>
          `${l.name} ${l.area}`.toLowerCase().includes(q),
        );
        if (filtered.length > 0) matched = filtered;
      }
      if (maxRate != null) {
        matched = matched.filter((l) => l.active_rate <= maxRate);
      }

      matched.sort((a, b) => {
        if (a.free_slots === 0 && b.free_slots > 0) return 1;
        if (b.free_slots === 0 && a.free_slots > 0) return -1;
        if (a.distance_km != null && b.distance_km != null) {
          return a.distance_km - b.distance_km;
        }
        return a.active_rate - b.active_rate;
      });

      const top = matched.slice(0, 5);
      for (const item of top) recommendedMap.set(item.id, item);

      return {
        current_time_iso: new Date().toISOString(),
        vehicle_kind: kind,
        total_found: matched.length,
        lots: top,
      };
    }

    if (name === "check_slot_availability") {
      const lotId = String(args.lot_id ?? "");
      const startIso = String(args.start_iso ?? "");
      const endIso = String(args.end_iso ?? "");
      const { data: avail, error } = await supabase.rpc("slot_availability", {
        p_lot_id: lotId,
        p_start: startIso,
        p_end: endIso,
      });
      if (error) return { error: error.message };
      const list = (avail ?? []) as JsonRecord[];
      const free = list.filter(
        (s) => s.enabled === true && s.occupied !== true,
      );
      return {
        lot_id: lotId,
        start_iso: startIso,
        end_iso: endIso,
        total_slots: list.length,
        available_slots: free.length,
        sample_free_codes: free.slice(0, 8).map((s) => s.code),
      };
    }

    return { error: `Unknown tool: ${name}` };
  };

  const interaction = await runToolLoop({
    ai,
    model: DEFAULT_MODEL,
    systemInstruction:
      "Bạn là Trợ lý tìm bãi đỗ xe thông minh SmartPark dành cho khách hàng. " +
      "Luôn gọi tool list_parking_lots để lấy danh sách bãi thật trước khi gợi ý; tuyệt đối không bịa tên bãi hay giá tiền. " +
      "Nếu khách hỏi cụ thể khung giờ trong tương lai, gọi thêm check_slot_availability. " +
      "Trả lời bằng tiếng Việt thân thiện, ngắn gọn, nêu rõ tên bãi, khu vực, số chỗ trống, giá theo giờ và tạm tính nếu khách có nêu thời lượng.",
    tools: customerTools,
    input: message,
    previousInteractionId:
      typeof body.previous_interaction_id === "string"
        ? body.previous_interaction_id
        : undefined,
    executeTool,
  });

  return jsonResponse({
    reply: interaction.output_text ?? "Chưa nhận được gợi ý từ trợ lý AI.",
    interaction_id: interaction.id,
    recommended_lots: Array.from(recommendedMap.values()).slice(0, 3),
    model: DEFAULT_MODEL,
  });
}

// ============================================================================
// HTTP Entrypoint
// ============================================================================
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  const geminiKey =
    Deno.env.get("GEMINI_API_KEY") ?? Deno.env.get("GOOGLE_API_KEY");
  if (!geminiKey) {
    return jsonResponse(
      {
        error:
          "Chưa cấu hình GEMINI_API_KEY trên Supabase Edge Function Secrets.",
      },
      503,
    );
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const authHeader = req.headers.get("Authorization");
  if (!supabaseUrl || !supabaseAnonKey || !authHeader) {
    return jsonResponse({ error: "Yêu cầu đăng nhập để sử dụng AI." }, 401);
  }

  const supabase = createClient(supabaseUrl, supabaseAnonKey, {
    global: { headers: { Authorization: authHeader } },
  });
  const {
    data: { user },
    error: authError,
  } = await supabase.auth.getUser();
  if (authError || !user) {
    return jsonResponse(
      { error: "Phiên đăng nhập không hợp lệ hoặc đã hết hạn." },
      401,
    );
  }

  let body: JsonRecord;
  try {
    body = (await req.json()) as JsonRecord;
  } catch {
    return jsonResponse({ error: "Payload JSON không hợp lệ." }, 400);
  }

  const ai = new GoogleGenAI({ apiKey: geminiKey });

  try {
    const mode = String(body.mode ?? "");
    if (mode === "admin_chat") {
      return await handleAdminChat(ai, supabase, user.id, body);
    }
    if (mode === "incident_triage") {
      return await handleIncidentTriage(ai, supabase, user.id, body);
    }
    if (mode === "customer_finder") {
      return await handleCustomerFinder(ai, supabase, body);
    }
    return jsonResponse({ error: `Chế độ AI không hợp lệ: ${mode}` }, 400);
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    return jsonResponse({ error: `Lỗi xử lý Gemini AI: ${msg}` }, 500);
  }
});
