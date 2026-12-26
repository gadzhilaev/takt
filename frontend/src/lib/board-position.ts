const gap = 1024;

/** The board sorts by ascending position. A non-empty column can start below zero. */
export function midPosition(before?: number, after?: number): number {
  if (before == null) return after == null ? 0 : after - gap;
  if (after == null) return before + gap;
  if (before === after) return before - gap;
  return before / 2 + after / 2;
}
