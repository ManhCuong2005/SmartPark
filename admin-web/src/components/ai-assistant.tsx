import { useEffect, useRef, useState } from "react";
import { supabase } from "../data/supabase";
import { useAdmin } from "../data/store";
import { Button } from "./ui";

type ChatMessage = {
  id: string;
  role: "user" | "assistant" | "error";
  text: string;
};

const QUICK_PROMPTS = [
  "Tóm tắt tình hình vận hành hôm nay",
  "Kiểm tra rủi ro quá tải, sự cố & vé no-show",
  "So sánh doanh thu tháng này theo từng bãi",
  "Các sự cố chưa xử lý nào cần ưu tiên?",
];

const LOCAL_AI_URL =
  import.meta.env.VITE_AI_URL ??
  (import.meta.env.DEV ? "http://127.0.0.1:8787/smartpark-ai" : "");

async function callSmartParkAi(body: Record<string, unknown>) {
  const {
    data: { session },
  } = await supabase.auth.getSession();
  const token = session?.access_token;

  if (LOCAL_AI_URL && token) {
    try {
      const resp = await fetch(LOCAL_AI_URL, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${token}`,
        },
        body: JSON.stringify(body),
      });
      const json = (await resp.json()) as {
        reply?: string;
        interaction_id?: string;
        provider?: string;
        model?: string;
        error?: string;
      };
      if (!resp.ok || json.error) {
        throw new Error(json.error || `Lỗi AI server (${resp.status})`);
      }
      return json;
    } catch (err) {
      // Only fall back to Supabase Edge Function if local server is unreachable.
      if (!(err instanceof TypeError)) throw err;
    }
  }

  const { data, error } = await supabase.functions.invoke("smartpark-ai", {
    body,
  });
  if (error) {
    let detail = error.message;
    try {
      const ctx = (error as { context?: Response }).context;
      if (ctx) {
        const payload = (await ctx.json()) as { error?: string };
        if (payload?.error) detail = payload.error;
      }
    } catch {
      /* Keep original function error message. */
    }
    throw new Error(detail);
  }
  const res = data as {
    reply?: string;
    interaction_id?: string;
    provider?: string;
    model?: string;
    error?: string;
  };
  if (res?.error) throw new Error(res.error);
  return res;
}

export function AdminAiDrawer({ onClose }: { onClose: () => void }) {
  const { online } = useAdmin();
  const [messages, setMessages] = useState<ChatMessage[]>([
    {
      id: "welcome",
      role: "assistant",
      text: "Xin chào! Tôi là Trợ lý AI vận hành SmartPark. Bạn có thể hỏi về doanh thu, tỷ lệ lấp đầy, rủi ro quá tải/no-show, đặt chỗ hoặc sự cố tại các bãi của bạn.",
    },
  ]);
  const [input, setInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [interactionId, setInteractionId] = useState<string | null>(null);
  const [engineLabel, setEngineLabel] = useState(
    "Model cục bộ Ollama / Gemini · dữ liệu Supabase",
  );
  const endRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    endRef.current?.scrollIntoView({ behavior: "smooth" });
  }, [messages, busy]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") onClose();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);

  async function send(promptText?: string) {
    const text = (promptText ?? input).trim();
    if (!text || busy) return;
    setInput("");
    setMessages((prev) => [
      ...prev,
      { id: crypto.randomUUID(), role: "user", text },
    ]);
    setBusy(true);
    try {
      const res = await callSmartParkAi({
        mode: "admin_chat",
        message: text,
        previous_interaction_id: interactionId ?? undefined,
      });
      if (res?.interaction_id) setInteractionId(res.interaction_id);
      if (res?.model) {
        setEngineLabel(
          res.provider === "ollama"
            ? `Model cục bộ Ollama · ${res.model}`
            : res.provider === "local-onnx"
              ? `Model cục bộ SmartPark · ${res.model}`
              : `Gemini · ${res.model}`,
        );
      }
      setMessages((prev) => [
        ...prev,
        {
          id: crypto.randomUUID(),
          role: "assistant",
          text: res?.reply ?? "Không nhận được phản hồi từ trợ lý AI.",
        },
      ]);
    } catch (e) {
      const raw = e instanceof Error ? e.message : String(e);
      const friendly =
        raw.includes("Failed to send a request") || raw.includes("404")
          ? "Chưa khởi động AI server cục bộ (Run-SmartPark.cmd). Cài Ollama + chạy 'ollama pull gemma3:4b' (không cần API key)."
          : raw;
      setMessages((prev) => [
        ...prev,
        { id: crypto.randomUUID(), role: "error", text: friendly },
      ]);
    } finally {
      setBusy(false);
    }
  }

  return (
    <div
      className="ai-drawer-backdrop"
      role="presentation"
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <aside
        className="ai-drawer"
        role="dialog"
        aria-modal="true"
        aria-label="Trợ lý AI vận hành SmartPark"
      >
        <header className="ai-drawer-header">
          <div>
            <strong>✦ Trợ lý AI SmartPark</strong>
            <small>{engineLabel}</small>
          </div>
          <div className="ai-drawer-actions">
            <button
              type="button"
              className="ai-icon-btn"
              title="Cuộc trò chuyện mới"
              onClick={() => {
                setInteractionId(null);
                setMessages([messages[0]]);
              }}
            >
              ↺
            </button>
            <button
              type="button"
              className="ai-icon-btn"
              aria-label="Đóng trợ lý AI"
              onClick={onClose}
            >
              ×
            </button>
          </div>
        </header>

        <div className="ai-quick-prompts">
          {QUICK_PROMPTS.map((q) => (
            <button
              key={q}
              type="button"
              disabled={busy || !online}
              onClick={() => void send(q)}
            >
              {q}
            </button>
          ))}
        </div>

        <div className="ai-messages" role="log" aria-live="polite">
          {messages.map((m) => (
            <div key={m.id} className={`ai-bubble ${m.role}`}>
              {m.text}
            </div>
          ))}
          {busy && (
            <div className="ai-bubble assistant ai-typing">
              Đang phân tích dữ liệu bãi đỗ…
            </div>
          )}
          <div ref={endRef} />
        </div>

        <form
          className="ai-input-row"
          onSubmit={(e) => {
            e.preventDefault();
            void send();
          }}
        >
          <input
            aria-label="Hỏi trợ lý AI"
            placeholder={
              online
                ? "Hỏi về doanh thu, chỗ trống, sự cố…"
                : "Cần kết nối mạng để dùng Trợ lý AI"
            }
            disabled={busy || !online}
            value={input}
            onChange={(e) => setInput(e.target.value)}
          />
          <Button type="submit" disabled={busy || !online || !input.trim()}>
            Gửi
          </Button>
        </form>
      </aside>
    </div>
  );
}
