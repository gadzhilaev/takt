import Foundation
import XCTest

@testable import TaktCore

final class TeamTests: XCTestCase {
  func testNothingAuthorizesRemovingYourselfOrEditingPeersAsViewer() throws {
    let people = [
      ProjectMember(userId: "a", role: "admin", name: " Анна"),
      ProjectMember(userId: "m", role: "member", name: "марк"),
      ProjectMember(userId: "b", role: "viewer", name: "😀"),
    ]
    let project = Project(
      id: "p", name: "Практика", description: nil, color: "#123456", members: people,
      isArchived: false)
    XCTAssertEqual(people.map(\.initial), ["А", "М", "😀"])
    for actor in ["a", "m", "b", "out"] {
      for target in people {
        let actions = MemberActions(target, in: project, by: actor)
        XCTAssertEqual(actions.mayChangeRole, actor == "a" && target.userId != actor)
        XCTAssertEqual(
          actions.mayRemove,
          (actor == "a" && target.userId != actor) || (actor == "m" && target.userId == "b"))
      }
    }
    var stale = ProjectMember(userId: "m", role: "admin", name: "марк")
    stale.avatarUrl = "https://example.com/image.jpg"
    XCTAssertFalse(MemberActions(stale, in: project, by: "a").mayRemove)
  }
  func testOnlyMatchingAvatarPathsAreAllowed() throws {
    let id = UUID().uuidString
    let base = try XCTUnwrap(URL(string: "https://taktapp.ru"))
    var person = ProjectMember(userId: id, role: "viewer", name: " ")
    XCTAssertEqual(person.initial, "?")
    for path in ["https://example.com/avatar", "//example.com/x", "/api/v1/files/avatars/other"] {
      person.avatarUrl = path
      XCTAssertNil(person.imageURL(relativeTo: base))
    }
    person.avatarUrl = "/api/v1/files/avatars/" + id
    XCTAssertEqual(person.imageURL(relativeTo: base)?.host, base.host)
    XCTAssertEqual(person.imageURL(relativeTo: base)?.lastPathComponent, id)
  }
}
