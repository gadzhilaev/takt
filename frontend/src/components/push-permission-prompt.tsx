"use client";

import { AppIcon } from "@/components/ui/app-icon";
import { Button } from "@/components/ui/button";
import { setPushPromptNever, shouldShowPushPrompt } from "@/lib/push-prompt";
import { enableWebPush, getPushStatus } from "@/lib/web-push";
import { useEffect, useState } from "react";

export function PushPermissionPrompt() {
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    let active = true;
    const t = window.setTimeout(() => {
      void getPushStatus().then((status) => {
        if (active && shouldShowPushPrompt(status)) {
          if (status.permission === "denied") {
            setError("Уведомления заблокированы браузером. Разрешите их для этого сайта в настройках браузера, затем обновите страницу.");
          }
          setOpen(true);
        }
      }).catch(() => undefined);
    }, 600);
    return () => {
      active = false;
      window.clearTimeout(t);
    };
  }, []);

  async function onAllow() {
    if (typeof Notification !== "undefined" && Notification.permission === "denied") {
      setError("Уведомления заблокированы браузером. Разрешите их для этого сайта в настройках сайта браузера, затем обновите страницу.");
      return;
    }
    setBusy(true);
    setError("");
    try {
      const result = await enableWebPush();
      if (!result.ok) {
        setError(result.message);
        return;
      }
      setPushPromptNever();
      setOpen(false);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Не удалось подключить push-уведомления");
    } finally {
      setBusy(false);
    }
  }

  function onNotNow() {
    // Don't ask on every visit — can enable later in profile.
    setPushPromptNever();
    setOpen(false);
  }

  if (!open) return null;

  return (
    <div
      className="fixed bottom-4 right-4 z-[80] w-[calc(100%-2rem)] max-w-[360px]"
      role="dialog"
      aria-label="Браузерные уведомления"
    >
      <div className="rounded-[var(--radius-lg)] border border-hairline bg-[var(--surface)] p-4 shadow-[0_12px_40px_rgba(0,0,0,0.18)]">
        <div className="flex items-start gap-3">
          <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-[12px] bg-[var(--accent-soft)] text-[var(--accent)]">
            <AppIcon name="notifications" size={22} />
          </div>
          <div className="min-w-0 flex-1">
            <h2 className="text-sm font-semibold tracking-tight">Включить уведомления?</h2>
            <p className="mt-1 text-xs leading-relaxed text-muted">
              Сообщим о новых задачах, комментариях и изменениях в проектах.
            </p>
          </div>
          <button
            type="button"
            className="-mr-1 -mt-1 rounded p-1 text-muted hover:text-foreground"
            aria-label="Не сейчас"
            onClick={onNotNow}
          >
            <AppIcon name="close" size={16} />
          </button>
        </div>
        <div className="mt-3 flex flex-col gap-2">
          {error && (
            <p role="alert" className="text-xs leading-relaxed text-[var(--danger)]">
              {error}
            </p>
          )}
          {typeof Notification !== "undefined" && Notification.permission !== "denied" && (
            <Button type="button" size="sm" disabled={busy} onClick={() => void onAllow()}>
              {busy ? "Подключаем…" : "Включить уведомления"}
            </Button>
          )}
          <Button type="button" size="sm" variant="ghost" disabled={busy} onClick={onNotNow}>
            Не сейчас
          </Button>
        </div>
      </div>
    </div>
  );
}
