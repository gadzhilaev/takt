import SwiftUI
import TaktCore
import UIKit
import UniformTypeIdentifiers

// Match the original Flutter Kanban presets, including older column color aliases.
private struct ColumnPalette {
  let accent: Color
  let fill: Color
  let border: Color
  init(_ value: String) {
    switch value.lowercased() {
    case "#607fa4", "#94a3b8", "#7892b2":
      accent = Color(hex: "607FA4")
      fill = TaktStyle.adaptive(0xE4EAF2, 0x2A333D)
      border = TaktStyle.adaptive(0xC5D0DC, 0x445363)
    case "#347fa4", "#315f72", "#4b8caf":
      accent = Color(hex: "347FA4")
      fill = TaktStyle.adaptive(0xE0ECF3, 0x26343C)
      border = TaktStyle.adaptive(0xB5CBD8, 0x3A5564)
    case "#9062b8", "#5c7380", "#9774bd":
      accent = Color(hex: "9062B8")
      fill = TaktStyle.adaptive(0xECE4F4, 0x302836)
      border = TaktStyle.adaptive(0xD2C2E0, 0x4E4258)
    case "#398a62", "#2f6b4f", "#4b9873":
      accent = Color(hex: "398A62")
      fill = TaktStyle.adaptive(0xE2F0E8, 0x28352F)
      border = TaktStyle.adaptive(0xBDD4C6, 0x3D5448)
    default:
      accent = Color(hex: value)
      fill = accent.opacity(0.08)
      border = accent.opacity(0.32)
    }
  }
}

struct TaktBoardColumn: View {
  let status: Status
  let tasks: [TaskRecord]
  let total: Int
  let editable: Bool
  let busy: Bool
  let configure: () -> Void
  let create: () -> Void
  let open: (String) -> Void
  let more: () -> Void
  var body: some View {
    let colors = ColumnPalette(status.color)
    let shape = RoundedRectangle(cornerRadius: 8)
    LazyVStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Text(status.name).font(.subheadline.weight(.semibold))
          .foregroundColor(TaktStyle.ink).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        Text(String(total)).font(.caption.bold()).foregroundColor(TaktStyle.muted)
          .fixedSize().padding(.horizontal, 7).padding(.vertical, 3)
          .background(TaktStyle.surface.opacity(0.68), in: Capsule())
        if editable {
          Button(action: create) {
            Image(systemName: "plus").frame(width: 44, height: 44).contentShape(Rectangle())
          }
          .foregroundColor(TaktStyle.teal).accessibilityLabel("Добавить задачу в «\(status.name)»")
          .disabled(busy)
          Button(action: configure) {
            Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
          }
          .foregroundColor(TaktStyle.muted)
          .accessibilityLabel("Настроить столбец «\(status.name)»").disabled(busy)
        }
      }.padding(.leading, 6).padding(.trailing, editable ? 0 : 6).frame(minHeight: 40)
      ForEach(tasks) { task in
        Button {
          open(task.id)
        } label: {
          BoardCard(task: task, done: status.isDone)
        }
        .buttonStyle(.plain).boardFrame(.card(task.id))
      }
      if tasks.count < total {
        Button(action: more) {
          Text(busy ? "Загрузка…" : "Ещё задачи").font(.footnote.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 44)
        }.disabled(busy)
      }
    }.padding(.horizontal, 7).padding(.bottom, tasks.isEmpty ? 0 : 7)
      .background(colors.fill).overlay(shape.strokeBorder(colors.border))
      .overlay(alignment: .top) { colors.accent.frame(height: 3) }.clipShape(shape)
  }
}

struct BoardCard: View {
  let task: TaskRecord
  let done: Bool
  private var badge: (String, Color, Color) {
    switch task.priority {
    case "urgent":
      ("Срочная", TaktStyle.adaptive(0xB53636, 0xFFAAAA), TaktStyle.adaptive(0xFCE8E8, 0x562D34))
    case "high":
      ("Важная", TaktStyle.adaptive(0x995B08, 0xF9C879), TaktStyle.adaptive(0xFFF0D5, 0x49391F))
    default:
      (
        task.priority == "low" ? "Низкая" : "Обычная", TaktStyle.adaptive(0x326E8B, 0xA6D7EF),
        TaktStyle.adaptive(0xE4F0F5, 0x244253)
      )
    }
  }
  var body: some View {
    let (label, ink, fill) = badge
    let shape = RoundedRectangle(cornerRadius: 8)
    let metadata = CardMetadata(task, done: done)
    VStack(alignment: .leading, spacing: 7) {
      Text(task.title).font(.subheadline.weight(.semibold))
        .foregroundColor(done ? TaktStyle.muted : TaktStyle.ink)
        .lineLimit(2).truncationMode(.tail).accessibilityLabel(task.title)
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 8) {
        Text(label).font(.caption2.weight(.semibold)).foregroundColor(ink)
          .padding(.horizontal, 7).padding(.vertical, 3).background(fill, in: Capsule())
        TimelineView(.periodic(from: .now, by: 60)) { context in
          if let value = metadata.elapsed(at: context.date) {
            Label(value, systemImage: done ? "checkmark.circle" : "clock")
          } else if done {
            Label("Готово", systemImage: "checkmark.circle")
          }
        }
      }.font(.caption).foregroundColor(TaktStyle.muted)
      if metadata.blocked {
        let color = TaktStyle.adaptive(0x98611D, 0xE0A146)
        Label("Застряла", systemImage: "pause.circle")
          .font(.caption2.weight(.semibold)).foregroundColor(color)
          .padding(.horizontal, 7).padding(.vertical, 3).background(
            color.opacity(0.12), in: Capsule())
        if let reason = metadata.reason {
          Text(reason).font(.caption).foregroundColor(TaktStyle.muted).lineLimit(2)
            .fixedSize(horizontal: false, vertical: true).padding(.leading, 7)
            .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 2) }
        }
      }
      if let description = task.description, !description.isEmpty {
        Text(description).lineLimit(2).font(.caption).foregroundColor(TaktStyle.muted)
          .fixedSize(horizontal: false, vertical: true)
      }
      if metadata.due != nil {
        TimelineView(.periodic(from: .now, by: 60)) { context in
          let overdue = metadata.overdue(at: context.date)
          if let deadline = metadata.deadline(at: context.date) {
            Label(deadline, systemImage: overdue ? "exclamationmark.triangle" : "calendar")
              .font(.caption).foregroundColor(overdue ? TaktStyle.error : TaktStyle.muted)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      if let result = task.resultText, !result.isEmpty {
        Text(result).font(.caption).lineLimit(1).foregroundColor(TaktStyle.muted)
      }
      let count = (task.attachments?.count ?? 0) + (task.resultAttachments?.count ?? 0)
      let people = task.assignees ?? []
      if !people.isEmpty || count > 0 {
        HStack(spacing: 4) {
          ForEach(people.prefix(3)) { person in
            Text(String(person.name.prefix(1)).uppercased()).font(.caption2.bold())
              .foregroundColor(.white).padding(5).frame(minWidth: 23, minHeight: 23)
              .background(TaktStyle.primary, in: Circle()).accessibilityLabel(person.name)
          }
          if people.count > 3 { Text("+\(people.count-3)") }
          Spacer()
          if count > 0 { Label(String(count), systemImage: "paperclip") }
        }.font(.caption).foregroundColor(TaktStyle.muted)
      }
    }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(TaktStyle.surface)
      .overlay(shape.strokeBorder(TaktStyle.line))
      .overlay(alignment: .leading) { ink.frame(width: 3) }.clipShape(shape).contentShape(shape)
  }
}
