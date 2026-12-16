import { expect, it, vi } from "vitest";
import { clearNewTaskDraft, newTaskDraftKey, readNewTaskDraft, writeNewTaskDraft } from "./new-task-draft";

it("scopes persisted drafts by user, project, and column and preserves retry identifiers", () => {
  const key = newTaskDraftKey("u1", "p1", "s1");
  const draft = { title: " Draft ", description: "Details", assigneeIds: ["u2"], priority: "high" as const,
    dueIso: null, requestId: "request-1", createdId: "task-1" };
  const storage = new Map<string, string>();
  vi.stubGlobal("localStorage", { getItem: (k: string) => storage.get(k) ?? null,
    setItem: (k: string, v: string) => storage.set(k, v), removeItem: (k: string) => storage.delete(k) });
  try {
    writeNewTaskDraft(key, draft);
    expect(readNewTaskDraft(key)).toEqual(draft);
    expect(readNewTaskDraft(newTaskDraftKey("u2", "p1", "s1"))).toBeNull();
    expect(readNewTaskDraft(newTaskDraftKey("u1", "p1", "s2"))).toBeNull();
    clearNewTaskDraft(key);
    expect(readNewTaskDraft(key)).toBeNull();
  } finally { vi.unstubAllGlobals(); }
});

it("ignores malformed storage", () => {
  vi.stubGlobal("localStorage", { getItem: () => "{bad" });
  try { expect(readNewTaskDraft("key")).toBeNull(); } finally { vi.unstubAllGlobals(); }
});
