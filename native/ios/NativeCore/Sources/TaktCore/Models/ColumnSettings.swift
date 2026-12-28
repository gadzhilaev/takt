import Foundation

public struct ColumnSettings: Equatable {
  public static let accents = [
    "#607FA4", "#347FA4", "#9062B8", "#398A62", "#7B8794",
    "#A8895C", "#C45C4A", "#3D8B7A", "#B06A2B", "#5B6FCF",
  ]
  public var name: String
  public var color: String
  public var done: Bool

  public init(existing: Status? = nil, columns: [Status]) {
    name = existing?.name ?? ""
    done = existing?.isDone ?? false
    color = existing?.color ?? Self.unused(columns.map(\.color))
  }

  public static func unused(_ colors: [String]) -> String {
    let used = Set(colors.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() })
    if let candidate = accents.first(where: { !used.contains($0) }) { return candidate }
    for _ in 0..<32 {
      let rgb = [Int.random(in: 55...195), Int.random(in: 68...168), Int.random(in: 78...195)]
      let candidate = rgb.map { String(format: "%02X", $0) }.joined()
      if !used.contains("#" + candidate) { return "#" + candidate }
    }
    return accents[0]
  }

  public var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  public var valid: Bool {
    !title.isEmpty && title.unicodeScalars.count <= 100
      && color.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil
  }

  /// Send only changed fields. A concurrent rename must survive a color change.
  public func fields(previous: Status?) -> [String: Any] {
    var changes: [String: Any] = [:]
    if title != previous?.name { changes["name"] = title }
    if color.uppercased() != previous?.color.uppercased() { changes["color"] = color }
    if done != previous?.isDone { changes["is_done"] = done }
    return changes
  }

  public static func canRemove(
    _ id: String, movingTo target: String?, total: Int, columns: [Status]
  ) -> Bool {
    let ids = Set(columns.map(\.id))
    guard ids.count > 1, ids.contains(id), total >= 0 else { return false }
    if let target { return target != id && ids.contains(target) }
    return total == 0
  }
}
