import Foundation
import XCTest

@testable import TaktCore

final class BoardRealtimeTests: XCTestCase {
  func testTaskAndColumnEventsBelongOnlyToTheOpenProject() {
    for name in ["task.updated", "task.deleted", "task.columns_changed", "column.moved"] {
      for payload in [#"{"project_id":"p"}"#, #"{"task":{"project_id":"p"}}"#] {
        let data = Data(#"{"event":"\#(name)","data":\#(payload)}"#.utf8)
        XCTAssertTrue(BoardEvent.applies(data, to: "p"))
        XCTAssertFalse(BoardEvent.applies(data, to: "other"))
      }
    }
  }

  func testDeletionTargetsOnlyMatchingTaskInOpenProject() {
    let packet = Data(#"{"event":"task.deleted","data":{"project_id":"p","task_id":"a"}}"#.utf8)
    XCTAssertEqual(BoardEvent.signal(packet, to: "p"), .deleted("a"))
    XCTAssertNil(BoardEvent.signal(packet, to: "other"))
    let generic = Data(#"{"event":"task.deleted","data":{"project_id":"p"}}"#.utf8)
    XCTAssertEqual(BoardEvent.signal(generic, to: "p"), .changed)
    let edit = Data(#"{"event":"task.updated","data":{"task_id":"a","project_id":"p"}}"#.utf8)
    XCTAssertEqual(BoardEvent.signal(edit, to: "p"), .changed)
  }

  func testUnknownAndConflictingEventsAreIgnored() {
    for message in [
      #"{"event":"notice","data":{"project_id":"p"}}"#,
      #"{"event":"task.created","data":{}}"#,
      #"{"event":"task.created","data":{"project_id":"p","task":{"project_id":"q"}}}"#,
      #"{"event":"task.created","data":{"project_id":5}}"#, "null", "{",
    ] {
      XCTAssertFalse(BoardEvent.applies(Data(message.utf8), to: "p"))
    }
  }

  func testRetryIsBoundedAndSuccessfulHandshakeRestartsDelay() {
    var backoff = ReconnectDelay()
    XCTAssertEqual(
      (0..<8).map { _ in backoff.next() / 1_000_000_000 }, [1, 2, 4, 8, 16, 30, 30, 30])
    backoff.reset()
    XCTAssertEqual(backoff.next(), 1_000_000_000)
  }

  func testHeaderOnlyCredentialsAndLoopbackException() throws {
    func request(_ base: String) throws -> URLRequest? {
      TaktAPI.boardRequest(base: try XCTUnwrap(URL(string: base)), access: "sample")
    }
    let remote = try XCTUnwrap(request("https://taktapp.ru/api?old=value#fragment"))
    XCTAssertEqual(remote.url?.absoluteString, "wss://taktapp.ru/ws")
    XCTAssertEqual(remote.value(forHTTPHeaderField: "Authorization"), "Bearer sample")
    XCTAssertEqual(
      try request("http://127.0.0.1:8089")?.url?.absoluteString, "ws://127.0.0.1:8089/ws")
    XCTAssertNil(try request("http://example.org"))
    XCTAssertNil(try request("https://user@example.org"))
  }
}
