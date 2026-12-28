import Foundation
import XCTest

@testable import TaktCore

final class InvitationTests: XCTestCase {
  func testUniversalLinkHasOneUnambiguousDestination() throws {
    let token = String(repeating: "wx-a_9Z", count: 6)
    let link = try XCTUnwrap(ProjectInviteLink(token: token))
    XCTAssertEqual(ProjectInviteLink(url: link.url), link)
    for url in [
      "http://taktapp.ru/invite/\(token)", "https://taktapp.ru.example.com/invite/\(token)",
      "https://taktapp.ru:444/invite/\(token)", "https://somebody@taktapp.ru/invite/\(token)",
      "https://taktapp.ru/invite/\(token)?next=other", "https://taktapp.ru/invite/\(token)/x",
      "https://taktapp.ru/invite/%2F\(token)", "https://taktapp.ru/invite/\(token)#other",
      "https://taktapp.ru/invite/", "https://taktapp.ru/invite/abc",
    ] {
      XCTAssertNil(ProjectInviteLink(url: try XCTUnwrap(URL(string: url))))
    }
    XCTAssertNil(ProjectInviteLink(token: String(repeating: "a", count: 129)))
  }
  func testMissingEmailDoesNotBecomeAnOpenInvitation() {
    for value in [
      "", "  ", "user @team.com", "user@team", "@a.bc", "a@b..c", "a@b.c@d",
      "a@-b.c", ".a@example.com", "a@b.c\nx",
    ] {
      XCTAssertNil(ProjectInvitation.validatedEmail(value))
    }
    XCTAssertEqual(ProjectInvitation.validatedEmail(" A+team@example.com "), "A+team@example.com")
  }
}
