import XCTest

@testable import TaktCore

final class ProjectAccessTests: XCTestCase {
  func testProjectActionsFollowMembershipAndProtectDefaultProject() throws {
    let data = Data(
      """
      {"id":"p","name":"Семестр","color":"#315F72","is_default":false,"members":[
        {"user_id":"a","name":"Администратор","role":"admin"},
        {"user_id":"b","name":"Участник","role":"member"},
        {"user_id":"c","name":"Наблюдатель","role":"viewer"}]}
      """.utf8)
    var project = try JSONDecoder.takt.decode(Project.self, from: data)
    let admin = ProjectAccess(project, userID: "a")
    XCTAssertTrue(admin.administrator && admin.canDelete && !admin.canLeave)
    for user in ["b", "c"] {
      let role = ProjectAccess(project, userID: user)
      XCTAssertTrue(role.canLeave && !role.administrator && !role.canDelete)
    }
    let other = ProjectAccess(project, userID: "missing")
    XCTAssertFalse(other.canLeave || other.canDelete || other.administrator)
    project.isDefault = true
    XCTAssertFalse(ProjectAccess(project, userID: "a").canDelete)
    project.isDefault = nil
    XCTAssertFalse(ProjectAccess(project, userID: "a").canDelete)
  }

  func testValidatesTrimmedTitleWithServerCharacterLimit() {
    XCTAssertEqual(ProjectAccess.validatedName("  Новое имя \n"), "Новое имя")
    XCTAssertNil(ProjectAccess.validatedName("  \n"))
    let boundary = String(repeating: "📌", count: 200)
    XCTAssertEqual(ProjectAccess.validatedName(boundary), boundary)
    XCTAssertNil(ProjectAccess.validatedName(boundary + "1"))
  }
}
