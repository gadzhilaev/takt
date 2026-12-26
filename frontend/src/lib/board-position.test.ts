import { describe, expect, it } from "vitest";
import { midPosition } from "./board-position";

describe("порядок карточек на доске", () => {
  it.each([-4096, -1024, -0.5, 0, 0.5, 1024])("ставит карточку перед %s", (head) => {
    expect(midPosition(undefined, head)).toBe(head - 1024);
  });

  it("сохраняет порядок при повторных переносах в начало", () => {
    let head = midPosition();
    for (let i = 0; i < 10; i++) {
      const next = midPosition(undefined, head);
      expect(next).toBeLessThan(head);
      head = next;
    }
  });

  it("ставит карточку в промежуток и в конец", () => {
    expect(midPosition(-2048, -1024)).toBe(-1536);
    expect(midPosition(-1024, 1024)).toBe(0);
    expect(midPosition(1024)).toBe(2048);
  });
});
