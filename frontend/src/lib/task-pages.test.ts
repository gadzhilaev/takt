import { expect, it, vi } from "vitest";
import { api } from "./api";
import { loadTaskPages } from "./task-pages";

vi.mock("./api", () => ({ api: vi.fn() }));

it("loads beyond 1000 tasks and retains the assignee filter", async () => {
  const items = Array.from({ length: 1000 }, (_, i) => ({ id: String(i) }));
  vi.mocked(api)
    .mockResolvedValueOnce({ items, total: 1001, page_size: 1000 })
    .mockResolvedValueOnce({ items: [{ id: "last" }], total: 1001, page_size: 1000 });
  const result = await loadTaskPages("project", "user");
  expect(result.items).toHaveLength(1001);
  expect(api).toHaveBeenLastCalledWith(expect.stringContaining("assignee_id=user&page=2"));
});
