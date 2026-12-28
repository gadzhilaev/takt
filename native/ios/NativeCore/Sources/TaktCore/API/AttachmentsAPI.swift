import Foundation

private struct UploadedTaskEnvelope: Decodable { let task: TaskRecord }

extension TaktAPI {
  public func uploadAttachment(taskID: String, fileURL: URL, isResult: Bool) async throws
    -> TaskRecord
  {
    let values = try fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
    guard values.isRegularFile == true, let size = values.fileSize else {
      throw APIError.server("Выберите файл")
    }
    guard size <= 20 * 1024 * 1024 else {
      throw APIError.server("Файл должен быть не больше 20 МБ")
    }
    let boundary = "Takt-\(UUID().uuidString)"
    let uploadURL = FileManager.default.temporaryDirectory.appendingPathComponent(
      "takt-upload-\(UUID().uuidString).body")
    defer { try? FileManager.default.removeItem(at: uploadURL) }
    let output = try FileHandle(forWritingTo: createEmptyFile(at: uploadURL))
    defer { try? output.close() }
    let filename = fileURL.lastPathComponent
      .replacingOccurrences(of: "\r", with: "_")
      .replacingOccurrences(of: "\n", with: "_")
      .replacingOccurrences(of: "\"", with: "_")
      .replacingOccurrences(of: "\\", with: "_")
    let contentType = contentTypeFor(filename)
    let prefix =
      "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(contentType)\r\n\r\n"
    try output.write(contentsOf: Data(prefix.utf8))
    let input = try FileHandle(forReadingFrom: fileURL)
    defer { try? input.close() }
    while let chunk = try input.read(upToCount: 64 * 1024), !chunk.isEmpty {
      try output.write(contentsOf: chunk)
    }
    try output.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
    var req = request(
      "/api/v1/tasks/\(taskID)/attachments?is_result=\(isResult ? "true" : "false")", method: "POST"
    )
    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    let data = try await authorizedUpload(req, from: uploadURL)
    return try JSONDecoder.takt.decode(UploadedTaskEnvelope.self, from: data).task
  }
  public func deleteAttachment(taskID: String, attachmentID: String) async throws -> TaskRecord {
    let req = request("/api/v1/tasks/\(taskID)/attachments/\(attachmentID)", method: "DELETE")
    let result: UploadedTaskEnvelope = try await authorizedRequest(
      req, as: UploadedTaskEnvelope.self)
    return result.task
  }
  public func downloadAttachment(taskID: String, attachmentID: String) async throws -> URL {
    try await downloadToDisk("/api/v1/tasks/\(taskID)/attachments/\(attachmentID)/download")
  }
  public func downloadAttachmentsZip(taskID: String, isResult: Bool) async throws -> URL {
    try await downloadToDisk(
      "/api/v1/tasks/\(taskID)/attachments.zip?is_result=\(isResult ? "true" : "false")")
  }
  private func createEmptyFile(at url: URL) throws -> URL {
    guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
      throw APIError.server("Не удалось подготовить загрузку файла")
    }
    return url
  }
  private func contentTypeFor(_ filename: String) -> String {
    switch URL(fileURLWithPath: filename).pathExtension.lowercased() {
    case "pdf": "application/pdf"
    case "png": "image/png"
    case "jpg", "jpeg": "image/jpeg"
    case "heic": "image/heic"
    case "txt": "text/plain"
    case "zip": "application/zip"
    default: "application/octet-stream"
    }
  }
  private func authorizedUpload(_ request: URLRequest, from fileURL: URL) async throws -> Data {
    let (data, response) = try await performAuthorized(request) { req in
      try await self.urlSession.upload(for: req, fromFile: fileURL)
    }
    guard (200..<300).contains(response.statusCode) else {
      throw serverError(data, status: response.statusCode)
    }
    return data
  }
  private func downloadToDisk(_ path: String) async throws -> URL {
    let (temporary, final) = try await performAuthorized(
      request(path, method: "GET"), discard: { try? FileManager.default.removeItem(at: $0) },
      send: { try await self.urlSession.download(for: $0) })
    defer { try? FileManager.default.removeItem(at: temporary) }
    guard (200..<300).contains(final.statusCode) else {
      throw serverError(try Data(contentsOf: temporary), status: final.statusCode)
    }
    let name = suggestedFilename(final) ?? URL(fileURLWithPath: path).lastPathComponent
    let safeName = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(
      of: "\\", with: "_")
    let destination = FileManager.default.temporaryDirectory.appendingPathComponent(
      "\(UUID().uuidString)-\(safeName)")
    try FileManager.default.moveItem(at: temporary, to: destination)
    return destination
  }
  private func suggestedFilename(_ response: HTTPURLResponse) -> String? {
    guard let value = response.value(forHTTPHeaderField: "Content-Disposition") else { return nil }
    if let range = value.range(of: "filename*=UTF-8''", options: .caseInsensitive) {
      return String(value[range.upperBound...]).removingPercentEncoding
    }
    if let range = value.range(of: "filename=", options: .caseInsensitive) {
      return value[range.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: "\"; "))
    }
    return nil
  }
}
