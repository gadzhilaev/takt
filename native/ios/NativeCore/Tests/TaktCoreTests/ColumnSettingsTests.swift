import XCTest

@testable import TaktCore

final class ColumnSettingsTests: XCTestCase {
  private let first = Status(id: "a", name: "План", color: "#607FA4", position: 0, isDone: false)
  private let other = Status(id: "b", name: "Готово", color: "#398A62", position: 1, isDone: true)

  func testFirstUnusedFlutterAccentAndUnicodeLength() {
    var form = ColumnSettings(columns: [first, other])
    XCTAssertEqual(form.color, "#347FA4")
    XCTAssertFalse(form.valid)
    form.name = " " + String(repeating: "📍", count: 100) + " "
    XCTAssertTrue(form.valid)
    XCTAssertEqual(form.title.count, 100)
    form.name += "я"
    XCTAssertFalse(form.valid)
    form.name = "  "
    XCTAssertFalse(form.valid)
    form.color = ColumnSettings.unused(ColumnSettings.accents)
    XCTAssertFalse(ColumnSettings.accents.contains(form.color))
  }

  func testOnlyEditedFieldsAreSent() {
    var form = ColumnSettings(existing: first, columns: [first])
    form.name += " "
    form.color = form.color.lowercased()
    XCTAssertTrue(form.fields(previous: first).isEmpty)
    form.done = true
    XCTAssertEqual(form.fields(previous: first).keys.sorted(), ["is_done"])
    form.color = "#C45C4A"
    XCTAssertEqual(form.fields(previous: first).keys.sorted(), ["color", "is_done"])
    XCTAssertEqual(form.fields(previous: nil)["name"] as? String, "План")
    form.color = "red"
    XCTAssertFalse(form.valid)
  }

  func testLastColumnAndInvalidMoveTargetsCannotBeDeleted() {
    XCTAssertFalse(ColumnSettings.canRemove("a", movingTo: nil, total: 0, columns: [first]))
    for id in ["a", "missing", nil] {
      XCTAssertFalse(
        ColumnSettings.canRemove("a", movingTo: id, total: 1, columns: [first, other]))
    }
    XCTAssertTrue(
      ColumnSettings.canRemove("a", movingTo: "b", total: 1000, columns: [first, other]))
    XCTAssertTrue(ColumnSettings.canRemove("a", movingTo: nil, total: 0, columns: [first, other]))
  }
}
