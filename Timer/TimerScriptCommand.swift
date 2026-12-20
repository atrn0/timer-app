import AppKit

@objc(TimerScriptCommand)
final class TimerScriptCommand: NSScriptCommand {
  override func performDefaultImplementation() -> Any? {
    let command: String
    let window = self.evaluatedArguments?["window"] as? Int
    switch self.commandDescription.commandName {
    case "timer status":
      return MainActor.assumeIsolated { () -> String? in
        (NSApplication.shared.delegate as? AppDelegate)?.timerStatus(window: window)
      }

    case "start timer":
      command = self.directParameter as? String ?? ""

    case "stop timer":
      command = "stop"

    case "reset timer":
      command = "reset"

    case "pause timer":
      command = "pause"

    case "new timer":
      command = "new"

    default:
      return nil
    }

    Task { @MainActor in
      guard let appDelegate = NSApplication.shared.delegate as? AppDelegate else { return }
      appDelegate.handleTimerCommand(command, window: window)
    }

    return nil
  }
}
