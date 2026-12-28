import XCTest

@testable import TaktCore

final class TaskCreationTests: XCTestCase {
  func testAuthorDateUsesLocalCalendarDays() throws {
    let now = try XCTUnwrap(TaktDate.parse("2026-03-30T00:01:00Z"))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
    let value = "2026-03-29T23:59:00Z"
    XCTAssertEqual(TaktDate.created(value, now: now, calendar: calendar), "вчера в 23:59")
    XCTAssertEqual(
      TaktDate.created("2025-03-28T09:30:01Z", now: now, calendar: calendar),
      "28.03.2025 в 09:30")
    calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
    XCTAssertEqual(TaktDate.created(value, now: now, calendar: calendar), "сегодня в 08:59")
    XCTAssertNil(TaktDate.created(nil))
    XCTAssertNil(TaktDate.created("не дата"))
  }
}
