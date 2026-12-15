import Cocoa
import Darwin
import FlutterMacOS

func ensureLoopbackNoProxy() {
  for key in ["no_proxy", "NO_PROXY"] {
    let existing = getenv(key).map { String(cString: $0) } ?? ""
    var parts = existing
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    var changed = false
    for host in ["127.0.0.1", "localhost", "::1"] {
      if !parts.contains(where: { $0.caseInsensitiveCompare(host) == .orderedSame }) {
        parts.append(host)
        changed = true
      }
    }
    if changed {
      setenv(key, parts.joined(separator: ","), 1)
    }
  }
}

@main
class AppDelegate: FlutterAppDelegate {
  override init() {
    ensureLoopbackNoProxy()
    super.init()
  }
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // Returning true on macOS causes AppKit to immediately terminate the process when
    // `windowManager.hide()` calls `mainWindow.orderOut(nil)` for close-to-tray mode.
    // Normal exit (when closeToTray == false or via Tray -> Quit) is explicitly handled
    // by TrayService._forceExit() -> windowManager.destroy() / NSApp.terminate(nil).
    return false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      if let win = mainFlutterWindow ?? sender.windows.first(where: { $0 is MainFlutterWindow }) {
        win.makeKeyAndOrderFront(nil)
      }
      sender.activate(ignoringOtherApps: true)
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
