import AppKit
import ProfileCore

final class FixtureDelegate: NSObject, NSApplicationDelegate {
  var data = "", base = ""
  var window: NSWindow!
  func applicationDidFinishLaunching(_ n: Notification) {
    guard let config = Bundle.main.url(forResource: "config", withExtension: "json"),
      let v = try? Files.read([String: String].self, config.path), let root = v["root"],
      root.hasPrefix("/private/tmp/profile-switcher-fixture-"), (try? Files.canonical(root)) == root
    else {
      NSApp.terminate(nil)
      return
    }
    base = root
    data = root + "/Library/Application Support/Fixture Editor"
    do {
      try Files.dir(data)
      if !Files.exists(data + "/settings.json") {
        try Files.atomic(["profile": "fresh"], data + "/settings.json")
      }
      try Files.atomic(["ready": true], base + "/editor-ready.json")
    } catch {
      NSApp.terminate(nil)
      return
    }
    window = NSWindow(
      contentRect: NSRect(x: 100, y: 100, width: 300, height: 100),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "Disposable Profile Fixture"
    let text = NSTextField(labelWithString: "Synthetic profile data only")
    text.frame = NSRect(x: 20, y: 40, width: 260, height: 24)
    window.contentView?.addSubview(text)
    window.makeKeyAndOrderFront(nil)
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    do {
      var v = try Files.read([String: String].self, data + "/settings.json")
      if Files.exists(base + "/refuse-quit") { return .terminateCancel }
      v["quitSaved"] = "true"
      try Files.atomic(v, data + "/settings.json")
      return .terminateNow
    } catch { return .terminateCancel }
  }
}
let app = NSApplication.shared
let delegate = FixtureDelegate()
app.delegate = delegate
withExtendedLifetime(delegate) { app.run() }
