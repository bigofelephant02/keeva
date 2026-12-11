import AuthenticationServices
import Foundation
import XCTest

private final class SyntheticWebAuthSession: WebAuthSession {
  var prefersEphemeralWebBrowserSession = true
  var startResult = true
  private(set) var startCount = 0
  private(set) var cancelCount = 0
  var completion: ((URL?, Error?) -> Void)?

  func start() -> Bool {
    startCount += 1
    return startResult
  }

  func cancel() {
    cancelCount += 1
    completion?(nil, NSError(domain: ASWebAuthenticationSessionError.errorDomain,
      code: ASWebAuthenticationSessionError.Code.canceledLogin.rawValue))
  }
}

final class WebAuthTests: XCTestCase {
  @MainActor
  func testCancellationCompletesOnceAndLateCallbackCannotCompleteNextSession() throws {
    let first = SyntheticWebAuthSession()
    let second = SyntheticWebAuthSession()
    var sessions = [first, second]
    var requestedURLs: [String] = []
    var requestedSchemes: [String] = []
    let authenticator = WebAuthenticator(makeSession: { url, scheme, completion in
      requestedURLs.append(url.absoluteString)
      requestedSchemes.append(scheme)
      let session = sessions.removeFirst()
      session.completion = completion
      return session
    })
    var firstResults: [Result<String, PlatformWebAuthError>] = []
    var competingResults: [Result<String, PlatformWebAuthError>] = []
    var secondResults: [Result<String, PlatformWebAuthError>] = []
    let authURL = "https://auth.example.test/authorize?state=synthetic-first"

    authenticator.open(authURL: authURL, callbackScheme: "keelune") { firstResults.append($0) }
    XCTAssertFalse(first.prefersEphemeralWebBrowserSession)
    XCTAssertEqual(first.startCount, 1)
    XCTAssertEqual(requestedURLs, [authURL])
    XCTAssertEqual(requestedSchemes, ["keelune"])
    XCTAssertTrue(firstResults.isEmpty)

    authenticator.open(authURL: authURL, callbackScheme: "keelune") { competingResults.append($0) }
    XCTAssertEqual(competingResults, [.failure(.failed)])
    XCTAssertEqual(requestedURLs.count, 1)

    authenticator.cancelActive()
    authenticator.cancelActive()
    XCTAssertEqual(first.cancelCount, 1)
    XCTAssertEqual(firstResults, [.failure(.cancelled)])

    authenticator.open(authURL: authURL, callbackScheme: "keelune") { secondResults.append($0) }
    XCTAssertFalse(second.prefersEphemeralWebBrowserSession)
    XCTAssertEqual(second.startCount, 1)
    first.completion?(URL(string: "keelune://callback?code=synthetic-stale&state=synthetic-first"), nil)
    XCTAssertEqual(firstResults, [.failure(.cancelled)])
    XCTAssertTrue(secondResults.isEmpty)

    // The platform forwards the opaque URL. Rust owns query and state validation.
    let callback = "keelune://callback?code=synthetic-current&state=synthetic-second"
    second.completion?(URL(string: callback), nil)
    second.completion?(nil, NSError(domain: "synthetic.failure", code: 1))
    XCTAssertEqual(secondResults, [.success(callback)])
    XCTAssertEqual(firstResults, [.failure(.cancelled)])
  }

  @MainActor
  func testInvalidInputsNeverCreateASystemSession() {
    var factoryCalls = 0
    let authenticator = WebAuthenticator(makeSession: { _, _, _ in
      factoryCalls += 1
      return SyntheticWebAuthSession()
    })
    let invalidInputs = [
      ("http://auth.example.test/authorize", "keelune"),
      ("file:///synthetic/authorize", "keelune"),
      ("https://", "keelune"),
      ("", "keelune"),
      ("https://auth.example.test/authorize", "http"),
      ("https://auth.example.test/authorize", "https"),
      ("https://auth.example.test/authorize", "HTTPS"),
      ("https://auth.example.test/authorize", "file"),
      ("https://auth.example.test/authorize", "1invalid"),
      ("https://auth.example.test/authorize", "bad_scheme"),
      ("https://auth.example.test/authorize", "bad scheme"),
      ("https://auth.example.test/authorize\n", "keelune"),
      ("https://auth.example.test/authorize", "keelune://"),
      ("https://auth.example.test/authorize", ""),
    ]
    for (url, scheme) in invalidInputs {
      var results: [Result<String, PlatformWebAuthError>] = []
      authenticator.open(authURL: url, callbackScheme: scheme) { results.append($0) }
      XCTAssertEqual(results, [.failure(.invalidRequest)])
    }
    XCTAssertEqual(factoryCalls, 0)
  }

  @MainActor
  func testCustomRfc3986CallbackSchemesAreForwardedWithoutHardcoding() {
    var requestedSchemes: [String] = []
    let sessions = (0..<2).map { _ in SyntheticWebAuthSession() }
    var remaining = sessions
    let authenticator = WebAuthenticator(makeSession: { _, scheme, completion in
      requestedSchemes.append(scheme)
      let session = remaining.removeFirst()
      session.completion = completion
      return session
    })

    for (index, scheme) in ["keelune-test", "com.example.auth+v1"].enumerated() {
      var results: [Result<String, PlatformWebAuthError>] = []
      authenticator.open(
        authURL: "https://auth.example.test/authorize?state=synthetic-\(index)",
        callbackScheme: scheme
      ) { results.append($0) }
      let callback = "\(scheme)://callback?code=synthetic-\(index)"
      sessions[index].completion?(URL(string: callback), nil)
      XCTAssertEqual(results, [.success(callback)])
    }
    XCTAssertEqual(requestedSchemes, ["keelune-test", "com.example.auth+v1"])
  }

  @MainActor
  func testFailedStartCancelsAndReleasesTheSessionBeforeTheNextOpen() {
    let failed = SyntheticWebAuthSession()
    failed.startResult = false
    let next = SyntheticWebAuthSession()
    var sessions = [failed, next]
    let authenticator = WebAuthenticator(makeSession: { _, _, completion in
      let session = sessions.removeFirst()
      session.completion = completion
      return session
    })
    var failedResults: [Result<String, PlatformWebAuthError>] = []
    var nextResults: [Result<String, PlatformWebAuthError>] = []
    authenticator.open(authURL: "https://auth.example.test/authorize", callbackScheme: "keelune") {
      failedResults.append($0)
    }
    XCTAssertEqual(failedResults, [.failure(.failed)])
    XCTAssertEqual(failed.cancelCount, 1)
    authenticator.cancelActive()
    XCTAssertEqual(failed.cancelCount, 1)

    authenticator.open(authURL: "https://auth.example.test/authorize", callbackScheme: "keelune") {
      nextResults.append($0)
    }
    failed.completion?(URL(string: "keelune://callback?code=synthetic-stale"), nil)
    XCTAssertTrue(nextResults.isEmpty)
    XCTAssertEqual(next.startCount, 1)
    next.completion?(URL(string: "keelune://callback?code=synthetic-next"), nil)
    XCTAssertEqual(nextResults, [.success("keelune://callback?code=synthetic-next")])
    XCTAssertEqual(failedResults, [.failure(.failed)])
  }

  @MainActor
  func testSystemCancellationAndFailuresMapWithoutErrorDetails() {
    let scenarios: [(URL?, Error?, PlatformWebAuthError)] = [
      (nil, NSError(domain: ASWebAuthenticationSessionError.errorDomain,
        code: ASWebAuthenticationSessionError.Code.canceledLogin.rawValue), .cancelled),
      (nil, NSError(domain: ASWebAuthenticationSessionError.errorDomain,
        code: ASWebAuthenticationSessionError.Code.presentationContextNotProvided.rawValue), .failed),
      (nil, NSError(domain: ASWebAuthenticationSessionError.errorDomain,
        code: ASWebAuthenticationSessionError.Code.presentationContextInvalid.rawValue), .failed),
      (URL(string: "keelune://callback?code=synthetic-rejected"),
        NSError(domain: "synthetic.failure", code: 1), .failed),
      (nil, nil, .failed),
    ]
    for (callback, error, expected) in scenarios {
      let session = SyntheticWebAuthSession()
      let authenticator = WebAuthenticator(makeSession: { _, _, completion in
        session.completion = completion
        return session
      })
      var results: [Result<String, PlatformWebAuthError>] = []
      authenticator.open(authURL: "https://auth.example.test/authorize", callbackScheme: "keelune") {
        results.append($0)
      }
      session.completion?(callback, error)
      session.completion?(URL(string: "keelune://callback?code=synthetic-late"), nil)
      authenticator.cancelActive()
      XCTAssertEqual(results, [.failure(expected)])
      XCTAssertEqual(session.cancelCount, 0)
    }
  }

  @MainActor
  func testUnavailableSystemAndMissingWindowFailWithoutFallback() {
    let unsupported = WebAuthenticator(makeSession: { _, _, _ in
      throw PlatformWebAuthError.unsupported
    })
    var unsupportedResults: [Result<String, PlatformWebAuthError>] = []
    unsupported.open(authURL: "https://auth.example.test/authorize", callbackScheme: "keelune") {
      unsupportedResults.append($0)
    }
    XCTAssertEqual(unsupportedResults, [.failure(.unsupported)])

    let missingWindow = WebAuthenticator(presentationAnchor: { nil })
    var missingResults: [Result<String, PlatformWebAuthError>] = []
    missingWindow.open(authURL: "https://auth.example.test/authorize", callbackScheme: "keelune") {
      missingResults.append($0)
    }
    XCTAssertEqual(missingResults, [.failure(.failed)])
  }
}
