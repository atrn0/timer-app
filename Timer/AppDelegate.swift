import AppKit
import UserNotifications

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
  private var controllers: [MVTimerController] = []
  private var currentlyInDock: MVTimerController?
  private var notificationTasks: [Task<Void, Never>] = []
  private(set) var statusItem: NSStatusItem?
  private(set) var typedTime = ""

  private var staysOnTop = false {
    didSet {
      for window in NSApplication.shared.windows {
        window.level = self.windowLevel
      }
    }
  }

  override init() {
    super.init()
    self.registerDefaults()
  }

  func applicationDidFinishLaunching(_: Notification) {
    let controller = MVTimerController()
    self.controllers.append(controller)
    self.addBadgeToDock(controller: controller)

    UNUserNotificationCenter.current().delegate = self
    Task {
      do {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
      } catch {
        NSLog("Notification authorization failed: %@", error.localizedDescription)
      }
    }

    self.observeNotifications()
    self.handleUserDefaultsChange()

    let parsed = Self.parseLaunchArguments(CommandLine.arguments)
    if let command = parsed.command {
      self.handleTimerCommand(command, window: parsed.window)
    }
  }

  func application(_: NSApplication, open urls: [URL]) {
    guard let url = urls.first, url.scheme == "timer" else { return }
    // Parse raw string to avoid URL treating ":" as port separator
    // e.g. timer://2:30?window=2 → command "2:30", window 2
    var raw = url.absoluteString
      .replacingOccurrences(of: "timer://", with: "")
      .removingPercentEncoding ?? ""
    var window: Int?
    if let queryStart = raw.firstIndex(of: "?") {
      let query = String(raw[raw.index(after: queryStart)...])
      raw = String(raw[..<queryStart])
      for param in query.split(separator: "&") {
        let pair = param.split(separator: "=", maxSplits: 1)
        if pair.count == 2, pair[0] == "window", let value = Int(pair[1]) {
          window = value
        }
      }
    }
    while raw.hasSuffix("/") { raw.removeLast() }
    self.handleTimerCommand(raw, window: window)
  }

  func handleTimerCommand(_ input: String, window: Int? = nil) {
    if input.lowercased() == "new" {
      self.newDocument(nil)
      return
    }

    let index = (window ?? 1) - 1
    guard self.controllers.indices.contains(index) else { return }
    let controller = self.controllers[index]
    let clockView = controller.clockView

    switch input.lowercased() {
    case "show":
      break

    case "stop":
      clockView.paused = false
      clockView.stop()

    case "reset":
      clockView.paused = false
      clockView.stop()
      clockView.seconds = 0
      clockView.updateTimerTime()
      clockView.inputSeconds = false

    case "pause":
      if clockView.timerTask != nil {
        clockView.paused = true
        clockView.stop()
      } else if clockView.paused, clockView.seconds > 0 {
        clockView.updateTimerTime()
        clockView.start()
      }

    default:
      guard let seconds = self.parseTimeInput(input), seconds > 0 else { return }
      clockView.startTimer(seconds: seconds)
    }

    controller.window?.makeKeyAndOrderFront(nil)
    NSApplication.shared.activate(ignoringOtherApps: true)
  }

  func timerStatus(window: Int?) -> String {
    let index = (window ?? 1) - 1
    return self.controllers.indices.contains(index) ? self.controllers[index].clockView.badgeLabel : ""
  }

  static func parseLaunchArguments(_ args: [String]) -> (command: String?, window: Int?) {
    // args[0] is the executable path; skip it
    var command: String?
    var window: Int?
    var skip = false
    for idx in 1..<args.count {
      if skip { skip = false; continue }
      if args[idx] == "--window" {
        if idx + 1 < args.count, let value = Int(args[idx + 1]) {
          window = value
          skip = true
        }
      } else {
        command = args[idx]
      }
    }
    return (command, window)
  }

  private static let maxTimerSeconds: CGFloat = 24 * 60 * 60 // 24 hours

  private func parseTimeInput(_ input: String) -> CGFloat? {
    let seconds: CGFloat

    // "2:50" → 2 minutes 50 seconds (colon = literal minutes:seconds)
    if input.contains(":") {
      let parts = input.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
      guard parts.count == 2, let minutes = Double(parts[0]), let secs = Double(parts[1]) else { return nil }
      seconds = CGFloat(minutes * 60 + secs)
    } else if let value = Double(input) {
      // "2.5" → 2.5 minutes = 2m30s (dot = fractional minutes)
      seconds = CGFloat(value * 60)
    } else {
      return nil
    }

    guard seconds.isFinite, seconds <= Self.maxTimerSeconds else { return nil }
    return seconds
  }

  func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
    for window in NSApplication.shared.windows {
      window.makeKeyAndOrderFront(self)
    }
    return true
  }

  nonisolated func userNotificationCenter(
    _: UNUserNotificationCenter,
    willPresent _: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    completionHandler([.banner, .sound])
  }

  func addBadgeToDock(controller: MVTimerController) {
    if self.currentlyInDock != controller {
      self.removeBadgeFromDock()
    }
    self.currentlyInDock = controller
    controller.showInDock(true)
  }

  func removeBadgeFromDock() {
    self.currentlyInDock?.showInDock(false)
  }

  @objc func newDocument(_: AnyObject?) {
    let controller = MVTimerController(closeToWindow: NSApplication.shared.keyWindow)
    controller.window?.level = self.windowLevel
    self.controllers.append(controller)
  }

  private func handleClose(_ notification: Notification) {
    if let window = notification.object as? NSWindow,
      let controller = window.windowController as? MVTimerController,
      controller != self.currentlyInDock,
      let index = self.controllers.firstIndex(of: controller) {
      self.controllers.remove(at: index)
    }
  }

  private func handleOcclusionChange(_ notification: Notification) {
    if let window = notification.object as? NSWindow,
      let controller = window.windowController as? MVTimerController {
      controller.windowVisibilityChanged(window.occlusionState.contains(.visible))
    }
  }

  private func handleUserDefaultsChange() {
    self.staysOnTop = UserDefaults.standard.bool(forKey: MVUserDefaultsKeys.staysOnTop)
    if !UserDefaults.standard.bool(forKey: MVUserDefaultsKeys.showInMenuBar) {
      self.statusItem = nil
    } else if self.statusItem == nil {
      self.statusItem = self.makeStatusItem()
    }
  }

  private func makeStatusItem() -> NSStatusItem {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.image = NSImage(systemSymbolName: "timer", accessibilityDescription: "Timer")
    item.button?.imagePosition = .imageLeading
    item.button?.font = .monospacedDigitSystemFont(ofSize: 0, weight: .regular)
    item.menu = NSMenu()
    item.menu?.delegate = self
    let typing = NSMenuItem()
    typing.view = TypingView()
    item.menu?.addItem(typing)
    let commands = [
      ("5 Minutes", "5"), ("10 Minutes", "10"), ("25 Minutes", "25"),
      ("Reset", "reset"), ("New Timer", "new"), ("Show Timer", "show")
    ]
    for (title, command) in commands {
      let menuItem = item.menu?.addItem(withTitle: title, action: #selector(self.statusMenuAction), keyEquivalent: "")
      menuItem?.target = self
      menuItem?.representedObject = command
    }
    item.menu?.addItem(.separator())
    item.menu?.addItem(withTitle: "Quit Timer", action: #selector(NSApplication.terminate), keyEquivalent: "")
    return item
  }

  @objc private func statusMenuAction(_ sender: NSMenuItem) {
    self.handleTimerCommand(sender.representedObject as? String ?? "")
  }

  private func observeNotifications() {
    self.notificationTasks.append(
      Task { [weak self] in
        for await notification in NotificationCenter.default.notifications(named: NSWindow.willCloseNotification) {
          self?.handleClose(notification)
        }
      }
    )

    self.notificationTasks.append(
      Task { [weak self] in
        for await _ in NotificationCenter.default.notifications(named: UserDefaults.didChangeNotification) {
          self?.handleUserDefaultsChange()
        }
      }
    )

    self.notificationTasks.append(
      Task { [weak self] in
        for await notification in NotificationCenter.default.notifications(
          named: NSWindow.didChangeOcclusionStateNotification
        ) {
          self?.handleOcclusionChange(notification)
        }
      }
    )
  }

  deinit {
    MainActor.assumeIsolated {
      self.notificationTasks.forEach { $0.cancel() }
    }
  }

  private var windowLevel: NSWindow.Level {
    self.staysOnTop ? .floating : .normal
  }

  private func registerDefaults() {
    UserDefaults.standard.register(defaults: [
      MVUserDefaultsKeys.staysOnTop: false,
      MVUserDefaultsKeys.soundIndex: 0,
      MVUserDefaultsKeys.showInMenuBar: false
    ])
  }
}

extension AppDelegate: NSMenuDelegate {
  private static let returnKeys: Set<UInt16> = [36, 76] // return, keypad enter

  func menuDidClose(_: NSMenu) {
    self.typedTime = ""
    self.statusItem?.button?.title = self.currentlyInDock?.clockView.badgeLabel ?? ""
  }

  // While the menu is open, typing a time (25, 2.5, 2:30) shows it in the menu bar; Enter starts it
  func handleTypedKey(_ event: NSEvent) -> Bool {
    let chars = event.characters?.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? ""
    let seconds = self.parseTimeInput(self.typedTime) ?? 0
    if Self.returnKeys.contains(event.keyCode), seconds > 0 {
      // Swallow the key up, or it would reach the timer window and pause the timer again
      var monitor: Any?
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { event in
        guard Self.returnKeys.contains(event.keyCode) else { return event }
        monitor.map(NSEvent.removeMonitor)
        return nil
      }
      self.handleTimerCommand(self.typedTime)
      self.statusItem?.menu?.cancelTracking()
      return true
    }
    if event.keyCode == 51, !self.typedTime.isEmpty {
      self.typedTime.removeLast()
    } else if !chars.isEmpty, chars.allSatisfy("0123456789.:".contains) {
      self.typedTime += chars
    } else {
      return false
    }
    let preview = self.parseTimeInput(self.typedTime) ?? 0
    self.statusItem?.button?.title = preview > 0
      ? TimerLogic.badgeString(minutes: Int(preview) / 60, seconds: Int(preview) % 60) : self.typedTime
    return true
  }
}

// Invisible menu item that takes the keyboard while the menu is open (a menu has no key handling of its own)
private final class TypingView: NSView {
  override var acceptsFirstResponder: Bool { true }

  override func viewDidMoveToWindow() {
    RunLoop.main.perform(inModes: [.eventTracking]) {
      MainActor.assumeIsolated {
        self.window?.makeKey()
        self.window?.makeFirstResponder(self)
      }
    }
  }

  override func keyDown(with event: NSEvent) {
    if (NSApplication.shared.delegate as? AppDelegate)?.handleTypedKey(event) != true { super.keyDown(with: event) }
  }
}
