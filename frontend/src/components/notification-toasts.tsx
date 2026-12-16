"use client";

import { AppIcon } from "@/components/ui/app-icon";
import { api } from "@/lib/api";
import { notificationCardModel } from "@/lib/notification-display";
import type { NotificationItem } from "@/lib/types";
import { enableWebPush, getPushStatus, webPushDisabled } from "@/lib/web-push";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { cn } from "@/lib/utils";

const SEEN_STORAGE_KEY = "takt.notifications.seenToastIds";
const SEEN_CAP = 200;

type ToastItem = {
  id: string;
  title: string;
  body: string;
  projectId: string | null;
  taskId: string | null;
  kind?: string;
};

function loadSeenIds(): Set<string> {
  if (typeof window === "undefined") return new Set();
  try {
    const raw = sessionStorage.getItem(SEEN_STORAGE_KEY);
    if (!raw) return new Set();
    const parsed = JSON.parse(raw) as unknown;
    if (!Array.isArray(parsed)) return new Set();
    return new Set(parsed.filter((x): x is string => typeof x === "string"));
  } catch {
    return new Set();
  }
}

function persistSeenIds(ids: Set<string>) {
  if (typeof window === "undefined") return;
  try {
    const list = Array.from(ids);
    const trimmed = list.length > SEEN_CAP ? list.slice(list.length - SEEN_CAP) : list;
    sessionStorage.setItem(SEEN_STORAGE_KEY, JSON.stringify(trimmed));
  } catch {
    /* ignore quota / private mode */
  }
}

async function showBrowserNotification(n: NotificationItem, toast: ToastItem) {
  if (typeof window === "undefined" || !("Notification" in window)) return;
  if (webPushDisabled() || Notification.permission !== "granted") return;
  try {
    // When Web Push is active the service worker already presents the notification.
    if ("serviceWorker" in navigator && "PushManager" in window) {
      const status = await getPushStatus();
      if (status.subscribed || webPushDisabled()) return;
    }
    const note = new Notification(toast.title, {
      body: toast.body || undefined,
      tag: `takt-${n.id}`,
      icon: "/favicon.svg",
    });
    note.onclick = () => {
      window.focus();
      note.close();
      if (n.kind === "rhythm_checkin") {
        window.location.href = "/app/checkin";
      } else if (n.kind === "digest" && n.project_id) {
        window.location.href = `/app/projects/${n.project_id}?view=digest`;
      } else if (n.project_id && n.task_id) {
        window.location.href = `/app/projects/${n.project_id}?task=${n.task_id}`;
      } else if (n.project_id) {
        window.location.href = `/app/projects/${n.project_id}`;
      }
    };
  } catch {
    /* ignore */
  }
}

function toastFromNotification(n: NotificationItem): ToastItem {
  const card = notificationCardModel(n);
  // Mobile toast: title = task name, body = «X назначила…» + project.
  const title = card.subject || card.kindLabel || "Уведомление";
  const body = [card.detail, card.project].filter(Boolean).join("\n");
  return {
    id: n.id,
    title,
    body,
    projectId: n.project_id,
    taskId: n.task_id,
    kind: n.kind,
  };
}

export function NotificationToasts() {
  const router = useRouter();
  const qc = useQueryClient();
  /** null until first successful notifications fetch — avoids toasting history on reload. */
  const seenIds = useRef<Set<string> | null>(null);
  const [toasts, setToasts] = useState<ToastItem[]>([]);

  const { data, isSuccess } = useQuery({
    queryKey: ["notifications", 30],
    queryFn: () =>
      api<{ items: NotificationItem[]; unread: number }>("/api/v1/notifications?page_size=30"),
    staleTime: 8_000,
    refetchInterval: 20_000,
    refetchOnWindowFocus: true,
  });

  useEffect(() => {
    let busy = false;
    let disposed = false;
    const sync = async () => {
      if (busy || disposed || document.hidden || webPushDisabled()) return;
      busy = true;
      try {
        const status = await getPushStatus();
        if (!disposed && !status.subscribed && status.configured && status.permission === "granted") {
          await enableWebPush(true);
        }
      } catch {
        // Retry on reconnect or when returning from browser settings.
      } finally {
        busy = false;
      }
    };
    void sync();
    window.addEventListener("online", sync);
    window.addEventListener("focus", sync);
    document.addEventListener("visibilitychange", sync);
    return () => {
      disposed = true;
      window.removeEventListener("online", sync);
      window.removeEventListener("focus", sync);
      document.removeEventListener("visibilitychange", sync);
    };
  }, []);

  useEffect(() => {
    if (!isSuccess || !data) return;
    const items = data.items ?? [];

    if (seenIds.current == null) {
      const persisted = loadSeenIds();
      for (const n of items) persisted.add(n.id);
      seenIds.current = persisted;
      persistSeenIds(persisted);
      return;
    }

    // Only toast unread that we have not already shown this session.
    const fresh = items.filter((n) => !n.is_read && !seenIds.current!.has(n.id));
    if (!fresh.length) {
      for (const n of items) seenIds.current.add(n.id);
      persistSeenIds(seenIds.current);
      return;
    }
    for (const n of items) seenIds.current.add(n.id);
    persistSeenIds(seenIds.current);

    const incoming = [...fresh].reverse();
    for (const n of incoming) {
      const toast = toastFromNotification(n);
      void showBrowserNotification(n, toast);
      setToasts((prev) => [toast, ...prev].slice(0, 4));
      window.setTimeout(() => {
        setToasts((prev) => prev.filter((t) => t.id !== toast.id));
      }, 6500);
    }
  }, [data, isSuccess]);

  async function openToast(t: ToastItem) {
    try {
      await api(`/api/v1/notifications/${t.id}/read`, { method: "POST" });
      qc.invalidateQueries({ queryKey: ["notifications"] });
    } catch {
      /* ignore */
    }
    setToasts((prev) => prev.filter((x) => x.id !== t.id));
    if (t.kind === "digest" && t.projectId) {
      router.push(`/app/projects/${t.projectId}?view=digest`);
    } else if (t.kind === "rhythm_checkin") {
      qc.invalidateQueries({ queryKey: ["rhythm", "current"] });
      router.push("/app/checkin");
    } else if (t.projectId && t.taskId) router.push(`/app/projects/${t.projectId}?task=${t.taskId}`);
    else if (t.projectId) router.push(`/app/projects/${t.projectId}`);
  }

  if (!toasts.length) return null;

  return (
    <div
      className="pointer-events-none fixed inset-x-0 bottom-0 z-[90] flex flex-col items-center gap-2 p-3 pb-[max(0.75rem,env(safe-area-inset-bottom))] sm:items-end sm:p-4"
      aria-live="polite"
    >
      {toasts.map((t) => (
        <button
          key={t.id}
          type="button"
          onClick={() => void openToast(t)}
          className={cn(
            "pointer-events-auto flex w-full max-w-md items-start gap-2.5 rounded-[var(--radius-lg)] border border-hairline",
            "bg-[var(--surface)] px-3 py-3 text-left shadow-md transition hover:border-[var(--accent)]",
            "animate-in slide-in-from-bottom-2 fade-in duration-200"
          )}
        >
          <span className="mt-0.5 flex h-9 w-9 shrink-0 items-center justify-center rounded-[10px] bg-[color-mix(in_srgb,var(--accent)_12%,transparent)] text-[var(--accent)]">
            <AppIcon name="notifications" size={18} />
          </span>
          <span className="min-w-0 flex-1">
            <span className="block text-[13px] font-semibold leading-snug text-foreground">{t.title}</span>
            {t.body ? (
              <span className="mt-0.5 block whitespace-pre-line text-xs leading-snug text-muted line-clamp-3">
                {t.body}
              </span>
            ) : null}
          </span>
          <span
            role="presentation"
            className="shrink-0 rounded p-1 text-muted hover:bg-[var(--surface-2)]"
            onClick={(e) => {
              e.stopPropagation();
              setToasts((prev) => prev.filter((x) => x.id !== t.id));
            }}
          >
            <AppIcon name="close" size={14} />
          </span>
        </button>
      ))}
    </div>
  );
}
