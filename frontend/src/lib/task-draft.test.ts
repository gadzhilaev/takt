import { expect, it, vi } from "vitest";
import { conflicts, mergeDraft, resolveField, fields, changes, readDraft } from "./task-draft";

it("keeps the original version and submits only the user's edits", () => {
  const base = fields({ title: "A", description: null, status_id: "s", priority: "low", due_date: "2026-12-01", assignees: [] });
  const d = { key: "user:task", version: "v1", base, values: { ...base, title: " B ", due_date: null } };
  vi.stubGlobal("sessionStorage", { getItem: () => JSON.stringify(d) });
  try {
    expect(readDraft("other:task")).toBeNull();
    expect(readDraft(d.key)?.version).toBe("v1");
    expect(changes(d)).toEqual({ title: "B", due_date: null });
    expect(changes({ ...d, values: base })).toEqual({});
  } finally { vi.unstubAllGlobals(); }
});

it("requires a decision only for overlapping edits and preserves server-only changes", () => {
  const base = {title:"A", description:"", status_id:"s1", priority:"medium",
    due_date:"2026-01-01T10:00:00Z", assignee_ids:["a","b"]};
  const d = {key:"x", version:"v1", base, values:{...base,title:"Mine",description:"new",assignee_ids:["b","a"]}};
  const latest = {...base,title:"Theirs",status_id:"s2",due_date:"2026-01-01T13:00:00+03:00",assignee_ids:["c"]};
  expect(conflicts(d,latest)).toEqual(["title"]);
  expect(() => mergeDraft(d,latest,"v2")).toThrow();
  for (const mine of [true,false]) {
    const merged = mergeDraft(resolveField(d,latest,"title",mine),latest,"v2");
    expect(merged.values).toEqual({...latest,title:mine?"Mine":"Theirs",description:"new"});
    expect(merged.version).toBe("v2");
    expect(changes(merged)).toEqual(mine ? {title:"Mine",description:"new"} : {description:"new"});
  }
});
