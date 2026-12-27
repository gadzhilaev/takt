import Foundation

/// Only user-editable fields. Never persist the task response, attachments or session.
public struct TaskFormValues: Codable, Equatable, Sendable {
  public var title: String
  public var description: String
  public var statusID: String
  public var priority: String
  public var assigneeIDs: Set<String>
  public var deadline: Date?
  public var resultText: String

  public init(statusID: String, ownerID: String) {
    title = ""
    description = ""
    self.statusID = statusID
    priority = "medium"
    assigneeIDs = [ownerID]
    resultText = ""
  }

  public init(_ task: TaskRecord) {
    title = task.title
    description = task.description ?? ""
    statusID = task.statusId
    priority = task.priority
    assigneeIDs = Set(task.assignees?.map(\.id) ?? [])
    deadline = TaktDate.parse(task.dueDate)
    resultText = task.resultText ?? ""
  }

  public var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

  public func changes(from base: Self) -> [String: Any] {
    var patch: [String: Any] = [:]
    if cleanTitle != base.title { patch["title"] = cleanTitle }
    if description != base.description {
      patch["description"] = description.isEmpty ? NSNull() : description
    }
    if statusID != base.statusID { patch["status_id"] = statusID }
    if deadline != base.deadline {
      if let deadline {
        patch["due_date"] = TaktDate.encode(deadline)
      } else {
        patch["due_date"] = NSNull()
      }
    }
    if priority != base.priority { patch["priority"] = priority }
    if assigneeIDs != base.assigneeIDs { patch["assignee_ids"] = assigneeIDs.sorted() }
    if resultText != base.resultText {
      let text = resultText.trimmingCharacters(in: .whitespacesAndNewlines)
      patch["result_text"] = text.isEmpty ? NSNull() : text
    }
    return patch
  }
}

public struct TaskDraft: Codable, Equatable, Sendable {
  public let original: TaskFormValues
  public let local: TaskFormValues
  public let requestID: String

  public init(original: TaskFormValues, local: TaskFormValues, requestID: String) {
    self.original = original
    self.local = local
    self.requestID = requestID
  }

  public enum Field: String {
    case title = "Название"
    case description = "Описание"
    case statusID = "Столбец"
    case deadline = "Срок"
    case priority = "Приоритет"
    case assigneeIDs = "Исполнители"
    case resultText = "Результат"
  }

  public struct Merge {
    public let mine: TaskFormValues
    public let theirs: TaskFormValues
    public let conflicts: [Field]

    // Resolve one field at a time. Both alternatives retain any earlier choices.
    public func choosingFirst(keepMine: Bool) -> Merge {
      guard let first = conflicts.first else { return self }
      var other = keepMine ? theirs : mine
      let chosen = keepMine ? mine : theirs
      switch first {
      case .title: other.title = chosen.title
      case .description: other.description = chosen.description
      case .statusID: other.statusID = chosen.statusID
      case .deadline: other.deadline = chosen.deadline
      case .priority: other.priority = chosen.priority
      case .assigneeIDs: other.assigneeIDs = chosen.assigneeIDs
      case .resultText: other.resultText = chosen.resultText
      }
      return Merge(
        mine: keepMine ? mine : other, theirs: keepMine ? other : theirs,
        conflicts: Array(conflicts.dropFirst()))
    }
  }

  /// Both choices keep every independent edit. Only differing concurrent edits require a choice.
  public func merge(with latest: TaskFormValues) -> Merge {
    var mine = latest
    var theirs = latest
    var conflicts: [Field] = []
    func mergeField<Value: Equatable>(
      _ key: WritableKeyPath<TaskFormValues, Value>, _ name: Field
    ) {
      let value = local[keyPath: key]
      guard value != original[keyPath: key], value != latest[keyPath: key] else { return }
      mine[keyPath: key] = value
      if original[keyPath: key] == latest[keyPath: key] {
        theirs[keyPath: key] = value
      } else {
        conflicts.append(name)
      }
    }
    mergeField(\.title, .title)
    mergeField(\.description, .description)
    mergeField(\.statusID, .statusID)
    mergeField(\.deadline, .deadline)
    mergeField(\.priority, .priority)
    mergeField(\.assigneeIDs, .assigneeIDs)
    mergeField(\.resultText, .resultText)
    return Merge(mine: mine, theirs: theirs, conflicts: conflicts)
  }
}

public actor TaskDraftStore {
  public struct Scope: Hashable, Sendable {
    public enum Target: Hashable, Sendable {
      case create(String)
      case edit(String)
    }
    fileprivate let owner: String
    fileprivate let project: String
    fileprivate let target: Target
    public init(owner: String, project: String, target: Target) {
      self.owner = owner
      self.project = project
      self.target = target
    }
  }

  public struct Session: Sendable {
    fileprivate let key: Scope
    fileprivate let id = UUID()
    public let saved: TaskDraft?
  }

  public enum StoreError: Error { case staleSession, invalidScope }
  private let root: URL
  private var active: [Scope: UUID] = [:]

  public init(directory: URL? = nil) {
    root =
      directory
      ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("TaktDrafts-v1", isDirectory: true)
  }

  // Encode components injectively even on case-insensitive file systems.
  private func component(_ id: String) throws -> String {
    guard !id.isEmpty, id.utf8.count <= 100 else { throw StoreError.invalidScope }
    return id.utf8.map { String(format: "%02x", $0) }.joined()
  }

  private func file(_ key: Scope) throws -> URL {
    let name: String
    switch key.target {
    case .create(let column): name = try "create-" + component(column)
    case .edit(let task): name = try "edit-" + component(task)
    }
    return try root.appendingPathComponent(component(key.owner), isDirectory: true)
      .appendingPathComponent(component(key.project), isDirectory: true)
      .appendingPathComponent(name + ".json")
  }

  public func open(_ key: Scope) throws -> Session {
    try Task.checkCancellation()
    let url = try file(key)
    let saved: TaskDraft?
    do {
      saved = try JSONDecoder().decode(TaskDraft.self, from: Data(contentsOf: url))
    } catch CocoaError.fileReadNoSuchFile {
      saved = nil
    }
    let session = Session(key: key, saved: saved)
    active[key] = session.id
    return session
  }

  public func write(_ value: TaskDraft?, for session: Session) throws {
    try Task.checkCancellation()
    guard active[session.key] == session.id else { throw StoreError.staleSession }
    let url = try file(session.key)
    guard let value else {
      try remove(url)
      return
    }
    let folder = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    #if os(iOS)
      var destination = folder
      var flags = URLResourceValues()
      flags.isExcludedFromBackup = true
      try destination.setResourceValues(flags)
      try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtection])
    #else
      try JSONEncoder().encode(value).write(to: url, options: .atomic)
    #endif
  }

  /// Closing invalidates pending writes before deleting a submitted or discarded draft.
  public func close(_ session: Session, discard: Bool) throws {
    guard active[session.key] == session.id else { return }
    if discard { try remove(file(session.key)) }
    active[session.key] = nil
  }

  /// Only use a successful, complete membership response including archived projects.
  /// A legacy response without roles is not proof of losing write access.
  public func reconcile(owner: String, memberships: [Project]) throws {
    let directory = try root.appendingPathComponent(component(owner), isDirectory: true)
    let retained = Set(
      memberships.compactMap { project -> String? in
        let role = project.members?.first(where: { $0.userId == owner })?.role
        return role == "viewer" ? nil : project.id
      })
    let names = Set(try retained.map(component))
    active = active.filter { key, _ in key.owner != owner || retained.contains(key.project) }
    let entries: [URL]
    do {
      entries = try FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    } catch CocoaError.fileReadNoSuchFile { return }
    for entry in entries where !names.contains(entry.lastPathComponent) {
      try remove(entry)
    }
  }

  public func clear(owner: String, project: String? = nil) throws {
    var directory = try root.appendingPathComponent(component(owner), isDirectory: true)
    if let project {
      directory = try directory.appendingPathComponent(component(project), isDirectory: true)
    }
    active = active.filter { key, _ in
      key.owner != owner || (project != nil && key.project != project)
    }
    try remove(directory)
  }

  private func remove(_ url: URL) throws {
    do { try FileManager.default.removeItem(at: url) } catch CocoaError.fileNoSuchFile { return }
  }
}
