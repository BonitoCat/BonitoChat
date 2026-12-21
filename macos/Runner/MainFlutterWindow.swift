import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var savedZoomed: Bool?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let zoomed = WindowState.shouldStartZoomed()
    // A window that opens unzoomed sends no resize, so the state from an
    // earlier start would be restored next time.
    WindowState.saveZoomed(zoomed)
    savedZoomed = zoomed
    if zoomed {
      self.zoom(nil)
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(rememberZoomed),
      name: NSWindow.didResizeNotification, object: self)

    super.awakeFromNib()
  }

  // Saves for the next start whether the window is zoomed (maximized).
  @objc private func rememberZoomed() {
    // Full screen is a state of its own, and a hidden window is not resized
    // by the user.
    if !self.isVisible || self.styleMask.contains(.fullScreen) {
      return
    }

    let zoomed = self.isZoomed
    if savedZoomed == zoomed {
      return
    }

    savedZoomed = zoomed
    WindowState.saveZoomed(zoomed)
  }
}

// Reads and writes ~/Library/Application Support/bonitochat/ in the app's
// container, which lib/utils/window_start_mode.dart writes to as well.
private enum WindowState {
  static var directory: URL? {
    FileManager.default
      .urls(for: .applicationSupportDirectory, in: .userDomainMask)
      .first?
      .appendingPathComponent("bonitochat", isDirectory: true)
  }

  // Exists while the window is zoomed.
  static var zoomedMarker: URL? {
    directory?.appendingPathComponent("window-maximized")
  }

  static func shouldStartZoomed() -> Bool {
    // "maximized" or "windowed"; missing to restore the last state.
    if let modeFile = directory?.appendingPathComponent("window-start-mode"),
      let mode = try? String(contentsOf: modeFile, encoding: .utf8)
    {
      switch mode.trimmingCharacters(in: .whitespacesAndNewlines) {
      case "maximized": return true
      case "windowed": return false
      default: break
      }
    }

    guard let marker = zoomedMarker else { return false }
    return FileManager.default.fileExists(atPath: marker.path)
  }

  static func saveZoomed(_ zoomed: Bool) {
    guard let directory = directory, let marker = zoomedMarker else { return }

    if !zoomed {
      try? FileManager.default.removeItem(at: marker)
      return
    }

    try? FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true)
    try? "1".write(to: marker, atomically: true, encoding: .utf8)
  }
}
