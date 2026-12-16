export type NewTaskDraft = {
  title: string;
  description: string;
  assigneeIds: string[];
  priority: "medium" | "high" | "urgent";
  dueIso: string | null;
  requestId: string | null;
  createdId: string | null;
};

const STORAGE_PREFIX = "takt:new-task-draft:v1:";

export function newTaskDraftKey(userId: string, projectId: string, statusId: string) {
  return `${STORAGE_PREFIX}${encodeURIComponent(userId)}:${encodeURIComponent(projectId)}:${encodeURIComponent(statusId)}`;
}

export function readNewTaskDraft(key: string): NewTaskDraft | null {
  try {
    const value = JSON.parse(localStorage.getItem(key) ?? "null");
    if (!value || typeof value !== "object" ||
      typeof value.title !== "string" || typeof value.description !== "string" ||
      !Array.isArray(value.assigneeIds) || !value.assigneeIds.every((id: unknown) => typeof id === "string") ||
      !["medium", "high", "urgent"].includes(value.priority) ||
      !(value.dueIso === null || typeof value.dueIso === "string") ||
      !(value.requestId === null || typeof value.requestId === "string") ||
      !(value.createdId === null || typeof value.createdId === "string")) return null;
    return value as NewTaskDraft;
  } catch { return null; }
}

export function writeNewTaskDraft(key: string, draft: NewTaskDraft) {
  try { localStorage.setItem(key, JSON.stringify(draft)); } catch { /* Storage can be unavailable. */ }
}

export function clearNewTaskDraft(key: string) {
  try { localStorage.removeItem(key); } catch { /* Storage can be unavailable. */ }
}
