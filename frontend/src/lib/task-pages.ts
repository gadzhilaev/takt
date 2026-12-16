import { api } from "@/lib/api";
import type { Task } from "@/lib/types";

export async function loadTaskPages(projectId: string, assigneeId?: string) {
  const params = new URLSearchParams({ project_id: projectId, page_size: "1000" });
  if (assigneeId) params.set("assignee_id", assigneeId);
  const items = new Map<string, Task>();
  for (let page = 1; ; page++) {
    params.set("page", String(page));
    const result = await api<{ items: Task[]; total: number; page_size: number }>(
      `/api/v1/tasks?${params}`
    );
    for (const task of result.items) items.set(task.id, task);
    if (!result.items.length || page * result.page_size >= result.total) break;
  }
  return { items: Array.from(items.values()) };
}
