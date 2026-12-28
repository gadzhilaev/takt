import Foundation
import SQLite3

public struct Cached<Value> {
  public let value: Value
  public let date: Date
}

/// A single actor serializes disk access, including removal and account changes.
/// SQLite contains snapshots only. The identity used to unlock them lives in Keychain.
public actor WorkspaceCache {
  private let path: URL
  private var active: String?
  private var allowed = Set<String>()
  private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

  public init(file: URL? = nil) {
    let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    path = file ?? root.appendingPathComponent("Takt/workspaces-v1.sqlite")
  }

  private func database() -> OpaquePointer? {
    let folder = path.deletingLastPathComponent()
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    } catch { return nil }
    var handle: OpaquePointer?
    guard
      sqlite3_open_v2(path.path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil)
        == SQLITE_OK
    else {
      sqlite3_close(handle)
      return nil
    }
    let schema = """
      PRAGMA secure_delete=ON;
      CREATE TABLE IF NOT EXISTS snapshots (
        owner TEXT NOT NULL, kind TEXT NOT NULL, project TEXT NOT NULL,
        saved REAL NOT NULL, body BLOB NOT NULL,
        PRIMARY KEY(owner, kind, project)
      );
      """
    guard sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK else {
      sqlite3_close(handle)
      return nil
    }
    return handle
  }

  private func statement(_ db: OpaquePointer, _ sql: String, _ parameters: [String])
    -> OpaquePointer?
  {
    var prepared: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK, let prepared else {
      return nil
    }
    for (index, value) in parameters.enumerated() {
      guard sqlite3_bind_text(prepared, Int32(index + 1), value, -1, transient) == SQLITE_OK else {
        sqlite3_finalize(prepared)
        return nil
      }
    }
    return prepared
  }

  private func read<T: Decodable>(
    _ type: T.Type, _ kind: String, _ owner: String, _ project: String = ""
  ) -> Cached<T>? {
    guard owner == active, project.isEmpty || allowed.contains(project), let db = database() else {
      return nil
    }
    defer { sqlite3_close(db) }
    let sql = "SELECT body,saved FROM snapshots WHERE owner=? AND kind=? AND project=?"
    guard let row = statement(db, sql, [owner, kind, project]) else { return nil }
    defer { sqlite3_finalize(row) }
    guard sqlite3_step(row) == SQLITE_ROW, let bytes = sqlite3_column_blob(row, 0) else {
      return nil
    }
    let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 0)))
    guard let value = try? JSONDecoder().decode(type, from: data) else { return nil }
    return Cached(value: value, date: Date(timeIntervalSince1970: sqlite3_column_double(row, 1)))
  }

  @discardableResult
  private func save<T: Encodable>(
    _ value: T, _ kind: String, _ owner: String, _ project: String = ""
  ) -> Bool {
    guard owner == active, project.isEmpty || allowed.contains(project),
      let data = try? JSONEncoder().encode(value), let db = database()
    else { return false }
    defer { sqlite3_close(db) }
    let sql = "INSERT OR REPLACE INTO snapshots(owner,kind,project,saved,body) VALUES(?,?,?,?,?)"
    guard let row = statement(db, sql, [owner, kind, project]) else { return false }
    defer { sqlite3_finalize(row) }
    sqlite3_bind_double(row, 4, Date().timeIntervalSince1970)
    let result = data.withUnsafeBytes {
      sqlite3_bind_blob(row, 5, $0.baseAddress, Int32(data.count), transient)
    }
    return result == SQLITE_OK && sqlite3_step(row) == SQLITE_DONE
  }

  public func open(owner: String) -> Cached<[Project]>? {
    active = owner
    let snapshot = read([Project].self, "projects", owner)
    allowed = Set(snapshot?.value.map(\.id) ?? [])
    return snapshot
  }

  public func reconcile(_ projects: [Project], owner: String) {
    guard active == owner else { return }
    let current = Set(projects.map(\.id))
    for removed in allowed.subtracting(current) { removeProject(removed, owner: owner) }
    allowed = current
    save(projects, "projects", owner)
  }

  public func removeProject(_ project: String, owner: String) {
    guard active == owner else { return }
    allowed.remove(project)
    if let db = database() {
      defer { sqlite3_close(db) }
      let sql = "DELETE FROM snapshots WHERE owner=? AND (project=? OR kind IN ('inbox','last'))"
      if let row = statement(db, sql, [owner, project]) {
        defer { sqlite3_finalize(row) }
        guard sqlite3_step(row) == SQLITE_DONE else {
          clear()
          return
        }
      } else {
        clear()
        return
      }
    } else {
      clear()
      return
    }
    if let known = read([Project].self, "projects", owner) {
      save(known.value.filter { $0.id != project }, "projects", owner)
    }
  }

  public func clear() {
    active = nil
    allowed.removeAll()
    // No persistent SQLite handles or WAL files. Every transaction is closed
    // before this actor can process the next request.
    for suffix in ["", "-journal", "-wal", "-shm"] {
      try? FileManager.default.removeItem(atPath: path.path + suffix)
    }
  }

  public func lastProject(owner: String) -> String? {
    guard let id = read(String.self, "last", owner)?.value, allowed.contains(id) else { return nil }
    return id
  }

  public func board(owner: String, project: String) -> Cached<BoardSnapshot>? {
    guard let snapshot = read(BoardSnapshot.self, "board", owner, project),
      snapshot.value.isValid(for: project)
    else { return nil }
    guard
      let directory = read([Project].self, "projects", owner)?.value.first(where: {
        $0.id == project
      })
    else { return nil }
    let board = snapshot.value
    let permitted = board.project.respectingAccess(in: directory, userID: owner)
    return Cached(
      value: BoardSnapshot(project: permitted, statuses: board.statuses, pages: board.pages),
      date: snapshot.date)
  }

  public func putBoard(_ snapshot: BoardSnapshot, owner: String) {
    let project = snapshot.project.id
    guard snapshot.isValid(for: project), save(snapshot, "board", owner, project) else { return }
    save(project, "last", owner)
  }

  public func assigned(owner: String, project: String) -> Cached<Page<TaskRecord>>? {
    read(Page<TaskRecord>.self, "mine", owner, project)
  }

  // A deleted card can appear in both snapshots. Invalidate them before refetch,
  // even when a network break prevents the first page from being filled again.
  public func invalidateTasks(owner: String, project: String) {
    guard owner == active, allowed.contains(project) else { return }
    guard let db = database() else {
      clear()
      return
    }
    defer { sqlite3_close(db) }
    let sql = "DELETE FROM snapshots WHERE owner=? AND project=? AND kind IN ('board','mine')"
    guard let row = statement(db, sql, [owner, project]) else {
      clear()
      return
    }
    defer { sqlite3_finalize(row) }
    if sqlite3_step(row) != SQLITE_DONE { clear() }
  }

  public func putAssigned(_ page: Page<TaskRecord>, owner: String, project: String) {
    guard page.page == 1, page.items.allSatisfy({ $0.projectId == project }) else { return }
    save(page, "mine", owner, project)
  }

  public func inbox(owner: String) -> Cached<InboxPage>? {
    read(InboxPage.self, "inbox", owner)
  }

  public func markRead(id: String, owner: String) {
    guard let page = inbox(owner: owner)?.value else { return }
    var entries = page.items
    if let index = entries.firstIndex(where: { $0.id == id }) {
      if entries[index].isRead { return }
      entries[index].isRead = true
    }
    putInbox(
      InboxPage(items: entries, total: page.total, unread: max(0, page.unread - 1)), owner: owner)
  }

  public func putInbox(_ page: InboxPage, owner: String) {
    save(page, "inbox", owner)
  }
}
