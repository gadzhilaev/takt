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
