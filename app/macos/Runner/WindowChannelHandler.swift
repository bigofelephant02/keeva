import AppKit
import Foundation

protocol WindowChannelHost: AnyObject {
  var isMainWindow: Bool { get }
  func setSecureInputActive(_ active: Bool) -> OSStatus?
  func updateMenuItems(references: [String: String], hiddenIds: Set<String>) -> Bool
  func setStatusItem(_ arguments: Any?) -> Bool
  func activateMainWindow() -> Bool
  func hideMainWindow() -> Bool
  func requestApplicationTermination() -> Bool
  func notifyStateChanged()
  func applyWindowPresentation(_ presentation: WindowPresentation) -> Bool
  func openSecondaryWindow(
    main: String,
    id: String,
    title: String,
    argument: String?,
    presentation: WindowPresentation,
    reply: @escaping PlatformReply
  )
  func closeSecondaryWindow() -> Bool
  func closeSecondaryWindows() -> Bool
  func promptWindowClose(requestId: String, windowId: String, scope: String, reply: @escaping PlatformReply)
  func hideSecondaryWindow(_ windowId: String) -> PlatformChannelError?
  func restoreSecondaryWindows(_ windowIds: [String])
  func completeTermination(closeWindowIds: [String], reply: @escaping PlatformReply)
  func currentWindowChromeMetrics() -> WindowChromeMetrics?
  func startWindowDrag()
  func performTitlebarDoubleClick()
  func performWindowControl(_ action: String) -> Bool
}

final class WindowChannelHandler: PlatformMethodHandling {
  private weak var host: WindowChannelHost?
  private var lastWindowChromeMetrics: WindowChromeMetrics?
  private var pendingWindowArguments: [String] = []
  var emitEvent: (([String: Any]) -> Bool)?

  init(host: WindowChannelHost) {
    self.host = host
  }

  func menuSelected(_ item: String) {
    _ = emitEvent?(["event": "menuSelected", "item": item])
  }

  func windowArgument(_ argument: String) {
    if emitEvent?(["event": "windowArgument", "argument": argument]) != true {
      pendingWindowArguments.append(argument)
    }
  }

  func flushPendingWindowArguments() {
    let pending = pendingWindowArguments
    pendingWindowArguments.removeAll()
    for argument in pending {
      windowArgument(argument)
    }
  }

  func emitPeerStateChanged() {
    _ = emitEvent?(["event": "stateChanged"])
  }

  func emitWindowInsetsIfChanged() {
    guard let host, let metrics = host.currentWindowChromeMetrics() else { return }
    guard metrics != lastWindowChromeMetrics else { return }
    if emitEvent?(["event": "windowInsetsChanged", "insets": metrics.payload]) == true {
      lastWindowChromeMetrics = metrics
    }
  }

  func handle(method: String, arguments: Any?, reply: @escaping PlatformReply) -> Bool {
    guard let host else { return false }
    switch method {
    case "setSecureInputActive":
      handleSetSecureInputActive(arguments, host: host, reply: reply)
    case "setMenuItems":
      handleSetMenuItems(arguments, host: host, reply: reply)
    case "setStatusItem":
      guard host.isMainWindow, host.setStatusItem(arguments) else {
        reply(.failure(.invalidArgument))
        return true
      }
      reply(.success(nil))
    case "activateWindow":
      guard host.activateMainWindow() else {
        reply(.failure(.notFound))
        return true
      }
      reply(.success(nil))
    case "hideWindow":
      guard host.hideMainWindow() else {
        reply(.failure(.invalidArgument))
        return true
      }
      reply(.success(nil))
    case "requestApplicationTermination":
      guard host.requestApplicationTermination() else {
        reply(.failure(.unsupported))
        return true
      }
      reply(.success(nil))
    case "stateChanged":
      host.notifyStateChanged()
      reply(.success(nil))
    case "setWindowPresentation":
      handleSetWindowPresentation(arguments, host: host, reply: reply)
    case "openWindow":
      handleOpenWindow(arguments, host: host, reply: reply)
    case "closeWindow":
      guard host.closeSecondaryWindow() else {
        reply(.failure(.invalidArgument))
        return true
      }
      reply(.success(nil))
    case "closeSecondaryWindows":
      guard host.isMainWindow, host.closeSecondaryWindows() else {
        reply(.failure(.unsupported))
        return true
      }
      reply(.success(nil))
    case "promptWindowClose":
      handlePromptWindowClose(arguments, host: host, reply: reply)
    case "hideSecondaryWindow":
      handleHideSecondaryWindow(arguments, host: host, reply: reply)
    case "restoreSecondaryWindows":
      handleRestoreSecondaryWindows(arguments, host: host, reply: reply)
    case "completeTermination":
      handleCompleteTermination(arguments, host: host, reply: reply)
    case "windowInsets":
      let metrics = host.currentWindowChromeMetrics() ?? .empty
      lastWindowChromeMetrics = metrics
      reply(.success(metrics.payload))
    case "startWindowDrag":
      host.startWindowDrag()
      reply(.success(nil))
    case "performTitlebarDoubleClick":
      host.performTitlebarDoubleClick()
      reply(.success(nil))
    case "performWindowControl":
      guard let args = arguments as? [String: Any],
            let action = args["action"] as? String,
            host.performWindowControl(action) else {
        reply(.failure(.invalidArgument))
        return true
      }
      reply(.success(nil))
    default:
      return false
    }
    return true
  }

  private func handleSetSecureInputActive(_ arguments: Any?, host: WindowChannelHost, reply: @escaping PlatformReply) {
    let args = arguments as? [String: Any] ?? [:]
    guard let active = PlatformChannelArguments.strictBool(args["active"]),
          let status = host.setSecureInputActive(active) else {
      reply(.failure(.invalidArgument))
      return
    }
    if status != noErr {
      reply(.failure(PlatformChannelError(code: "secure_input_failed", details: .integer(Int(status)))))
      return
    }
    reply(.success(nil))
  }

  private func handleSetMenuItems(_ arguments: Any?, host: WindowChannelHost, reply: @escaping PlatformReply) {
    let args = arguments as? [String: Any] ?? [:]
    guard let items = args["items"] as? [[String: Any]] else {
      reply(.failure(.invalidArgument))
      return
    }
    var references: [String: String] = [:]
    var hiddenIds = Set<String>()
    for item in items {
      guard let id = item["id"] as? String,
            let enabled = PlatformChannelArguments.strictBool(item["enabled"]),
            let visible = PlatformChannelArguments.strictBool(item["visible"]) else {
        reply(.failure(.invalidArgument))
        return
      }
      if !visible { hiddenIds.insert(id) }
      if enabled, let reference = item["reference"] as? String {
        references[id] = reference
      }
    }
    guard host.updateMenuItems(references: references, hiddenIds: hiddenIds) else {
      reply(.failure(.invalidArgument))
      return
    }
    reply(.success(nil))
  }

  private func handleSetWindowPresentation(_ arguments: Any?, host: WindowChannelHost, reply: @escaping PlatformReply) {
    guard let args = arguments as? [String: Any],
          let presentation = WindowPresentation.parse(args, allowEmpty: false),
          host.applyWindowPresentation(presentation) else {
      reply(.failure(.invalidArgument))
      return
    }
    reply(.success(nil))
  }

  private func handleOpenWindow(_ arguments: Any?, host: WindowChannelHost, reply: @escaping PlatformReply) {
    guard let args = arguments as? [String: Any],
          let main = args["main"] as? String,
          !main.isEmpty,
          let id = args["id"] as? String,
          !id.isEmpty,
          id != "main",
          let presentation = WindowPresentation.parse(args, allowEmpty: true) else {
      reply(.failure(.invalidArgument))
      return
    }
    let argument: String?
    if let rawArg = args["argument"], !(rawArg is NSNull) {
      guard let parsed = rawArg as? String else {
        reply(.failure(.invalidArgument))
        return
      }
      argument = parsed
    } else {
      argument = nil
    }
    host.openSecondaryWindow(
      main: main,
      id: id,
      title: presentation.title ?? "",
      argument: argument,
      presentation: presentation,
      reply: reply
    )
  }

  private func handlePromptWindowClose(_ arguments: Any?, host: WindowChannelHost, reply: @escaping PlatformReply) {
    guard host.isMainWindow,
          let args = arguments as? [String: Any],
          let requestId = args["requestId"] as? String, !requestId.isEmpty,
          let windowId = args["windowId"] as? String, !windowId.isEmpty,
          let scope = args["scope"] as? String,
          ["window", "process", "secondaryWindow"].contains(scope) else {
      reply(.failure(.invalidArgument))
      return
    }
    host.promptWindowClose(requestId: requestId, windowId: windowId, scope: scope, reply: reply)
  }

  private func handleHideSecondaryWindow(_ arguments: Any?, host: WindowChannelHost, reply: @escaping PlatformReply) {
    guard host.isMainWindow,
          let args = arguments as? [String: Any],
          let windowId = args["windowId"] as? String,
          !windowId.isEmpty,
          windowId != "main" else {
      reply(.failure(.invalidArgument))
      return
    }
    if let error = host.hideSecondaryWindow(windowId) {
      reply(.failure(error))
      return
    }
    reply(.success(nil))
  }

  private func handleRestoreSecondaryWindows(_ arguments: Any?, host: WindowChannelHost, reply: @escaping PlatformReply) {
    guard host.isMainWindow,
          let args = arguments as? [String: Any],
          let windowIds = args["windowIds"] as? [String],
          windowIds.allSatisfy({ !$0.isEmpty && $0 != "main" }) else {
      reply(.failure(.invalidArgument))
      return
    }
    host.restoreSecondaryWindows(windowIds)
    reply(.success(nil))
  }

  private func handleCompleteTermination(_ arguments: Any?, host: WindowChannelHost, reply: @escaping PlatformReply) {
    guard host.isMainWindow,
          let args = arguments as? [String: Any],
          let closeWindowIds = args["closeWindowIds"] as? [String],
          closeWindowIds.allSatisfy({ !$0.isEmpty && $0 != "main" }) else {
      reply(.failure(.invalidArgument))
      return
    }
    host.completeTermination(closeWindowIds: closeWindowIds, reply: reply)
  }
}
