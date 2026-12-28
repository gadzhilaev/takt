import SwiftUI
import TaktCore
import UIKit
import UniformTypeIdentifiers

struct AttachmentSection: View {
  let title: String
  let taskID: String
  let attachments: [TaskAttachment]
  let isResult: Bool
  let editable: Bool
  let api: TaktAPI
  let onUploadStateChanged: (Bool) -> Void
  let onTaskUpdated: (TaskRecord) -> Void
  @State private var importing = false
  @State private var uploading = false
  @State private var busyDownload: String?
  @State private var shareURL: URL?
  @State private var error: String?
  var body: some View {
    Section(title) {
      ForEach(attachments) { attachment in
        HStack(spacing: 10) {
          Image(systemName: attachment.isImage ? "photo" : "doc")
            .foregroundStyle(TaktStyle.teal).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 3) {
            Text(attachment.filename).lineLimit(2)
            Text(fileSize(attachment.sizeBytes)).font(.caption).foregroundStyle(.secondary)
          }
          Spacer(minLength: 4)
          Button {
            Task { await download(attachment) }
          } label: {
            if busyDownload == attachment.id {
              ProgressView()
            } else {
              Image(systemName: "square.and.arrow.down")
            }
          }.accessibilityLabel("Открыть или сохранить \(attachment.filename)")
            .disabled(busyDownload != nil)
        }
      }
      if !attachments.isEmpty {
        Button {
          Task { await downloadZip() }
        } label: {
          Label(
            busyDownload == "zip" ? "Готовим ZIP…" : "Скачать все ZIP", systemImage: "archivebox")
        }.disabled(busyDownload != nil)
      }
      if editable {
        Button {
          importing = true
        } label: {
          Label(uploading ? "Загружаем…" : "Добавить файл", systemImage: "paperclip")
        }.disabled(uploading || busyDownload != nil)
      }
      if let error { Text(error).font(.caption).foregroundStyle(.red) }
      if attachments.isEmpty && !editable { Text("Файлов нет").foregroundStyle(.secondary) }
    }
    .fileImporter(
      isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: false
    ) { result in
      switch result {
      case .success(let urls): if let url = urls.first { Task { await upload(url) } }
      case .failure(let caught): error = caught.localizedDescription
      }
    }
    .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
      if let shareURL { ShareFileController(url: shareURL) }
    }
  }
  private func upload(_ url: URL) async {
    uploading = true
    onUploadStateChanged(true)
    error = nil
    defer {
      uploading = false
      onUploadStateChanged(false)
    }
    let hasAccess = url.startAccessingSecurityScopedResource()
    defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
    do {
      let updated = try await api.uploadAttachment(taskID: taskID, fileURL: url, isResult: isResult)
      onTaskUpdated(updated)
    } catch { self.error = error.localizedDescription }
  }
  private func download(_ attachment: TaskAttachment) async {
    busyDownload = attachment.id
    error = nil
    defer { busyDownload = nil }
    do {
      shareURL = try await api.downloadAttachment(taskID: taskID, attachmentID: attachment.id)
    } catch { self.error = error.localizedDescription }
  }
  private func downloadZip() async {
    busyDownload = "zip"
    error = nil
    defer { busyDownload = nil }
    do { shareURL = try await api.downloadAttachmentsZip(taskID: taskID, isResult: isResult) } catch
    { self.error = error.localizedDescription }
  }
  private func fileSize(_ bytes: Int) -> String {
    let megabytes = Double(bytes) / 1_048_576
    return megabytes < 1 ? "\(max(1, bytes / 1024)) КБ" : String(format: "%.1f МБ", megabytes)
  }
}

private struct ShareFileController: UIViewControllerRepresentable {
  let url: URL
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: [url], applicationActivities: nil)
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
