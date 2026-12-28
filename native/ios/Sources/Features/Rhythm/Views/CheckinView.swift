import SwiftUI
import TaktCore
import UIKit
import UniformTypeIdentifiers

private enum CheckinAnswerChoice: String, CaseIterable, Identifiable {
  case done
  case inProgress = "in_progress"
  case blocked
  var id: String { rawValue }
  var title: String {
    switch self {
    case .done: "Сделал"
    case .inProgress: "В работе"
    case .blocked: "Застрял"
    }
  }
  var symbol: String {
    switch self {
    case .done: "checkmark.circle"
    case .inProgress: "circle.lefthalf.filled"
    case .blocked: "exclamationmark.triangle"
    }
  }
}

struct CheckinView: View {
  let project: Project
  let api: TaktAPI
  let onAnswered: () async -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var checkin: Checkin?
  @State private var canStart = false
  @State private var choices: [String: CheckinAnswerChoice] = [:]
  @State private var reasons: [String: String] = [:]
  @State private var loading = true
  @State private var saving = false
  @State private var error: String?
  @State private var inspected: String?

  var body: some View {
    NavigationView {
      Group {
        if loading && checkin == nil {
          ProgressView("Загружаем чек-ин…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let checkin {
          Form {
            Section("Задачи · \(project.name)") {
              ForEach(checkin.items) { item in
                VStack(alignment: .leading, spacing: 9) {
                  Button {
                    Task { await inspect(item.taskId) }
                  } label: {
                    VStack(alignment: .leading, spacing: 4) {
                      Text(item.title).font(.body.weight(.medium)).foregroundStyle(TaktStyle.ink)
                      Text(
                        [item.status?.name, item.dueDate.map { "Срок: \($0.prefix(10))" }]
                          .compactMap { $0 }.joined(separator: " · ")
                      )
                      .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                  }.buttonStyle(.plain).accessibilityHint("Открыть подробности задачи")
                  if let old = item.answer {
                    Text("Сохранено: \(answerTitle(old))").font(.caption).foregroundStyle(
                      .secondary)
                  }
                  ForEach(CheckinAnswerChoice.allCases) { choice in
                    Button {
                      choices[item.taskId] = choice
                    } label: {
                      Label(
                        choice.title,
                        systemImage: choices[item.taskId] == choice
                          ? "checkmark.circle.fill" : choice.symbol
                      )
                      .frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.bordered).tint(
                      choices[item.taskId] == choice ? TaktStyle.teal : .gray
                    )
                    .accessibilityAddTraits(choices[item.taskId] == choice ? .isSelected : [])
                  }
                  if choices[item.taskId] == .blocked {
                    TextEditor(
                      text: Binding(
                        get: { reasons[item.taskId] ?? item.reason ?? "" },
                        set: { reasons[item.taskId] = String($0.prefix(280)) }
                      )
                    ).frame(minHeight: 72).accessibilityLabel("Причина блокировки, до 280 символов")
                    Text("\((reasons[item.taskId] ?? item.reason ?? "").count)/280")
                      .font(.caption2).foregroundStyle(.secondary).frame(
                        maxWidth: .infinity, alignment: .trailing)
                  }
                }.padding(.vertical, 4)
              }
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
            if !choices.isEmpty {
              Section { Button("Сохранить ответы") { Task { await save() } }.disabled(saving) }
            }
          }
        } else {
          VStack(spacing: 12) {
            Image(systemName: "checkmark.circle").font(.largeTitle).foregroundStyle(TaktStyle.teal)
            Text(error ?? "Чек-ин не назначен").font(.headline)
            Text(
              canStart
                ? "Можно начать чек-ин сейчас." : "Для этого проекта сейчас нет задач для чек-ина."
            )
            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if canStart {
              Button("Пройти сейчас") { Task { await start() } }.buttonStyle(.borderedProminent)
                .tint(TaktStyle.teal).disabled(saving)
            }
            if error != nil { Button("Повторить") { Task { await load() } } }
          }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .navigationTitle("Чек-ин")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
      .onAppear { Task { await load() } }
      .refreshable { await load() }
    }
    .alert(
      "Задача", isPresented: Binding(get: { inspected != nil }, set: { if !$0 { inspected = nil } })
    ) {
      Button("Закрыть", role: .cancel) { inspected = nil }
    } message: {
      Text(inspected ?? "")
    }
  }
  private func answerTitle(_ value: String) -> String {
    switch value {
    case "done": "Сделал"
    case "in_progress": "В работе"
    case "blocked": "Застрял"
    default: value
    }
  }
  private func load() async {
    loading = true
    error = nil
    defer { loading = false }
    do {
      let result = try await api.currentCheckin(projectID: project.id)
      checkin = result.0
      canStart = result.1
      if let current = result.0 {
        choices = Dictionary(
          uniqueKeysWithValues: current.items.compactMap { item in
            guard let answer = item.answer, let value = CheckinAnswerChoice(rawValue: answer) else {
              return nil
            }
            return (item.taskId, value)
          })
      }
    } catch { self.error = error.localizedDescription }
  }
  private func start() async {
    saving = true
    error = nil
    defer { saving = false }
    do {
      checkin = try await api.startCheckin(projectID: project.id)
      canStart = false
    } catch { self.error = error.localizedDescription }
  }
  private func save() async {
    guard let checkin else { return }
    saving = true
    error = nil
    defer { saving = false }
    do {
      let payload = checkin.items.compactMap { item -> [String: String]? in
        guard let choice = choices[item.taskId] else { return nil }
        let reason = (reasons[item.taskId] ?? item.reason ?? "").trimmingCharacters(
          in: .whitespacesAndNewlines)
        if item.answer == choice.rawValue && (choice != .blocked || (item.reason ?? "") == reason) {
          return nil
        }
        var value = ["task_id": item.taskId, "answer": choice.rawValue]
        if choice == .blocked && !reason.isEmpty { value["reason"] = reason }
        return value
      }
      guard !payload.isEmpty else {
        await load()
        return
      }
      let updated = try await api.answerCheckin(id: checkin.id, answers: payload)
      self.checkin = updated
      choices = Dictionary(
        uniqueKeysWithValues: updated.items.compactMap { item in
          guard let answer = item.answer, let value = CheckinAnswerChoice(rawValue: answer) else {
            return nil
          }
          return (item.taskId, value)
        })
      reasons.removeAll()
      await onAnswered()
    } catch { self.error = error.localizedDescription }
  }
  private func inspect(_ id: String) async {
    do {
      let task = try await api.task(id: id)
      inspected = [task.title, task.description ?? "", task.resultText ?? ""].filter { !$0.isEmpty }
        .joined(separator: "\n\n")
    } catch let caught { self.error = caught.localizedDescription }
  }
}
