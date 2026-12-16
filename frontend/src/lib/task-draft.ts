import type { Task } from "./types";

export function fields(t: Pick<Task, "title" | "description" | "assignees" | "priority" | "status_id" | "due_date">) {
  return {
    title: t.title, description: t.description ?? "", status_id: t.status_id,
    priority: t.priority as string, due_date: t.due_date,
    assignee_ids: t.assignees.map(a => a.id),
  };
}
export type Fields = ReturnType<typeof fields>;
export type Draft = { key: string; version: string; base: Fields; values: Fields };

export function changes(d: Draft) {
  const values = { ...d.values, title: d.values.title.trim() };
  return Object.fromEntries(Object.entries(values).filter(([k, v]) =>
    comparable(k as keyof Fields, v) !== comparable(k as keyof Fields, d.base[k as keyof Fields])));
}

export function readDraft(key: string): Draft | null {
  try {
    const d = JSON.parse(sessionStorage.getItem(key) ?? "null");
    if (d?.key === key && typeof d.version === "string" && [d.base, d.values].every(v =>
      typeof v?.title === "string" && typeof v.description === "string" &&
      typeof v.priority === "string" && typeof v.status_id === "string" &&
      Array.isArray(v.assignee_ids) && v.assignee_ids.every((id: unknown) => typeof id === "string") &&
      (v.due_date === null || typeof v.due_date === "string"))) return d;
  } catch { /* Private browsing may disable storage. */ }
  return null;
}

export const fieldNames: Record<keyof Fields, string> = {
  title: "Название", description: "Описание", priority: "Срочность",
  status_id: "Статус", due_date: "Срок", assignee_ids: "Исполнители",
};

function comparable(key: keyof Fields, value: Fields[keyof Fields]) {
  if (Array.isArray(value)) return JSON.stringify([...value].sort());
  if (key === "due_date" && value) return Date.parse(value);
  return value;
}

export function conflicts(draft: Draft, latest: Fields) {
  return (Object.keys(fieldNames) as (keyof Fields)[]).filter(key => {
    const base = comparable(key, draft.base[key]);
    const server = comparable(key, latest[key]);
    const mine = comparable(key, draft.values[key]);
    return mine !== base && server !== base && mine !== server;
  });
}

export function resolveField(draft: Draft, latest: Fields, key: keyof Fields, mine: boolean): Draft {
  return {
    ...draft,
    base: { ...draft.base, [key]: latest[key] },
    values: mine ? draft.values : { ...draft.values, [key]: latest[key] },
  };
}

export function mergeDraft(draft: Draft, latest: Fields, version: string): Draft {
  if (conflicts(draft, latest).length) throw new Error("Сначала выберите значения спорных полей");
  return { key: draft.key, base: latest, version, values: { ...latest, ...changes(draft) } };
}
