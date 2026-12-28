import AuthenticationServices
import CryptoKit
import SwiftUI
import TaktCore
import UIKit

@MainActor
private final class NativeOAuthCoordinator: NSObject, ObservableObject,
  ASWebAuthenticationPresentationContextProviding
{
  var session: ASWebAuthenticationSession?
  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
      ?? ASPresentationAnchor()
  }
  private var pending: CheckedContinuation<URL, Error>?
  private func finish(_ result: Result<URL, Error>) {
    let continuation = pending
    pending = nil
    session = nil
    continuation?.resume(with: result)
  }
  func open(_ url: URL) async throws -> URL {
    guard pending == nil else { throw APIError.server("Вход уже начат") }
    return try await withCheckedThrowingContinuation { continuation in
      pending = continuation
      let auth = ASWebAuthenticationSession(url: url, callbackURLScheme: "taktnative") {
        [weak self] url, error in
        Task { @MainActor in
          if let url {
            self?.finish(.success(url))
          } else {
            self?.finish(.failure(error ?? CancellationError()))
          }
        }
      }
      auth.presentationContextProvider = self
      auth.prefersEphemeralWebBrowserSession = true
      session = auth
      if !auth.start() { finish(.failure(APIError.server("Не удалось открыть окно входа"))) }
    }
  }
}

struct NativeOAuthButtons: View {
  let providers: [OAuthProvider]
  let api: TaktAPI
  @Binding var busy: Bool
  let onLogin: ((User, Session)) async -> Void
  let onError: (String) -> Void
  @StateObject private var coordinator = NativeOAuthCoordinator()
  private struct AppleAttempt {
    let nonce: String
    let generation: Task<UInt64, Never>
  }
  @State private var appleAttempt: AppleAttempt?

  var body: some View {
    if !providers.isEmpty {
      VStack(spacing: 8) {
        if providers.contains(.apple) {
          SignInWithAppleButton(
            .continue,
            onRequest: { request in
              busy = true
              let nonce = SHA256.hash(data: Data(UUID().uuidString.utf8)).map {
                String(format: "%02x", $0)
              }.joined()
              request.nonce = nonce
              request.requestedScopes = [.fullName, .email]
              appleAttempt = AppleAttempt(
                nonce: nonce, generation: Task { await api.sessionGeneration() })
            },
            onCompletion: { result in
              guard let attempt = appleAttempt else { return }
              appleAttempt = nil
              Task { await completeApple(result, attempt: attempt) }
            }
          ).signInWithAppleButtonStyle(.white)
            .frame(height: 48).clipShape(Capsule()).overlay(
              Capsule().strokeBorder(TaktStyle.strongLine, lineWidth: 1)
            ).clipShape(Capsule())
        }
        ForEach(providers.filter { $0 != .apple }) { provider in
          Button {
            guard !busy else { return }
            busy = true
            Task { await begin(provider) }
          } label: {
            HStack(spacing: 10) {
              TaktStyle.image(provider == .vk ? "LoginVK" : "LoginYandex")
                .resizable().scaledToFit().frame(width: 22, height: 22).accessibilityHidden(true)
              Text(provider == .vk ? "Продолжить с VK ID" : "Продолжить с Яндекс ID")
                .font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 12).padding(.vertical, 8)
              .frame(maxWidth: .infinity, minHeight: 48).foregroundColor(TaktStyle.ink)
              .background(Capsule().fill(TaktStyle.panel))
              .overlay(Capsule().strokeBorder(TaktStyle.strongLine)).clipShape(Capsule())
              .contentShape(Capsule())
          }.buttonStyle(.plain)
        }
      }.disabled(busy)
    }
  }

  @MainActor private func completeApple(
    _ result: Result<ASAuthorization, Error>, attempt: AppleAttempt
  ) async {
    defer { busy = false }
    do {
      guard let data = try result.get().credential as? ASAuthorizationAppleIDCredential,
        let token = data.identityToken, let idToken = String(data: token, encoding: .utf8)
      else { throw APIError.server("Apple не вернула подтверждение входа. Повторите попытку.") }
      let name = [data.fullName?.givenName, data.fullName?.familyName]
        .compactMap { $0 }.joined(separator: " ")
      let account = try await api.completeAppleOAuth(
        idToken: idToken, nonce: attempt.nonce,
        displayName: name.isEmpty ? nil : name, expectedGeneration: await attempt.generation.value)
      await onLogin(account)
    } catch let error as ASAuthorizationError where error.code == .canceled {
      return
    } catch { onError(error.localizedDescription) }
  }

  @MainActor private func begin(_ provider: OAuthProvider) async {
    defer { busy = false }
    do {
      let (start, expectedGeneration) = try await api.startNativeOAuth(provider: provider)
      let callback = try await coordinator.open(start.authorizeURL)
      let account = try await api.completeNativeOAuth(
        provider: provider, start: start,
        callbackURL: callback, expectedGeneration: expectedGeneration)
      await onLogin(account)
    } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
      return
    } catch { onError(error.localizedDescription) }
  }
}
