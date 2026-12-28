import Foundation

/// A move owns a single displayed row, never the entire board.
public struct BoardMove {
  public typealias Rows = [String: [TaskRecord]]
  public let original: TaskRecord
  public let proposed: TaskRecord
  private let source: Int
  private let target: Int

  public static func position(before: Double?, after: Double?) -> Double {
    switch (before, after) {
    case (nil, nil): return 0
    case (nil, let end?): return end - 1024
    case (let start?, nil): return start + 1024
    case (let start?, let end?): return start == end ? start - 1024 : start / 2 + end / 2
    }
  }

  /// The destination slot is counted after removing the dragged row.
  public init?(
    task: TaskRecord, column: String, slot: Int, rows: Rows, totals: [String: Int]
  ) {
    guard !task.updatedAt.isEmpty, let origin = rows[task.statusId],
      let index = origin.firstIndex(where: { $0.id == task.id }),
      origin[index].updatedAt == task.updatedAt, let destination = rows[column],
      let total = totals[column], totals[task.statusId] != nil,
      destination.allSatisfy({ $0.projectId == task.projectId && $0.statusId == column })
    else { return nil }
    let peers = destination.filter { $0.id != task.id }
    guard (0...peers.count).contains(slot),
      column != task.statusId || index != slot,
      column == task.statusId || peers.count == destination.count,
      // In a paginated column the first unseen neighbour may be arbitrarily
      // close. Never move past that neighbour based on an invented gap.
      slot < peers.count || destination.count >= total
    else { return nil }
    let position = Self.position(
      before: slot == 0 ? nil : peers[slot - 1].position,
      after: slot == peers.count ? nil : peers[slot].position)
    guard position.isFinite else { return nil }
    original = task
    source = index
    target = slot
    var next = task
    next.statusId = column
    next.position = position
    proposed = next
  }

  @discardableResult
  public func apply(to rows: inout Rows, totals: inout [String: Int]) -> Bool {
    relocate(original, to: proposed, slot: target, rows: &rows, totals: &totals)
  }

  @discardableResult
  public func rollback(in rows: inout Rows, totals: inout [String: Int]) -> Bool {
    relocate(proposed, to: original, slot: source, rows: &rows, totals: &totals)
  }

  private func relocate(
    _ from: TaskRecord, to: TaskRecord, slot: Int, rows: inout Rows, totals: inout [String: Int]
  ) -> Bool {
    guard
      let index = rows[from.statusId]?.firstIndex(where: {
        $0.id == from.id && $0.updatedAt == from.updatedAt && $0.position == from.position
      }), rows[to.statusId] != nil, let old = totals[from.statusId], old > 0,
      let new = totals[to.statusId],
      from.statusId == to.statusId
        || rows[to.statusId]?.contains(where: { $0.id == from.id }) == false
    else { return false }
    rows[from.statusId]?.remove(at: index)
    let insertion = min(slot, rows[to.statusId]?.count ?? 0)
    rows[to.statusId]?.insert(to, at: insertion)
    if from.statusId != to.statusId {
      totals[from.statusId] = old - 1
      totals[to.statusId] = new + 1
    }
    return true
  }
}
