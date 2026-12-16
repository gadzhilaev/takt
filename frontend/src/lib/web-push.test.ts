import { afterEach, expect, it, vi } from "vitest";
import { api } from "./api";
import { disableWebPush, enableWebPush, getPushStatus, webPushDisabled } from "./web-push";

vi.mock("./api", () => ({ api: vi.fn() }));
afterEach(() => {
  vi.unstubAllGlobals();
  vi.resetAllMocks();
});

function browser() {
  const storage = new Map<string, string>();
  vi.stubGlobal("localStorage", {
    getItem: (key: string) => storage.get(key),
    setItem: (key: string, value: string) => storage.set(key, value),
    removeItem: (key: string) => storage.delete(key),
  });
  const sub = { endpoint: "test", unsubscribe: vi.fn(), toJSON: () => ({ endpoint: "test" }) };
  const reg = { pushManager: { getSubscription: async () => sub } };
  vi.stubGlobal("navigator", { serviceWorker: {
    getRegistration: async () => reg, register: async () => reg, ready: Promise.resolve(reg),
  } });
  vi.stubGlobal("window", globalThis);
  vi.stubGlobal("PushManager", {});
  vi.stubGlobal("Notification", { permission: "granted" });
  return sub;
}

it("respects opt-out on remount and allows explicit opt-in", async () => {
  const sub = browser();
  vi.mocked(api).mockRejectedValueOnce(new Error("offline"));
  await disableWebPush();
  expect(sub.unsubscribe).toHaveBeenCalledOnce();
  expect(webPushDisabled()).toBe(true);
  expect((await enableWebPush(true)).ok).toBe(false);
  expect(api).toHaveBeenCalledTimes(1);
  vi.mocked(api).mockResolvedValueOnce({ configured: true, public_key: "test" });
  expect((await enableWebPush()).ok).toBe(true);
  expect(webPushDisabled()).toBe(false);
});

it("does not mistake a local subscription for a registered session", async () => {
  browser();
  vi.mocked(api).mockResolvedValueOnce({ configured: true, public_key: "test" })
    .mockResolvedValueOnce({ subscribed: false });
  expect((await getPushStatus()).subscribed).toBe(false);
});

it("replaces a subscription bound to a previous server key", async () => {
  const sub = browser();
  Object.assign(sub, { options: { applicationServerKey: new Uint8Array([0]).buffer } });
  sub.unsubscribe.mockResolvedValue(true);
  const reg = await navigator.serviceWorker.getRegistration();
  const subscribe = vi.fn().mockResolvedValue({ toJSON: () => ({ endpoint: "new" }) });
  Object.assign(reg!.pushManager, { subscribe });
  vi.mocked(api).mockResolvedValueOnce({ configured: true, public_key: "AQ" });
  expect((await enableWebPush()).ok).toBe(true);
  expect(sub.unsubscribe).toHaveBeenCalledOnce();
  expect(subscribe).toHaveBeenCalledOnce();
  expect(api).toHaveBeenLastCalledWith("/api/v1/notifications/push/subscribe",
    expect.objectContaining({json: expect.objectContaining({endpoint: "new"})}));
});

it("does not leave the profile locked while push service hangs", async () => {
  browser();
  const reg = await navigator.serviceWorker.getRegistration();
  Object.assign(reg!.pushManager, { getSubscription: () => new Promise(() => {}) });
  vi.mocked(api).mockResolvedValueOnce({ configured: true, public_key: "AQ" });
  vi.useFakeTimers();
  try {
    const result = expect(enableWebPush()).rejects.toThrow("Браузер не ответил");
    await vi.advanceTimersByTimeAsync(12001);
    await result;
    expect(vi.getTimerCount()).toBe(0);
  } finally {
    vi.useRealTimers();
  }
});

it("requests permission directly in the click handler before network calls", async () => {
  browser();
  const requestPermission = vi.fn().mockResolvedValue("denied");
  vi.stubGlobal("Notification", { permission: "default", requestPermission });
  const result = enableWebPush();
  expect(requestPermission).toHaveBeenCalledOnce();
  expect((await result).ok).toBe(false);
  expect(api).not.toHaveBeenCalled();
});
