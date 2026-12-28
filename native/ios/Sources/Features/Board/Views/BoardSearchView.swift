import SwiftUI
import TaktCore

struct BoardSearchView: View {
  @ObservedObject var board: BoardStore
  let open: (String) -> Void
  let close: () -> Void
  @State private var text = ""
  @FocusState private var typing: Bool
  private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var complete: Bool {
    board.statuses.allSatisfy {
      (board.tasks[$0.id]?.count ?? 0) >= (board.totals[$0.id] ?? Int.max)
    }
  }

  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 4) {
        HStack(spacing: 0) {
          Image(systemName: "magnifyingglass").foregroundColor(TaktStyle.muted)
            .padding(.horizontal, 8).accessibilityHidden(true)
          TextField("Поиск задач", text: $text)
            .accessibilityIdentifier("board-search")
            .disableAutocorrection(true).textInputAutocapitalization(.never)
            .focused($typing).submitLabel(.search).onSubmit { typing = false }
          if !text.isEmpty {
            Button {
              text = ""
              typing = true
            } label: {
              Image(systemName: "xmark.circle.fill").foregroundColor(TaktStyle.muted)
                .frame(width: 44, height: 44)
            }.accessibilityLabel("Сбросить поиск")
          }
        }.frame(minHeight: 44)
          .background(RoundedRectangle(cornerRadius: 8).fill(TaktStyle.surface))
        Button(action: close) {
          Image(systemName: "xmark").frame(width: 44, height: 44)
        }.accessibilityLabel("Закрыть поиск")
      }.padding(.horizontal, 10)
      if query.isEmpty {
        Text("Введите название или часть описания задачи.")
          .font(.subheadline).foregroundColor(TaktStyle.muted).padding()
        Spacer()
      } else {
        if board.offline && !complete {
          Text("Без сети поиск работает только по сохранённым задачам.")
            .font(.caption).foregroundColor(TaktStyle.muted).padding(.horizontal)
        }
        BoardSearchResults(board: board, query: query, local: complete || board.offline) { id in
          typing = false
          open(id)
        }
        .id(
          SearchIdentity(
            project: board.project.id, query: query, offline: board.offline,
            complete: complete, revision: board.searchRevision, snapshot: board.snapshotDate))
      }
    }.onAppear { typing = true }
  }
}

private struct SearchIdentity: Hashable {
  let project: String
  let query: String
  let offline: Bool
  let complete: Bool
  let revision: Int
  let snapshot: Date?
}

private struct BoardSearchResults: View {
  @ObservedObject var board: BoardStore
  let query: String
  let local: Bool
  let open: (String) -> Void
  @State private var rows: [TaskRecord] = []
  @State private var total = 0
  @State private var page = 1
  @State private var attempt = 0
  @State private var loading = true
  @State private var failed = false

  var body: some View {
    let source =
      local
      ? board.statuses.flatMap { board.tasks[$0.id] ?? [] }.filter {
        BoardSearch.matches($0, query: query)
      }
      : rows
    let grouped = Dictionary(grouping: source, by: \.statusId)
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 8) {
        ForEach(board.statuses) { status in
          if let matches = grouped[status.id] {
            Text(status.name).font(.subheadline.weight(.semibold))
              .foregroundColor(TaktStyle.muted).accessibilityAddTraits(.isHeader)
            ForEach(matches) { task in
              Button {
                open(task.id)
              } label: {
                BoardCard(task: task, done: status.isDone)
              }.buttonStyle(.plain)
            }
          }
        }
        if !local && failed {
          Text("Не удалось обновить результаты.").font(.subheadline)
          Button("Повторить поиск") {
            rows = []
            page = 1
            attempt += 1
          }
        } else if !local && loading {
          Text("Ищем задачи…").font(.subheadline).foregroundColor(TaktStyle.muted)
        } else if source.isEmpty {
          Text("Задачи не найдены").font(.subheadline).foregroundColor(TaktStyle.muted)
        } else if !local && rows.count < total {
          Button("Показать ещё") {
            page += 1
            attempt += 1
          }.frame(minHeight: 44)
        }
      }.padding(12)
    }
    .task(id: attempt) {
      guard !local else { return }
      loading = true
      failed = false
      do {
        if page == 1 { try await Task.sleep(nanoseconds: 280_000_000) }
        let result = try await board.api.searchBoard(
          projectID: board.project.id, query: query, page: page)
        try Task.checkCancellation()
        let next = rows + result.items
        let known = Set(board.statuses.map(\.id))
        guard Set(next.map(\.id)).count == next.count,
          next.allSatisfy({ known.contains($0.statusId) }),
          page == 1 || total == result.total
        else {
          failed = true
          loading = false
          return
        }
        rows = next
        total = result.total
      } catch {
        if Task.isCancelled { return }
        failed = true
        if case APIError.http(let status, _, _) = error, status == 401 || status == 403 {
          rows = []
          await board.load(quiet: true)
        }
      }
      loading = false
    }
  }
}
