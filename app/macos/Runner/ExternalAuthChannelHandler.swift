import AppKit
import Foundation

final class ExternalAuthChannelHandler: PlatformMethodHandling {
  private let webAuthenticator: WebAuthenticator
  private let openExternalURL: (URL) -> Bool

  init(
    webAuthenticator: WebAuthenticator,
    openExternalURL: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }
  ) {
    self.webAuthenticator = webAuthenticator
    self.openExternalURL = openExternalURL
  }

  func cancelActive() {
    webAuthenticator.cancelActive()
  }

  func handle(method: String, arguments: Any?, reply: @escaping PlatformReply) -> Bool {
    let args = arguments as? [String: Any] ?? [:]
    switch method {
    case "openURL":
      guard let address = args["url"] as? String else {
        reply(.failure(.invalidArgument))
        return true
      }
      guard !address.isEmpty,
            !address.unicodeScalars.contains(where: {
              CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
            }),
            let url = URL(string: address),
            let scheme = url.scheme?.lowercased(),
            ["http", "https"].contains(scheme),
            let host = url.host,
            !host.isEmpty else {
        reply(.success(false))
        return true
      }
      reply(.success(openExternalURL(url)))
    case "openWebAuth":
      guard let authURL = args["authUrl"] as? String,
            let callbackScheme = args["callbackScheme"] as? String else {
        reply(.failure(.invalidArgument))
        return true
      }
      webAuthenticator.open(authURL: authURL, callbackScheme: callbackScheme) { outcome in
        switch outcome {
        case .success(let callback):
          reply(.success(callback))
        case .failure(let error):
          reply(.failure(PlatformChannelError(code: error.rawValue)))
        }
      }
    default:
      return false
    }
    return true
  }
}
