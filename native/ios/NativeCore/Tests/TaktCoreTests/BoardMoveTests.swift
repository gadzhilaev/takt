import XCTest

@testable import TaktCore

final class BoardMoveTests: XCTestCase {
  private func card(
    _ id: String, _ status: String = "a", _ position: Double = 0, version: String = "v1"
  ) -> TaskRecord {
    TaskRecord(
      id: id, title: id, description: nil, statusId: status, priority: "low", position: position,
      updatedAt: version, resultText: nil, projectId: "p")
  }

  func testSpacingMatchesWebForNegativeEqualAndHugePositions() {
    XCTAssertEqual(BoardMove.position(before: nil, after: nil), 0)
    XCTAssertEqual(BoardMove.position(before: nil, after: -2048), -3072)
    XCTAssertEqual(BoardMove.position(before: 0, after: nil), 1024)
    XCTAssertEqual(BoardMove.position(before: -32, after: -12), -22)
    XCTAssertEqual(BoardMove.position(before: 9, after: 9), -1015)
    XCTAssertTrue(BoardMove.position(before: 1.6e308, after: 1.7e308).isFinite)
  }

  func testEmptyDestinationAndRollbackPreserveAnotherCard() throws {
    let source = card("1")
    var rows = ["a": [source], "b": []]
    var totals = ["a": 1, "b": 0]
    let move = try XCTUnwrap(
      BoardMove(task: source, column: "b", slot: 0, rows: rows, totals: totals))
    XCTAssertTrue(move.apply(to: &rows, totals: &totals))
    XCTAssertEqual(totals, ["a": 0, "b": 1])
    rows["b"]?.append(card("2", "b", 123))
    totals["b"] = 2
    XCTAssertTrue(move.rollback(in: &rows, totals: &totals))
    XCTAssertEqual(rows["a"]?.map(\.id), ["1"])
    XCTAssertEqual(rows["b"]?.map(\.id), ["2"])
    XCTAssertEqual(totals, ["a": 1, "b": 1])
    XCTAssertFalse(move.rollback(in: &rows, totals: &totals))
  }

  func testWithinColumnAndNewerWriteWins() throws {
    let source = card("1")
    var rows = ["a": [source, card("2", "a", 10), card("3", "a", 20)]]
    var totals = ["a": 3]
    let move = try XCTUnwrap(
      BoardMove(task: source, column: "a", slot: 1, rows: rows, totals: totals))
    XCTAssertEqual(move.proposed.position, 15)
    XCTAssertTrue(move.apply(to: &rows, totals: &totals))
    XCTAssertEqual(rows["a"]?.map(\.id), ["2", "1", "3"])
    rows["a"]?[1] = card("1", "a", 15, version: "v2")
    XCTAssertFalse(move.rollback(in: &rows, totals: &totals))
    XCTAssertEqual(rows["a"]?[1].updatedAt, "v2")
    XCTAssertEqual(totals["a"], 3)
  }

  func testRejectsStaleUnknownAndUnloadedTargets() {
    let one = card("1")
    let rows = ["a": [one], "b": [card("2", "b")]]
    let totals = ["a": 1, "b": 2]
    XCTAssertNil(BoardMove(task: one, column: "a", slot: 0, rows: rows, totals: totals))
    XCTAssertNil(BoardMove(task: one, column: "x", slot: 0, rows: rows, totals: totals))
    XCTAssertNil(BoardMove(task: one, column: "b", slot: 1, rows: rows, totals: totals))
    XCTAssertNil(
      BoardMove(task: card("1", version: "new"), column: "b", slot: 0, rows: rows, totals: totals))
  }
}
