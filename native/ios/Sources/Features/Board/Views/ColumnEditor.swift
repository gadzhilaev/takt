import SwiftUI
import TaktCore

struct ColumnEditor: View {
  let existing: Status?
  @ObservedObject var board: BoardStore
  let userID: String
  let onSaved: (String?) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var draft: ColumnSettings
  @State private var working = false
  @State private var confirmRemoval = false
  @State private var destination: String?
  @State private var failure: String?
  @FocusState private var typing: Bool
  private let labels = [
    "Серо-синий", "Синий", "Фиолетовый", "Зелёный", "Серый", "Песочный", "Красный",
    "Бирюзовый", "Оранжевый", "Индиго",
  ]

  init(existing: Status?, board: BoardStore, userID: String, onSaved: @escaping (String?) -> Void) {
    self.existing = existing
    self.board = board
    self.userID = userID
    self.onSaved = onSaved
    _draft = State(initialValue: ColumnSettings(existing: existing, columns: board.statuses))
  }

  private var allowed: Bool {
    !working && !board.accessRevoked && board.project.canEdit(userID: userID)
      && (existing == nil || board.statuses.contains(where: { $0.id == existing?.id }))
  }
  private var count: Int { existing.flatMap { board.totals[$0.id] } ?? 0 }
  private var choices: [Status] { board.statuses.filter { $0.id != existing?.id } }
  private var target: Status? { choices.first { $0.id == destination } }
  private var canSave: Bool { allowed && draft.valid && !draft.fields(previous: existing).isEmpty }

  var body: some View {
    NavigationView {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          field
          swatches
          Toggle(isOn: $draft.done) {
            VStack(alignment: .leading, spacing: 4) {
              Text("Завершающий столбец").font(.subheadline.weight(.semibold))
              Text("Задачи в этом столбце считаются выполненными.")
                .font(.footnote).foregroundColor(TaktStyle.muted)
            }
          }
          .accessibilityLabel("Завершающий столбец").tint(TaktStyle.teal)
          if let existing { removeControls(existing) }
          if let failure {
            Text(failure).foregroundColor(TaktStyle.error).font(.subheadline)
              .fixedSize(horizontal: false, vertical: true)
          }
          if working { ProgressView("Сохраняем…") }
        }
        .padding(16).foregroundColor(TaktStyle.ink)
        .background(TaktStyle.surface, in: RoundedRectangle(cornerRadius: 12))
        .padding(12)
      }
      .background(TaktStyle.canvas.ignoresSafeArea())
      .navigationTitle(existing == nil ? "Новый столбец" : "Столбец")
      .navigationBarTitleDisplayMode(.inline)
      .disabled(!allowed)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            dismiss()
          } label: {
            Image(systemName: "xmark")
          }
          .accessibilityLabel("Отменить изменения").disabled(working)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            Task { await save() }
          } label: {
            Image(systemName: "checkmark")
          }
          .accessibilityLabel("Сохранить столбец").disabled(!canSave)
        }
      }
      .alert("Удалить столбец?", isPresented: $confirmRemoval) {
        Button("Отмена", role: .cancel) {}
        Button("Удалить", role: .destructive) { Task { await remove() } }
      } message: {
        if let target, count > 0 {
          Text(
            count == 1
              ? "Задача перейдёт в «\(target.name)»."
              : "Все задачи перейдут в «\(target.name)». Всего задач — \(count).")
        } else {
          Text("Столбец «\(existing?.name ?? "")» будет удалён.")
        }
      }
    }
    .navigationViewStyle(.stack).interactiveDismissDisabled(working)
  }

  private var field: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text("Название").font(.subheadline.weight(.semibold))
      TextField("Название столбца", text: $draft.name)
        .focused($typing).submitLabel(.done).onSubmit { typing = false }
        .disableAutocorrection(true)
        .padding(12).background(TaktStyle.canvas, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("Название столбца")
      if draft.title.unicodeScalars.count > 100 {
        Text("Не более 100 символов").font(.footnote).foregroundColor(TaktStyle.error)
      }
    }
  }

  private var swatches: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text("Цвет").font(.subheadline.weight(.semibold))
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 3) {
        ForEach(Array(ColumnSettings.accents.enumerated()), id: \.offset) { index, color in
          let selected = draft.color.uppercased() == color
          Button {
            typing = false
            draft.color = color
          } label: {
            Circle().fill(Color(hex: color)).frame(width: 32, height: 32)
              .overlay {
                if selected {
                  Image(systemName: "checkmark").font(.body.bold()).foregroundColor(.white)
                }
              }
              .frame(width: 44, height: 44).contentShape(Rectangle())
          }
          .accessibilityLabel(labels[index])
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
    }
  }

  @ViewBuilder private func removeControls(_ current: Status) -> some View {
    Divider()
    if choices.isEmpty {
      Text("Последний столбец проекта нельзя удалить.").font(.footnote).foregroundColor(
        TaktStyle.muted)
    } else {
      if count > 0 {
        Text(
          count == 1 ? "Куда перенести задачу при удалении?" : "Куда перенести задачи при удалении?"
        )
        .font(.footnote).foregroundColor(TaktStyle.muted)
        Menu {
          ForEach(choices) { status in
            Button(status.name) { destination = status.id }
          }
        } label: {
          HStack {
            Text(target?.name ?? "Выберите столбец")
            Spacer()
            Image(systemName: "chevron.down")
          }.frame(minHeight: 44).foregroundColor(TaktStyle.teal)
        }
        .accessibilityLabel("Куда перенести задачи")
        .accessibilityValue(target?.name ?? "Не выбрано")
      }
      Button("Удалить столбец", role: .destructive) {
        typing = false
        confirmRemoval = true
      }
      .frame(minHeight: 44)
      .foregroundColor(count > 0 && target == nil ? TaktStyle.muted : TaktStyle.error)
      .disabled(
        !ColumnSettings.canRemove(
          current.id, movingTo: count == 0 ? nil : destination,
          total: count, columns: board.statuses))
    }
  }

  @MainActor private func save() async {
    guard canSave else { return }
    working = true
    failure = nil
    typing = false
    do {
      let result = try await board.api.saveColumn(draft, in: board.project.id, previous: existing)
      await board.reloadColumns()
      onSaved(result.id)
      dismiss()
    } catch { failure = TaskActionError.message(error) }
    working = false
  }

  @MainActor private func remove() async {
    guard allowed, let existing else { return }
    working = true
    failure = nil
    do {
      let moveTo = count == 0 ? nil : destination
      _ = try await board.api.deleteColumn(
        existing.id, movingTo: moveTo, total: count, columns: board.statuses)
      await board.reloadColumns()
      onSaved(moveTo ?? board.statuses.first?.id)
      dismiss()
    } catch {
      failure = TaskActionError.message(error)
      await board.load(quiet: true)
    }
    working = false
  }
}
