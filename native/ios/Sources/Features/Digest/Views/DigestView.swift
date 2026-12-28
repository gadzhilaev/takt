import SwiftUI
import TaktCore
import UIKit
import UniformTypeIdentifiers

struct DigestView: View {
  let project: Project
  let api: TaktAPI
  @Environment(\.dismiss) private var dismiss
  @State private var period = "week"
  @State private var digest: Digest?
  @State private var loading = true
  @State private var saving = false
  @State private var error: String?
  @State private var inspected: String?
  var body: some View {
    NavigationView {
      Group {
        if loading && digest == nil {
          ProgressView("Загружаем сводку…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let digest {
          List {
            Section {
              Picker("Период", selection: $period) {
                Text("День").tag("day")
                Text("Неделя").tag("week")
                Text("Месяц").tag("month")
              }.pickerStyle(.segmented).onChange(of: period) { _ in Task { await load() } }
              Text("\(digest.period.start) — \(digest.period.end)").font(.caption).foregroundStyle(
                .secondary)
            }
            Section("Итоги") {
              metric("Сделано", digest.summary.done)
              metric("Застряло", digest.summary.stuck)
              metric("Скоро срок", digest.summary.dueSoon)
              if let participation = digest.summary.participation {
                metric("Участие в чек-инах", participation, suffix: "%")
              }
            }
            if let bottleneck = digest.bottleneck {
              Section("Узкое место") {
                Text("\(bottleneck.name) · в среднем \(Int(bottleneck.avgHours.rounded())) ч.")
              }
            }
            taskSection("Застряло", tasks: digest.stuck)
            taskSection("Просрочено", tasks: digest.overdue)
            taskSection("Скоро срок", tasks: digest.dueSoon)
            taskSection("Сделано", tasks: digest.done)
            Section("Чек-ины") {
              Text(
                digest.rhythm.enabled
                  ? "Ответили: \(digest.rhythm.answered) из \(digest.rhythm.total)"
                  : "Чек-ины в проекте выключены")
            }
            Section("Уведомления") {
              Toggle(
                "Получать сводку",
                isOn: Binding(
                  get: { digest.viewer.subscribed },
                  set: { value in Task { await subscribe(value) } })
              )
              .disabled(saving).accessibilityHint("Настройка подписки на сводку проекта")
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
          }.refreshable { await load() }
        } else {
          VStack(spacing: 12) {
            Image(systemName: "chart.bar").font(.largeTitle).foregroundStyle(TaktStyle.teal)
            Text(error ?? "Сводка недоступна").font(.headline)
            Button("Повторить") { Task { await load() } }
          }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .navigationTitle("Сводка проекта")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
      .onAppear { Task { await load() } }
    }
    .alert(
      "Задача", isPresented: Binding(get: { inspected != nil }, set: { if !$0 { inspected = nil } })
    ) {
      Button("Закрыть", role: .cancel) { inspected = nil }
    } message: {
      Text(inspected ?? "")
    }
  }
  private func metric(_ title: String, _ value: Int, suffix: String = "") -> some View {
    HStack {
      Text(title)
      Spacer()
      Text("\(value)\(suffix)").foregroundStyle(.secondary)
    }
  }
  @ViewBuilder private func taskSection(_ title: String, tasks: [DigestTask]) -> some View {
    if !tasks.isEmpty {
      Section(title) {
        ForEach(tasks) { task in
          Button {
            Task { await inspect(task.taskId) }
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              Text(task.title).foregroundStyle(TaktStyle.ink)
              Text(
                [task.status, task.reason, task.dueDate.map { "Срок: \($0.prefix(10))" }].compactMap
                { $0 }.joined(separator: " · ")
              ).font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
          }.buttonStyle(.plain).accessibilityHint("Открыть подробности задачи")
        }
      }
    }
  }
  private func load() async {
    loading = true
    error = nil
    defer { loading = false }
    do { digest = try await api.digest(projectID: project.id, period: period) } catch {
      self.error = error.localizedDescription
    }
  }
  private func subscribe(_ value: Bool) async {
    saving = true
    defer { saving = false }
    do {
      _ = try await api.setDigestSubscribed(projectID: project.id, subscribed: value)
      await load()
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
