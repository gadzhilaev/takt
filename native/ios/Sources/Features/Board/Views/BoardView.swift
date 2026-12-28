import SwiftUI
import TaktCore
import UIKit
import UniformTypeIdentifiers

private enum BoardSheet: Identifiable {
  case column(Status?)
  case create(Status)
  case edit(TaskRecord)
  case details(TaskRecord)
  case digest
  case checkin
  var id: String {
    switch self {
    case .column(let item): "column-" + (item?.id ?? "new")
    case .create(let status): "create-\(status.id)"
    case .edit(let task): "edit-\(task.id)"
    case .details(let task): "details-\(task.id)"
    case .digest: "digest"
    case .checkin: "checkin"
    }
  }
}
struct BoardView: View {
  @EnvironmentObject private var app: AppStore
  @StateObject private var board: BoardStore
  @Environment(\.scenePhase) private var scenePhase
  @State private var sheet: BoardSheet?
  @State private var pendingTaskID: String?
  @State private var selectedColumn: String?
  @State private var searching = false
  @State private var section: TaktSection = .board
  @Environment(\.dismiss) private var dismiss
  init(project: Project, api: TaktAPI, initialTaskID: String? = nil) {
    _pendingTaskID = State(initialValue: initialTaskID)
    _board = StateObject(wrappedValue: BoardStore(project: project, api: api))
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if board.syncFailed {
        SnapshotNotice(offline: board.offline, date: board.snapshotDate).padding(.horizontal, 12)
      }
      if section == .profile {
        ProfilePanel()
      } else if section == .mine {
        assignedList
      } else if searching && !board.statuses.isEmpty && !board.accessRevoked {
        BoardSearchView(
          board: board,
          open: { id in
            Task { await showTask(id) }
          }, close: { searching = false })
      } else if board.loading && board.statuses.isEmpty {
        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
          .accessibilityLabel("Загружаем доску")
      } else if board.statuses.isEmpty {
        VStack(spacing: 10) {
          if !board.syncFailed {
            Text(board.error ?? "В проекте пока нет столбцов").foregroundColor(TaktStyle.muted)
          }
          Button("Обновить доску") { Task { await board.load() } }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding()
      } else {
        GeometryReader { space in
          if space.size.width < 600 {
            phonePages
          } else {
            ScrollViewReader { proxy in
              ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 10) {
                  ForEach(board.statuses) { status in
                    ScrollView(.vertical) { column(status).padding(.bottom, 16) }
                      .frame(width: min(390, max(260, (space.size.width - 22) / 2))).boardFrame(
                        .column(status.id)
                      ).id(status.id)
                  }
                }.padding(.horizontal, 6)
              }.padding(.top, 8)
                .onChange(of: selectedColumn) { next in
                  if let next { withAnimation { proxy.scrollTo(next, anchor: .center) } }
                }
            }
          }
        }
        .modifier(
          BoardDragSurface(
            board: board, selected: $selectedColumn,
            enabled: board.project.canEdit(userID: app.user?.id) && sheet == nil
              && scenePhase == .active))
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      TaktTabs(projectOpen: true, selected: section) { destination in
        switch destination {
        case .home: dismiss()
        case .digest: sheet = .digest
        default:
          searching = false
          section = destination
        }
      }
    }
    .background(TaktStyle.canvas).navigationTitle(board.project.name)
    .navigationBarTitleDisplayMode(.inline).toolbar {
      ToolbarItem(placement: .principal) {
        HStack(spacing: 6) {
          TaktStyle.image("TaktMark").resizable().scaledToFit().frame(width: 19, height: 21)
          VStack(alignment: .leading, spacing: 1) {
            Text(section == .board ? board.project.name : section.rawValue).font(
              .subheadline.weight(.semibold)
            ).lineLimit(1)
            Text(section == .board ? "Доска проекта" : board.project.name).font(.caption2)
              .foregroundColor(TaktStyle.muted).lineLimit(1)
          }
        }.accessibilityElement(children: .combine)
      }
      ToolbarItem(placement: .navigationBarTrailing) {
        Menu {
          if section == .board && !searching && !board.statuses.isEmpty {
            Button("Поиск задач") { searching = true }
          }
          Button(section == .mine ? "Обновить мои задачи" : "Обновить доску") {
            Task { await refresh() }
          }
          .disabled(board.loading || board.fetchingAssigned)
          Button("Сводка проекта") { sheet = .digest }
          if board.project.canEdit(userID: app.user?.id) {
            Button("Чек-ин") { sheet = .checkin }
          }
          if board.project.canEdit(userID: app.user?.id) {
            Button("Добавить столбец") { sheet = .column(nil) }
            ForEach(board.statuses) { status in
              Button("Задача: \(status.name)") { sheet = .create(status) }
            }
          }
        } label: {
          Image(systemName: "ellipsis")
        }.accessibilityLabel("Действия с доской")
      }
    }.refreshable { await refresh() }.task(id: scenePhase) {
      guard scenePhase == .active, let owner = app.user?.id else { return }
      await board.restoreCache(app.cache, user: owner)
      let signals = await board.api.boardSignals(projectID: board.project.id)
      await board.load(quiet: !board.statuses.isEmpty)
      if section == .mine { await board.loadAssigned(owner: owner, quiet: true) }
      if let id = pendingTaskID, board.error == nil {
        pendingTaskID = nil
        await showTask(id)
      }
      for await signal in signals {
        guard !Task.isCancelled, owner == app.user?.id, !board.accessRevoked else { break }
        if case .deleted(let id) = signal {
          board.receivedDeletion(id)
          if case .details(let open) = sheet, open.id == id {
            sheet = nil
            board.error = "Эту задачу уже удалили."
          }
          continue
        }
        guard signal == .changed || signal == .reconnected else { continue }
        await board.load(quiet: true)
        if section == .mine && !board.accessRevoked {
          await board.loadAssigned(owner: owner, quiet: true)
        }
      }
    }
    .onChange(of: app.projects) { directory in
      guard let owner = app.user?.id, !app.projectsUnavailable else { return }
      let item = directory.first { $0.id == board.project.id }
      board.reconcileAccess(item, owner: owner)
      if item == nil {
        sheet = nil
        dismiss()
      }
    }
    .onChange(of: board.accessRevoked) { revoked in
      guard revoked, app.user != nil else { return }
      sheet = nil
      // An older server may lack one of the board endpoints. Verify membership
      // before deleting drafts, rather than treating every 404 as a removal.
      Task { await app.loadProjects() }
    }
    .onChange(of: board.project.members) { members in
      guard let owner = app.user?.id,
        members?.first(where: { $0.userId == owner })?.role == "viewer"
      else { return }
      sheet = nil
      Task {
        do { try await app.drafts.clear(owner: owner, project: board.project.id) } catch {
          app.error = "Не удалось удалить черновики недоступного проекта."
        }
      }
    }
    .sheet(item: $sheet) { destination in
      switch destination {
      case .column(let existing):
        ColumnEditor(existing: existing, board: board, userID: app.user?.id ?? "") { id in
          section = .board
          selectedColumn = id
        }
      case .edit(let task):
        TaskEditor(
          task: task, userID: app.user?.id ?? "", project: board.project,
          statuses: board.statuses, api: board.api, drafts: app.drafts,
          onDelete: board.didRemoveTask
        ) { saved in apply(saved, previous: task) }.environmentObject(board)
      case .details(let task):
        TaskDetailsView(task: task, api: board.api, onDeleted: board.didRemoveTask)
      case .create(let status):
        TaskEditor(
          task: nil, status: status, userID: app.user?.id ?? "", project: board.project,
          statuses: board.statuses, api: board.api, drafts: app.drafts
        ) { saved in apply(saved) }.environmentObject(board)
      case .digest:
        DigestView(project: board.project, api: board.api)
      case .checkin:
        CheckinView(project: board.project, api: board.api) {
          await board.load()
          if section == .mine { await refresh() }
        }
      }
    }.alert(
      "Доска",
      isPresented: Binding(
        get: { board.error != nil }, set: { if !$0 { board.error = nil } }
      )
    ) {
      Button("OK", role: .cancel) { board.error = nil }
    } message: {
      Text(board.error ?? "")
    }
  }
  private func refresh() async {
    if section == .mine, let owner = app.user?.id {
      await board.loadAssigned(owner: owner)
    } else {
      await board.load()
    }
  }
  private func apply(_ task: TaskRecord, previous: TaskRecord? = nil) {
    board.replace(task, previous: previous)
    if section == .mine, let owner = app.user?.id {
      Task { await board.loadAssigned(owner: owner) }
    }
  }
  private var assignedList: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 8) {
        if board.fetchingAssigned && !board.assigned.isEmpty {
          ProgressView("Загружаем задачи…").frame(maxWidth: .infinity)
        } else if board.assigned.isEmpty {
          Text(board.error ?? "Вам пока не назначили задач в этом проекте.")
            .font(.subheadline).foregroundColor(TaktStyle.muted)
        }
        ForEach(board.assigned) { item in
          Button {
            Task { await showTask(item.id) }
          } label: {
            VStack(alignment: .leading, spacing: 5) {
              if let title = item.status?.name
                ?? board.statuses.first(where: { $0.id == item.statusId })?.name
              {
                Text(title).font(.caption.weight(.medium)).foregroundColor(TaktStyle.muted)
              }
              BoardCard(task: item, done: item.status?.isDone ?? (item.closedAt != nil))
            }
          }.buttonStyle(.plain)
        }
        if board.assigned.count < board.assignedTotal, let owner = app.user?.id {
          Button("Ещё задачи") { Task { await board.loadAssigned(owner: owner, more: true) } }
            .disabled(board.fetchingAssigned).frame(maxWidth: .infinity, minHeight: 44)
        }
      }.padding(12)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .task {
        if let id = app.user?.id {
          await board.loadAssigned(owner: id, quiet: !board.assigned.isEmpty)
        }
      }
  }

  private var phonePages: some View {
    let allowNew = board.project.canEdit(userID: app.user?.id)
    let ids = board.statuses.map(\.id) + (allowNew ? ["new-column"] : [])
    let current = selectedColumn.flatMap { ids.firstIndex(of: $0) } ?? 0
    return VStack(spacing: 0) {
      if ids.count > 1 {
        Group {
          if ids.count <= 12 {
            HStack(spacing: 5) {
              ForEach(ids.indices, id: \.self) { i in
                Capsule().fill(current == i ? TaktStyle.teal : TaktStyle.muted.opacity(0.35))
                  .frame(width: current == i ? 16 : 5, height: 5)
              }
            }
          } else {
            Text("\(current+1) из \(ids.count)").font(.caption2).foregroundColor(TaktStyle.muted)
          }
        }.padding(.vertical, 7).accessibilityElement(children: .ignore)
          .accessibilityLabel("Столбец \(current+1) из \(ids.count)")
      }
      TabView(
        selection: Binding(
          get: { ids.indices.contains(current) ? ids[current] : "" }, set: { selectedColumn = $0 })
      ) {
        ForEach(board.statuses) { status in
          ScrollView { column(status).padding(.horizontal, 6).padding(.bottom, 16) }
            .tag(status.id)
        }
        if allowNew {
          VStack {
            Button {
              sheet = .column(nil)
            } label: {
              Label("Добавить столбец", systemImage: "plus").frame(
                maxWidth: .infinity, minHeight: 48)
            }
            .foregroundColor(TaktStyle.teal)
            .background(TaktStyle.surface, in: RoundedRectangle(cornerRadius: 8))
            Spacer()
          }.padding(.horizontal, 6).tag("new-column")
        }
      }.tabViewStyle(.page(indexDisplayMode: .never))
    }
  }

  private func showTask(_ id: String) async {
    guard !board.moving else { return }
    do {
      let fullTask = try await board.api.task(id: id)
      guard fullTask.projectId == board.project.id else {
        throw APIError.server("Задача больше не находится в этом проекте.")
      }
      sheet = board.project.canEdit(userID: app.user?.id) ? .edit(fullTask) : .details(fullTask)
    } catch {
      if TaskActionError.missing(error) { board.didRemoveTask(id) }
      board.error = TaskActionError.message(error)
    }
  }

  private func column(_ status: Status) -> some View {
    TaktBoardColumn(
      status: status, tasks: board.tasks[status.id] ?? [], total: board.totals[status.id] ?? 0,
      editable: board.project.canEdit(userID: app.user?.id),
      busy: board.loadingMore(status) || board.loading,
      configure: { sheet = .column(status) }, create: { sheet = .create(status) },
      open: { id in Task { await showTask(id) } },
      more: { Task { await board.loadNext(status) } })
  }
}
