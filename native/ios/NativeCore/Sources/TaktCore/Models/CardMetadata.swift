import Foundation

/// Local-time presentation for a board card. Parse timestamps once per snapshot.
public struct CardMetadata {
  public let blocked: Bool
  public let reason: String?
  public let due: Date?
  public let done: Bool
  private let start: Date?
  private let finish: Date?

  public init(_ task: TaskRecord, done: Bool) {
    self.done = done
    blocked = !done && task.blockedAt != nil
    let text = task.blockedReason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    reason = blocked && !text.isEmpty ? text : nil
    due = TaktDate.parse(task.dueDate)
    let fallback = task.statusEnteredAt ?? task.updatedAt
    start = TaktDate.parse(task.createdAt ?? (done ? nil : fallback))
    finish = done ? TaktDate.parse(task.closedAt ?? fallback) : nil
  }

  public static func duration(_ elapsed: TimeInterval) -> String {
    let minutes = max(0, Int(elapsed / 60))
    if minutes == 0 { return "сейчас" }
    if minutes < 60 { return "\(minutes) мин." }
    let hours = minutes / 60
    let days = hours / 24
    let (main, unit, remainder, next) =
      days >= 7
      ? (days / 7, "нед.", days % 7, "д.")
      : days > 0
        ? (days, "д.", hours % 24, "ч.")
        : (hours, "ч.", minutes % 60, "мин.")
    return "\(main) \(unit)" + (remainder == 0 ? "" : ", \(remainder) \(next)")
  }

  public func elapsed(at now: Date) -> String? {
    guard let start, let end = done ? finish : now else { return nil }
    return Self.duration(end.timeIntervalSince(start))
  }

  public func overdue(at now: Date) -> Bool { !done && (due.map { $0 < now } ?? false) }

  public func deadline(at now: Date, calendar: Calendar = .current) -> String? {
    guard let due else { return nil }
    if !done {
      let remaining = Self.duration(abs(due.timeIntervalSince(now)))
      return overdue(at: now) ? "просрочено " + remaining : "до сдачи " + remaining
    }
    let days = calendar.dateComponents(
      [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)
    ).day
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: due)
    let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    if days == 0 { return "сегодня " + time }
    if days == 1 { return "завтра " + time }
    if days == -1 { return "вчера " + time }
    let year = parts.year == calendar.component(.year, from: now) ? "" : ".\(parts.year ?? 0)"
    return String(format: "%02d.%02d", parts.day ?? 0, parts.month ?? 0) + year + " " + time
  }
}
