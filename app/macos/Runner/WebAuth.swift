import AppKit
import AuthenticationServices
import Foundation

/// Platform errors contain no authorization URL or system error description.
enum PlatformWebAuthError: String, Error, Equatable {
  case cancelled
  case invalidRequest = "invalid_request"
  case failed
  case unsupported
}

/// The system-session boundary allows native contracts without a browser or window.
protocol WebAuthSession: AnyObject {
  var prefersEphemeralWebBrowserSession: Bool { get set }
  func start() -> Bool
  func cancel()
}

private final class SystemWebAuthSession: NSObject, WebAuthSession,
  ASWebAuthenticationPresentationContextProviding {
  private let session: ASWebAuthenticationSession
  private let anchor: NSWindow

  init(authURL: URL, callbackScheme: String, anchor: NSWindow,
       completion: @escaping (URL?, Error?) -> Void) {
    self.anchor = anchor
    session = ASWebAuthenticationSession(url: authURL,
      callbackURLScheme: callbackScheme, completionHandler: completion)
    super.init()
    session.presentationContextProvider = self
  }

  var prefersEphemeralWebBrowserSession: Bool {
    get { session.prefersEphemeralWebBrowserSession }
    set { session.prefersEphemeralWebBrowserSession = newValue }
  }

  func start() -> Bool { session.start() }
  func cancel() { session.cancel() }

  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    anchor
  }
}

/// Owns only one native session and its reply. Rust owns callback interpretation.
final class WebAuthenticator {
  typealias SessionFactory = (URL, String, @escaping (URL?, Error?) -> Void) throws -> WebAuthSession
  private let makeSession: SessionFactory
  private var active: Request?

  private final class Request {
    var session: WebAuthSession?
    var completion: ((Result<String, PlatformWebAuthError>) -> Void)?

    init(_ completion: @escaping (Result<String, PlatformWebAuthError>) -> Void) {
      self.completion = completion
    }
  }

  init(makeSession: @escaping SessionFactory) {
    self.makeSession = makeSession
  }

  convenience init(presentationAnchor: @escaping () -> NSWindow?) {
    self.init(makeSession: { url, scheme, completion in
      guard #available(macOS 10.15, *) else { throw PlatformWebAuthError.unsupported }
      guard let anchor = presentationAnchor() else { throw PlatformWebAuthError.failed }
      return SystemWebAuthSession(authURL: url, callbackScheme: scheme,
        anchor: anchor, completion: completion)
    })
  }

  static func isValidCustomCallbackScheme(_ scheme: String) -> Bool {
    guard let first = scheme.unicodeScalars.first, isAsciiAlpha(first) else { return false }
    guard scheme.unicodeScalars.dropFirst().allSatisfy({
      isAsciiAlpha($0) || ($0.value >= 48 && $0.value <= 57) || $0 == "+" || $0 == "-" || $0 == "."
    }) else { return false }
    let blocked: Set<String> = ["http", "https", "file", "data", "javascript", "about", "blob"]
    return !blocked.contains(scheme.lowercased())
  }

  private static func isAsciiAlpha(_ scalar: UnicodeScalar) -> Bool {
    (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 97 && scalar.value <= 122)
  }

  private static func validatedAuthURL(_ raw: String) -> URL? {
    guard !raw.unicodeScalars.contains(where: {
      CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
    }),
    let url = URL(string: raw),
    url.scheme?.lowercased() == "https",
    let host = url.host,
    !host.isEmpty else {
      return nil
    }
    return url
  }

  func open(authURL: String, callbackScheme: String,
            completion: @escaping (Result<String, PlatformWebAuthError>) -> Void) {
    onMain { [self] in
      guard Self.isValidCustomCallbackScheme(callbackScheme),
            let url = Self.validatedAuthURL(authURL) else {
        completion(.failure(.invalidRequest))
        return
      }
      guard active == nil else {
        completion(.failure(.failed))
        return
      }
      let request = Request(completion)
      active = request
      do {
        let session = try makeSession(url, callbackScheme) { [weak self, weak request] callback, error in
          self?.onMain { [weak self, weak request] in
            guard let self, let request, self.active === request else { return }
            let outcome: Result<String, PlatformWebAuthError>
            if let error {
              let system = error as NSError
              let cancelled = system.domain == ASWebAuthenticationSessionError.errorDomain
                && system.code == ASWebAuthenticationSessionError.Code.canceledLogin.rawValue
              outcome = .failure(cancelled ? .cancelled : .failed)
            } else if let callback {
              outcome = .success(callback.absoluteString)
            } else {
              outcome = .failure(.failed)
            }
            self.finish(request, outcome: outcome)
          }
        }
        guard active === request else {
          session.cancel()
          return
        }
        request.session = session
        session.prefersEphemeralWebBrowserSession = false
        if !session.start() {
          finish(request, outcome: .failure(.failed), cancelling: true)
        }
      } catch {
        finish(request, outcome: .failure((error as? PlatformWebAuthError) ?? .failed))
      }
    }
  }

  func cancelActive() {
    onMain { [self] in
      guard let request = active else { return }
      finish(request, outcome: .failure(.cancelled), cancelling: true)
    }
  }

  private func finish(_ request: Request, outcome: Result<String, PlatformWebAuthError>,
                      cancelling: Bool = false) {
    guard active === request, let completion = request.completion else { return }
    active = nil
    request.completion = nil
    let session = request.session
    request.session = nil
    // Invalidate the reply before cancel(), which may invoke the system completion.
    if cancelling { session?.cancel() }
    completion(outcome)
  }

  private func onMain(_ operation: @escaping () -> Void) {
    if Thread.isMainThread { operation() }
    else { DispatchQueue.main.async(execute: operation) }
  }
}
