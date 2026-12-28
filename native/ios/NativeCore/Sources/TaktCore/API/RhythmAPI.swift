import Foundation

private struct CheckinsEnvelope: Decodable {
  let checkins: [Checkin]
  let pending: Int
  let startableProjectIds: [String]
}
private struct SubscriptionResult: Decodable { let subscribed: Bool }

extension TaktAPI {
  public func currentCheckin(projectID: String) async throws -> (Checkin?, Bool) {
    let value: CheckinsEnvelope = try await authorized(
      "/api/v1/rhythm/checkins/current?project_id=\(projectID)", as: CheckinsEnvelope.self)
    return (value.checkins.first, value.startableProjectIds.contains(projectID))
  }
  public func startCheckin(projectID: String) async throws -> Checkin {
    let req = request("/api/v1/rhythm/checkins/start?project_id=\(projectID)", method: "POST")
    let result: CheckinEnvelope = try await authorizedRequest(req, as: CheckinEnvelope.self)
    return result.checkin
  }
  public func answerCheckin(id: String, answers: [[String: String]]) async throws -> Checkin {
    var req = request("/api/v1/rhythm/checkins/\(id)/answer", method: "POST")
    req.httpBody = try JSONSerialization.data(withJSONObject: ["answers": answers])
    let result: CheckinEnvelope = try await authorizedRequest(req, as: CheckinEnvelope.self)
    return result.checkin
  }
  public func digest(projectID: String, period: String) async throws -> Digest {
    let value: DigestEnvelope = try await authorized(
      "/api/v1/projects/\(projectID)/digest?period=\(period)", as: DigestEnvelope.self)
    return value.digest
  }
  public func setDigestSubscribed(projectID: String, subscribed: Bool) async throws -> Bool {
    var req = request("/api/v1/projects/\(projectID)/digest-subscription", method: "PUT")
    req.httpBody = try JSONSerialization.data(withJSONObject: ["subscribed": subscribed])
    let result: SubscriptionResult = try await authorizedRequest(req, as: SubscriptionResult.self)
    return result.subscribed
  }
}
