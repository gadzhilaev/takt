import XCTest

@testable import TaktCore

final class CardMetadataTests: XCTestCase {
  func testDurationUsesFlutterBoundaries() {
    for (seconds, expected) in [
      (0, "сейчас"), (-80, "сейчас"), (59, "сейчас"), (60, "1 мин."),
      (3600, "1 ч."), (3660, "1 ч., 1 мин."), (90000, "1 д., 1 ч."), (691200, "1 нед., 1 д."),
    ] {
      XCTAssertEqual(CardMetadata.duration(TimeInterval(seconds)), expected)
    }
  }

  func testClosingStopsTimerAndHidesBlockerAcrossTimeZones() throws {
    let task = try JSONDecoder.takt.decode(
      TaskRecord.self,
      from: Data(
        #"{"id":"t","title":"Тест","status_id":"s","priority":"medium","position":0,"created_at":"2026-03-01T22:00:00Z","blocked_at":"2026-03-01T22:00:00Z","blocked_reason":"  Жду ответ  ","closed_at":"2026-03-01T23:01:00Z","due_date":"2026-03-02T00:10:00Z","updated_at":"2026-03-05T00:01:00Z"}"#
          .utf8))
    let open = CardMetadata(task, done: false)
    let now = try XCTUnwrap(TaktDate.parse("2026-03-01T23:10:00Z"))
    XCTAssertEqual(open.reason, "Жду ответ")
    XCTAssertEqual(open.elapsed(at: now), "1 ч., 10 мин.")
    XCTAssertEqual(open.deadline(at: now), "до сдачи 1 ч.")
    XCTAssertEqual(open.deadline(at: now.addingTimeInterval(3660)), "просрочено 1 мин.")
    let done = CardMetadata(task, done: true)
    XCTAssertEqual(done.elapsed(at: now.addingTimeInterval(500000)), "1 ч., 1 мин.")
    XCTAssertFalse(done.blocked)
    XCTAssertNil(done.reason)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
    XCTAssertEqual(done.deadline(at: now, calendar: calendar), "сегодня 09:10")
    calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
    XCTAssertEqual(done.deadline(at: now, calendar: calendar), "завтра 00:10")
  }
}
