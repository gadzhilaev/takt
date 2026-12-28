import Foundation

extension TaktDate {
  public static func created(_ iso: String?, now: Date = Date(), calendar: Calendar = .current)
    -> String?
  {
    guard let date = parse(iso) else { return nil }
    let parts = calendar.dateComponents([.day, .month, .year, .hour, .minute], from: date)
    let days = calendar.dateComponents(
      [.day], from: calendar.startOfDay(for: date),
      to: calendar.startOfDay(for: now)
    ).day
    let day: String
    switch days {
    case 0: day = "сегодня"
    case 1: day = "вчера"
    default:
      day = String(format: "%02d.%02d.%04d", parts.day ?? 0, parts.month ?? 0, parts.year ?? 0)
    }
    return day + String(format: " в %02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
  }
}
