import { api } from "@/lib/api";

const DISABLED = "takt.webPush.disabled";

export function webPushDisabled() {
  try {
    return localStorage.getItem(DISABLED) === "1";
  } catch {
    return true;
  }
}

function urlBase64ToUint8Array(base64String: string) {
  const padding = "=".repeat((4 - (base64String.length % 4)) % 4);
  const base64 = (base64String + padding).replace(/-/g, "+").replace(/_/g, "/");
  const raw = atob(base64);
  const out = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
  return out;
}

async function withDeadline<T>(promise: Promise<T>, message: string, ms = 12000): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([promise, new Promise<never>((_, reject) => {
      timer = setTimeout(() => reject(new Error(message)), ms);
    })]);
  } finally {
    clearTimeout(timer);
  }
}

export async function getPushStatus(): Promise<{
  supported: boolean;
  permission: NotificationPermission | "unsupported";
  configured: boolean;
  subscribed: boolean;
}> {
  if (
    typeof window === "undefined" ||
    !("Notification" in window) ||
    !("serviceWorker" in navigator) ||
    !("PushManager" in window)
  ) {
    return { supported: false, permission: "unsupported", configured: false, subscribed: false };
  }
  let configured = false;
  try {
    const res = await api<{ public_key: string | null; configured: boolean }>(
      "/api/v1/notifications/push/vapid-public-key"
    );
    configured = !!res.configured && !!res.public_key;
  } catch {
    configured = false;
  }
  const permission = Notification.permission;
  let subscribed = false;
  if (permission === "granted") {
    try {
      const reg = await navigator.serviceWorker.getRegistration();
      const sub = reg && await withDeadline(reg.pushManager.getSubscription(), "Нет ответа от браузера", 3000);
      if (sub) {
        const state = await api<{ subscribed: boolean }>("/api/v1/notifications/push/status");
        subscribed = state.subscribed;
      }
    } catch {
      subscribed = false;
    }
  }
  return { supported: true, permission, configured, subscribed };
}

export async function enableWebPush(automatic = false): Promise<{ ok: boolean; message: string }> {
  if (!("Notification" in window) || !("serviceWorker" in navigator) || !("PushManager" in window)) {
    return { ok: false, message: "Браузер не поддерживает Web Push" };
  }
  if (automatic && (webPushDisabled() || Notification.permission !== "granted")) {
    return { ok: false, message: "Автоматическое включение отключено" };
  }
  // Keep the user gesture until the browser has received the permission request.
  const permission = Notification.permission === "default"
    ? await withDeadline(Notification.requestPermission(), "Подтвердите уведомления в настройках сайта и повторите.", 30000)
    : Notification.permission;
  if (permission !== "granted") {
    return { ok: false, message: "Разрешите уведомления для этого сайта в настройках браузера." };
  }
  if (!automatic) localStorage.removeItem(DISABLED);
  const meta = await api<{ public_key: string | null; configured: boolean }>(
    "/api/v1/notifications/push/vapid-public-key"
  );
  if (!meta.configured || !meta.public_key) {
    return {
      ok: false,
      message: "Браузерные push пока недоступны. In-app уведомления работают как обычно.",
    };
  }
  const pending = "Браузер не ответил. Пока Takt открыт, новые уведомления появятся в приложении. Повторите подключение позже.";
  const reg = await withDeadline(navigator.serviceWorker.register("/sw.js"), pending);
  await withDeadline(navigator.serviceWorker.ready, pending);
  let sub = await withDeadline(reg.pushManager.getSubscription(), pending);
  const previousKey = sub?.options?.applicationServerKey;
  if (sub && previousKey) {
    const expected = urlBase64ToUint8Array(meta.public_key);
    const previous = new Uint8Array(previousKey);
    if (previous.length !== expected.length || previous.some((v, i) => v !== expected[i])) {
      if (!(await sub.unsubscribe())) {
        return { ok: false, message: "Не удалось обновить подписку браузера" };
      }
      sub = null;
    }
  }
  if (!sub) {
    sub = await withDeadline(reg.pushManager.subscribe({
      userVisibleOnly: true,
      applicationServerKey: urlBase64ToUint8Array(meta.public_key),
    }), pending);
  }
  const json = sub.toJSON();
  let lastError: unknown;
  // Registration is idempotent server-side. Retry transient network/server errors
  // so a granted browser permission is recovered without another user gesture.
  for (let attempt = 0; attempt < 3; attempt++) {
    if (automatic && webPushDisabled()) return { ok: false, message: "Уведомления отключены" };
    try {
      await api("/api/v1/notifications/push/subscribe", {
        method: "POST",
        json: {
          endpoint: json.endpoint,
          keys: json.keys,
          user_agent: navigator.userAgent,
        },
      });
      return { ok: true, message: "Уведомления включены" };
    } catch (error) {
      lastError = error;
      if (attempt < 2) await new Promise((resolve) => window.setTimeout(resolve, 500 * (attempt + 1)));
    }
  }
  throw lastError instanceof Error ? lastError : new Error("Не удалось сохранить подписку на уведомления");
}

export async function disableWebPush(): Promise<void> {
  localStorage.setItem(DISABLED, "1");
  const reg = await navigator.serviceWorker.getRegistration();
  const sub = await reg?.pushManager.getSubscription();
  if (sub) {
    // Cancel at the browser first so an offline API cannot keep delivering pushes.
    await sub.unsubscribe();
    await api("/api/v1/notifications/push/unsubscribe", {
      method: "POST",
      json: { endpoint: sub.endpoint },
    }).catch(() => undefined);
  }
}
