import { useEffect, useRef, useState } from "react";
import { useNavigate } from "react-router-dom";
import { answerAdminAiQuestion, type AdminAiReply } from "../data/local-ai";
import { useAdmin } from "../data/store";
import { Button } from "./ui";

type ChatTurn =
  | { id: string; role: "user"; text: string }
  | { id: string; role: "ai"; reply: AdminAiReply };

const STARTER_PROMPTS = [
  "Doanh thu hôm nay bao nhiêu?",
  "Có sự cố nào chưa xử lý?",
  "Bãi nào đang gần đầy chỗ?",
  "Tổng quan vận hành hôm nay",
];

export function AdminAiAssistant({
  open,
  onClose,
}: {
  open: boolean;
  onClose: () => void;
}) {
  const { data } = useAdmin();
  const navigate = useNavigate();
  const [input, setInput] = useState("");
  const [turns, setTurns] = useState<ChatTurn[]>(() => [
    {
      id: "welcome",
      role: "ai",
      reply: answerAdminAiQuestion("Tổng quan vận hành hôm nay", data),
    },
  ]);
  const listRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") onClose();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open, onClose]);

  useEffect(() => {
    if (open && listRef.current) {
      listRef.current.scrollTop = listRef.current.scrollHeight;
    }
  }, [turns, open]);

  function ask(question: string) {
    const trimmed = question.trim();
    if (!trimmed) return;
    const reply = answerAdminAiQuestion(trimmed, data);
    setTurns((prev) => [
      ...prev,
      { id: `u-${Date.now()}`, role: "user", text: trimmed },
      { id: `a-${Date.now() + 1}`, role: "ai", reply },
    ]);
    setInput("");
  }

  if (!open) return null;

  return (
    <div
      className="ai-drawer-backdrop"
      role="dialog"
      aria-modal="true"
      aria-label="Trợ lý AI Admin SmartPark"
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <aside className="ai-drawer">
        <header className="ai-drawer-head">
          <div>
            <h2>Trợ lý AI Quản trị</h2>
            <p className="muted-sm">Chạy trực tiếp trên máy · Không cần API key</p>
          </div>
          <div className="ai-drawer-actions">
            <button
              type="button"
              className="text-link"
              onClick={() =>
                setTurns([
                  {
                    id: `reset-${Date.now()}`,
                    role: "ai",
                    reply: answerAdminAiQuestion("Tổng quan vận hành hôm nay", data),
                  },
                ])
              }
            >
              Làm mới
            </button>
            <button
              type="button"
              className="icon-btn"
              aria-label="Đóng trợ lý AI"
              onClick={onClose}
            >
              ×
            </button>
          </div>
        </header>

        <div className="ai-quick-prompts">
          {STARTER_PROMPTS.map((prompt) => (
            <button
              key={prompt}
              type="button"
              className="quick-chip"
              onClick={() => ask(prompt)}
            >
              {prompt}
            </button>
          ))}
        </div>

        <div className="ai-messages" ref={listRef}>
          {turns.map((turn) =>
            turn.role === "user" ? (
              <div key={turn.id} className="ai-msg is-user">
                {turn.text}
              </div>
            ) : (
              <div key={turn.id} className="ai-msg is-ai">
                <strong>{turn.reply.title}</strong>
                <p>{turn.reply.answer}</p>
                {turn.reply.metrics.length > 0 && (
                  <div className="ai-metrics-row">
                    {turn.reply.metrics.map((m) => (
                      <div key={m.label} className="ai-mini-metric">
                        <span>{m.label}</span>
                        <b>{m.value}</b>
                      </div>
                    ))}
                  </div>
                )}
                {turn.reply.bullets.length > 0 && (
                  <ul className="ai-bullets">
                    {turn.reply.bullets.map((b, idx) => (
                      <li key={idx}>{b}</li>
                    ))}
                  </ul>
                )}
                {turn.reply.links.length > 0 && (
                  <div className="ai-link-row">
                    {turn.reply.links.map((l) => (
                      <button
                        key={l.path}
                        type="button"
                        className="ai-nav-pill"
                        onClick={() => {
                          navigate(l.path);
                          onClose();
                        }}
                      >
                        {l.label} →
                      </button>
                    ))}
                  </div>
                )}
              </div>
            ),
          )}
        </div>

        <form
          className="ai-input-bar"
          onSubmit={(e) => {
            e.preventDefault();
            ask(input);
          }}
        >
          <input
            type="text"
            value={input}
            onChange={(e) => setInput(e.target.value)}
            placeholder="Hỏi nhanh doanh thu, sự cố, công suất bãi..."
            aria-label="Nhập câu hỏi cho trợ lý AI"
          />
          {input && (
            <button
              type="button"
              className="icon-clear-btn"
              aria-label="Xóa câu hỏi"
              onClick={() => setInput("")}
            >
              ×
            </button>
          )}
          <Button type="submit">Hỏi AI</Button>
        </form>
      </aside>
    </div>
  );
}
