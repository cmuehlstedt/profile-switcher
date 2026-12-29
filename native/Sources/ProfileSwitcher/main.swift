import AppKit
import ProfileCore
import Security
import SwiftUI
import UniformTypeIdentifiers

func argument(_ key: String) -> String? {
  let a = CommandLine.arguments
  guard let i = a.firstIndex(of: key), i + 1 < a.count else { return nil }
  return a[i + 1]
}
func prepareAlertKeyboard(_ alert: NSAlert, cancel: Int) {
  alert.buttons[cancel].keyEquivalent = "\u{1b}"
  // Assigning Escape to a default Cancel button removes its Return binding.
  alert.window.defaultButtonCell = alert.buttons.first?.cell as? NSButtonCell
}
func runAlert(_ alert: NSAlert, cancel: Int, presented: ((NSAlert) -> Void)? = nil,
  completion: @escaping (NSApplication.ModalResponse) -> Void) {
  prepareAlertKeyboard(alert, cancel: cancel)
  guard let parent = NSApp.mainWindow, parent.isVisible, parent.attachedSheet == nil else {
    completion(.abort)
    return
  }
  let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
    guard event.keyCode == 53, alert.window.sheetParent === parent else { return event }
    alert.buttons[cancel].performClick(nil)
    return nil
  }
  alert.beginSheetModal(for: parent) { response in
    if let monitor { NSEvent.removeMonitor(monitor) }
    completion(response)
  }
  presented?(alert)
}
func mainSync<T>(_ work: @escaping () -> T) -> T {
  Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work)
}
func metadata(_ path: String) throws -> (String, String) {
  let url = URL(fileURLWithPath: path)
  guard path.hasPrefix("/"), path.hasSuffix(".app"), (try? Files.canonical(path)) == path,
    let b = Bundle(url: url), let id = b.bundleIdentifier,
    id.range(of: "^[A-Za-z0-9][A-Za-z0-9.-]+$", options: .regularExpression) != nil,
    let executable = b.object(forInfoDictionaryKey: "CFBundleExecutable") as? String,
    !executable.contains("/"), !executable.isEmpty, id != "local.profileswitcher.desktop"
  else { throw ProfileError("Choose an installed application with valid metadata, not an alias.") }
  return (
    b.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? b.object(
      forInfoDictionaryKey: "CFBundleName") as? String
      ?? url.deletingPathExtension().lastPathComponent, id
  )
}
final class MacHost: ProfileCore.Host {
  let checkLegacy: Bool
  init(checkLegacy: Bool = true) { self.checkLegacy = checkLegacy }
  func running(_ e: Entry) throws -> Bool {
    if checkLegacy
      && NSWorkspace.shared.runningApplications.contains(where: {
        $0.bundleIdentifier == "local.profileswitcher.desktop" && $0.processIdentifier != getpid()
      })
    {
      throw ProfileError(
        "The Electron version opened. Switching is paused; quit it before continuing.")
    }
    if NSRunningApplication.runningApplications(withBundleIdentifier: e.bundleId).contains(where: {
      $0.bundleURL?.path == e.appPath && !$0.isTerminated
    }) {
      return true
    }
    let p = Process()
    let out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/ps")
    p.arguments = ["-axo", "command"]
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    try p.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else {
      throw ProfileError("Cannot verify that the application has stopped.")
    }
    return String(decoding: data, as: UTF8.self).split(separator: "\n").contains {
      $0.trimmingCharacters(in: .whitespaces).hasPrefix(e.appPath + "/Contents/")
    }
  }
  func stop(_ e: Entry) throws {
    guard try running(e) else { return }
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: e.bundleId).filter {
      $0.bundleURL?.path == e.appPath
    }
    guard !apps.isEmpty else {
      throw ProfileError(
        "A background process is still running. Quit it normally before switching.")
    }
    let requested = mainSync { apps.allSatisfy { $0.terminate() } }
    guard requested else {
      throw ProfileError("The application declined to quit. Nothing was switched.")
    }
    for _ in 0..<140 {
      if try !running(e) { return }
      Thread.sleep(forTimeInterval: 0.25)
    }
    throw ProfileError(
      "The application is still running. Save open documents and quit it normally.")
  }
  func launch(_ e: Entry) throws {
    guard try metadata(e.appPath).1 == e.bundleId else {
      throw ProfileError("The application identity changed.")
    }
    let semaphore = DispatchSemaphore(value: 0)
    var failure: Error?
    DispatchQueue.main.async {
      let config = NSWorkspace.OpenConfiguration()
      NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: e.appPath), configuration: config)
      { _, error in
        failure = error
        semaphore.signal()
      }
    }
    guard semaphore.wait(timeout: .now() + 15) == .success, failure == nil else {
      throw ProfileError("The application could not open.")
    }
  }
}
final class FixtureHost: ProfileCore.Host {
  func running(_ e: Entry) throws -> Bool { false }
  func stop(_ e: Entry) throws {}
  func launch(_ e: Entry) throws {}
}
struct Draft {
  var name: String
  var appPath: String
  var bundleId: String
  var paths: [String]
  var sandboxed: Bool
  var compatibilityNote: String?
  var names = ["Personal", "Work"]
}
func uiFont(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> Font {
  Font(NSFont.systemFont(ofSize: size, weight: weight))
}
enum Palette {
  static let canvas = Color(red: 23 / 255, green: 25 / 255, blue: 31 / 255),
    raised = Color(red: 34 / 255, green: 37 / 255, blue: 46 / 255),
    hover = Color(red: 37 / 255, green: 42 / 255, blue: 53 / 255),
    text = Color(red: 242 / 255, green: 243 / 255, blue: 245 / 255),
    muted = Color(red: 168 / 255, green: 173 / 255, blue: 187 / 255),
    accent = Color(red: 183 / 255, green: 197 / 255, blue: 1),
    outline = Color(red: 66 / 255, green: 70 / 255, blue: 81 / 255),
    line = Color(red: 48 / 255, green: 52 / 255, blue: 62 / 255)
}
@MainActor final class Model: ObservableObject {
  @Published var state = Database()
  @Published var selected = ""
  @Published var query = ""
  @Published var busy = false
  @Published var error = ""
  @Published var recovery = ""
  @Published var fatal = ""
  @Published var draft: Draft?
  @Published var dialog = ""
  @Published var newName = ""
  @Published var names: [String] = []
  @Published var details = false
  let engine: Engine
  let fixture: Bool
  let legacy: String
  var showWindow: (() -> Void)?
  var cycleDialogFocus: ((Bool) -> Void)?
  var cycleMainFocus: ((Bool) -> Void)?
  var observeNativeFocus: ((String) -> Void)?
  var confirmationProbe: ((NSAlert) -> Void)?
  var current: Entry? { state.apps.first { $0.id == selected } ?? state.apps.first }
  init(engine: Engine, fixture: Bool, legacy: String) {
    self.engine = engine
    self.fixture = fixture
    self.legacy = legacy
  }
  func legacyStopped() throws {
    guard
      fixture
        || !NSWorkspace.shared.runningApplications.contains(where: {
          $0.bundleIdentifier == "local.profileswitcher.desktop" && $0.processIdentifier != getpid()
        })
    else { throw ProfileError("Quit the Electron version before using the native store.") }
  }
  func run(_ action: @escaping (Engine) throws -> Void) {
    guard !busy, fatal.isEmpty else { return }
    do { try legacyStopped() } catch {
      self.error = error.localizedDescription
      return
    }
    busy = true
    error = ""
    let engine = self.engine
    DispatchQueue.global(qos: .userInitiated).async {
      var failure: String?
      do { try action(engine) } catch { failure = error.localizedDescription }
      let snapshot = engine.state
      let message = engine.recoveryMessage
      DispatchQueue.main.async {
        self.state = snapshot
        self.recovery = message
        self.error = failure ?? ""
        self.busy = false
      }
    }
  }
  func load() {
    busy = true
    let engine = self.engine
    do { try legacyStopped() } catch {
      fatal = error.localizedDescription
      busy = false
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      var failure: String?
      do {
        try engine.load()
        if !self.fixture || CommandLine.arguments.contains("--import-legacy") {
          try engine.importLegacy(self.legacy)
        }
      } catch { failure = error.localizedDescription }
      let value = engine.state
      let message = engine.recoveryMessage
      DispatchQueue.main.async {
        self.state = value
        self.recovery = message
        self.fatal = failure ?? ""
        self.busy = false
        if self.fixture && value.apps.isEmpty && !CommandLine.arguments.contains("--empty")
          && !CommandLine.arguments.contains("--probe-import")
        {
          self.seed()
        }
      }
    }
  }
  func seed() {
    run { engine in
      let data = engine.library + "/Application Support/Demo Studio"
      try Files.dir(data)
      try Files.atomic(["theme": "personal"], data + "/settings.json")
      let entry = try engine.add(
        Entry(
          name: "Demo Studio", appPath: "/Applications/BambuStudio.app",
          bundleId: "com.bambulab.bambu-studio", paths: [data], names: ["Personal", "Work"]))
      if CommandLine.arguments.contains("--many-profiles") {
        for i in 3...8 { try engine.addProfile(entry.id, name: "Profile \(i)") }
      }
    }
  }
  func confirm(_ title: String, _ detail: String, _ button: String,
    accepted: @escaping () -> Void) {
    guard !busy else { return }
    showWindow?()
    busy = true
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.addButton(withTitle: button)
    alert.addButton(withTitle: "Cancel")
    runAlert(alert, cancel: 1, presented: fixture ? confirmationProbe : nil) { response in
      self.busy = false
      if response == .alertFirstButtonReturn { accepted() }
    }
  }
  func switchTo(_ e: Entry, _ i: Int) {
    guard e.profiles.indices.contains(i), i != e.active, !busy else { return }
    confirm(
      "Switch \(e.name) to \(e.profiles[i].name)?",
      "Save open documents first. The app will quit, its selected local data will be saved, and the other profile will open. Keychain, cloud settings, and files outside the selected folders are shared. Do not launch the app separately during switching.",
      "Switch profile") {
      let fixture = self.fixture
      self.run { engine in
        if !fixture {
          guard try metadata(e.appPath).1 == e.bundleId else {
            throw ProfileError("The app identity changed. Switching was blocked.")
          }
        }
        let r = try engine.switchProfile(e.id, target: i)
        if !r.launched { throw ProfileError(r.message) }
      }
    }
  }
  func delete(_ e: Entry, _ i: Int) {
    guard !busy, i != e.active else { return }
    let p = e.profiles[i]
    let alert = NSAlert()
    alert.alertStyle = .critical
    alert.messageText = "Delete “\(p.name)” from \(e.name)?"
    alert.informativeText =
      "It will leave the profile list. Your active profile and live files stay unchanged. Saved files remain in Backups, and Undo delete restores the profile."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Delete profile")
    alert.window.defaultButtonCell = alert.buttons.first?.cell as? NSButtonCell
    busy = true
    runAlert(alert, cancel: 0, presented: fixture ? confirmationProbe : nil) { response in
      self.busy = false
      guard response == .alertSecondButtonReturn else { return }
      self.run { try $0.deleteProfile(e.id, target: i, expected: p) }
    }
  }
  func chooseApp() {
    guard !busy else { return }
    let panel = NSOpenPanel()
    panel.title = "Add an application"
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    // Electron's picker filters the .app extension. Preserve that input contract;
    // prepare() remains the authority for bundle metadata and identity validation.
    panel.allowedFileTypes = ["app"]
    panel.treatsFilePackagesAsDirectories = false
    pick(panel) { self.prepare($0.path) }
  }
  func pick(_ panel: NSOpenPanel, accepted: @escaping (URL) -> Void) {
    guard !busy, fatal.isEmpty else { return }
    showWindow?()
    guard let parent = NSApp.mainWindow, parent.attachedSheet == nil else { return }
    busy = true
    error = ""
    panel.beginSheetModal(for: parent) { response in
      self.busy = false
      if response == .OK, let url = panel.url { accepted(url) }
    }
  }
  func prepare(_ p: String) {
    do {
      let (name, id) = try metadata(p)
      var sandboxed = false
      var code: SecStaticCode?
      if SecStaticCodeCreateWithPath(URL(fileURLWithPath: p) as CFURL, [], &code) == errSecSuccess,
        let code
      {
        var info: CFDictionary?
        if SecCodeCopySigningInformation(
          code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
          let values = info as? [String: Any],
          let ent = values[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        {
          sandboxed = ent["com.apple.security.app-sandbox"] as? Bool == true
        }
      }
      let known = [
        "com.microsoft.VSCode": "Code", "com.todesktop.230313mzl4w4u92": "Cursor",
        "com.spotify.client": "Spotify", "com.google.Chrome": "Google/Chrome",
        "com.brave.Browser": "BraveSoftware/Brave-Browser", "org.mozilla.firefox": "Firefox",
        "com.obsproject.obs-studio": "obs-studio",
      ]
      var candidates = [
        name, URL(fileURLWithPath: p).deletingPathExtension().lastPathComponent, id,
      ]
      if let k = known[id] { candidates.append(k) }
      if name.lowercased().contains("bambu") { candidates.append("BambuStudio") }
      var paths: [String] = []
      for c in candidates {
        let path = engine.library + "/Application Support/" + c
        if try Files.present(path), (try? engine.validatePath(path)) != nil, !paths.contains(path) {
          paths.append(path)
        }
      }
      var note: String?
      if !sandboxed && name.lowercased().contains("bambu") {
        let adapter = try CompatibilityAdapter.bambu(engine)
        if !adapter.paths.isEmpty { paths = adapter.paths }
        note = adapter.note
      }
      draft = Draft(
        name: name, appPath: p, bundleId: id, paths: sandboxed ? [] : paths, sandboxed: sandboxed,
        compatibilityNote: note)
      dialog = "setup"
      error = ""
    } catch { self.error = error.localizedDescription }
  }
  func chooseData() {
    guard let draft, !draft.sandboxed else { return }
    let panel = NSOpenPanel()
    panel.title = "Choose this app’s settings file or folder"
    panel.directoryURL = URL(fileURLWithPath: engine.library + "/Application Support")
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.showsHiddenFiles = true
    pick(panel) { url in
      do {
        let p = try self.engine.validatePath(url.path)
        if !draft.paths.contains(p) { self.draft?.paths.append(p) }
      } catch { self.error = error.localizedDescription }
    }
  }
  func saveSetup() {
    guard let d = draft, !d.sandboxed, !busy else { return }
    confirm(
      "Set up \(d.name)?",
      "The app will quit so its existing data can be saved as the first profile. The second profile starts fresh. Only the folders shown in setup are included. No existing Bambu scripts or saved folders are imported automatically.",
      "Save first profile") {
      self.run { engine in
        _ = try engine.add(
          Entry(
            name: d.name, appPath: d.appPath, bundleId: d.bundleId, paths: d.paths, names: d.names,
            compatibilityNote: d.compatibilityNote))
        DispatchQueue.main.async {
          self.dialog = ""
          self.draft = nil
        }
      }
    }
  }
  func exportRecovery() {
    let panel = NSOpenPanel()
    panel.title = "Choose a folder for a legacy-readable recovery copy"
    if fixture { panel.directoryURL = URL(fileURLWithPath: engine.library) }
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    pick(panel) { url in
      let destination = url.appendingPathComponent(
        "Profile Switcher Recovery-"
          + ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
      ).path
      self.run { try $0.exportRecovery(destination) }
    }
  }
  func hostCheck(_ base: String, _ target: String) {
    busy = true
    DispatchQueue.global(qos: .userInitiated).async {
      var results: [String: Bool] = [:]
      let host = MacHost(checkLegacy: false)
      var entry: Entry?
      do {
        let library = base + "/Library"
        let data = library + "/Application Support/Fixture Editor"
        try Files.dir(data)
        try Files.atomic(["profile": "personal"], data + "/settings.json")
        let engine = Engine(
          root: library + "/Application Support/Host Check", library: library, host: host)
        try engine.load()
        let e = try engine.add(
          Entry(
            name: "Fixture Editor", appPath: target,
            bundleId: "local.profileswitcher.nativefixture", paths: [data],
            names: ["Personal", "Work"]))
        entry = e
        func waitReady() throws {
          for _ in 0..<100 {
            if Files.exists(base + "/editor-ready.json"), try host.running(e) {
              try Files.remove(base + "/editor-ready.json")
              return
            }
            Thread.sleep(forTimeInterval: 0.1)
          }
          throw ProfileError("Disposable editor did not become ready.")
        }
        try host.launch(e)
        try waitReady()
        let b = try engine.switchProfile(e.id, target: 1)
        try waitReady()
        let fresh = try Files.read([String: String].self, data + "/settings.json")
        results["freshProfile"] = b.launched && fresh["profile"] == "fresh"
        try Files.atomic(["profile": "work"], data + "/settings.json")
        let a = try engine.switchProfile(e.id, target: 0)
        try waitReady()
        let restored = try Files.read([String: String].self, data + "/settings.json")
        results["gracefulQuitFlushed"] =
          a.launched && restored["profile"] == "personal" && restored["quitSaved"] == "true"
        _ = try engine.switchProfile(e.id, target: 1)
        try waitReady()
        let work = try Files.read([String: String].self, data + "/settings.json")
        results["roundTrip"] = work["profile"] == "work" && work["quitSaved"] == "true"
        try Files.atomic(["fixture": true], base + "/refuse-quit")
        let before = try Files.digest([data])
        do {
          _ = try engine.switchProfile(e.id, target: 0)
          results["quitRefusedWithoutReplacement"] = false
        } catch {
          let running = try host.running(e)
          let after = try Files.digest([data])
          let active = try engine.entry(e.id).active
          results["quitRefusedWithoutReplacement"] = running && after == before && active == 1
        }
        try Files.remove(base + "/refuse-quit")
        try host.stop(e)
        results["stoppedNormally"] = try !host.running(e)
      } catch {
        results["complete"] = false
        try? Files.atomic(["error": error.localizedDescription], base + "/host-error.json")
      }
      if let entry {
        try? Files.remove(base + "/refuse-quit")
        try? host.stop(entry)
      }
      try? Files.atomic(results, base + "/host-results.json")
      DispatchQueue.main.async {
        self.busy = false
        NSApp.terminate(nil)
      }
    }
  }
}
struct Glyph: Shape {
  let name: String
  func path(in rect: CGRect) -> Path {
    var p = Path()
    func m(_ x: Double, _ y: Double) { p.move(to: CGPoint(x: x, y: y)) }
    func l(_ x: Double, _ y: Double) { p.addLine(to: CGPoint(x: x, y: y)) }
    switch name {
    case "plus":
      m(8, 3)
      l(8, 13)
      m(3, 8)
      l(13, 8)
    case "search":
      p.addEllipse(in: CGRect(x: 2.5, y: 2.5, width: 9, height: 9))
      m(10.5, 10.5)
      l(14, 14)
    case "user":
      p.addEllipse(in: CGRect(x: 5.6, y: 2.6, width: 4.8, height: 4.8))
      m(3, 14)
      l(3, 13)
      p.addCurve(
        to: CGPoint(x: 13, y: 13), control1: CGPoint(x: 3, y: 6.3), control2: CGPoint(x: 13, y: 6.3)
      )
      l(13, 14)
    case "check":
      m(3, 8)
      l(6.3, 11.3)
      l(13, 4.5)
    case "arrow":
      m(3, 8)
      l(13, 8)
      m(9, 4)
      l(13, 8)
      l(9, 12)
    case "switch":
      m(2, 5)
      l(14, 5)
      m(11, 2)
      l(14, 5)
      l(11, 8)
      m(14, 11)
      l(2, 11)
      m(5, 8)
      l(2, 11)
      l(5, 14)
    case "open":
      m(9, 2)
      l(14, 2)
      l(14, 7)
      m(14, 2)
      l(6, 10)
      m(6, 3)
      l(2, 3)
      l(2, 14)
      l(13, 14)
      l(13, 10)
    case "folder":
      m(2, 13)
      l(14, 13)
      l(14, 5)
      l(8, 5)
      l(6, 3)
      l(2, 3)
      p.closeSubpath()
    case "chevron":
      m(4, 6)
      l(8, 10)
      l(12, 6)
    case "rename":
      m(3, 11)
      l(2, 14)
      l(5, 13)
      l(13, 5)
      l(11, 3)
      p.closeSubpath()
      m(9, 5)
      l(11, 7)
    default:
      m(4, 4)
      l(12, 12)
      m(12, 4)
      l(4, 12)
    }
    return p.applying(CGAffineTransform(scaleX: rect.width / 16, y: rect.height / 16))
  }
}
struct Icon: View {
  let name: String
  var size: CGFloat = 16
  var body: some View {
    Glyph(name: name).stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
      .frame(width: size, height: size).accessibilityHidden(true)
  }
}
struct ControlStyle: ButtonStyle {
  var primary = false
  var plain = false
  func makeBody(configuration: Configuration) -> some View {
    ControlBody(configuration: configuration, primary: primary, plain: plain)
  }
}
struct ControlBody: View {
  let configuration: ButtonStyle.Configuration
  let primary: Bool
  let plain: Bool
  @Environment(\.isEnabled) private var enabled
  @Environment(\.isFocused) private var focused
  @State private var hover = false
  var body: some View {
    configuration.label.font(uiFont(plain ? 11 : 12, plain ? .regular : .medium)).foregroundColor(
      !enabled ? Palette.muted : primary ? Palette.canvas : plain ? Palette.muted : Palette.text
    ).padding(.horizontal, plain ? 6 : 13).padding(.vertical, plain ? 3 : 8).frame(
      minHeight: plain ? 28 : 32
    ).background(
      !enabled
        ? Palette.raised
        : primary
          ? (hover ? Color(red: 199 / 255, green: 209 / 255, blue: 1) : Palette.accent)
          : hover ? Palette.hover : plain ? Color.clear : Palette.raised
    ).cornerRadius(plain ? 4 : 6).overlay(
      RoundedRectangle(cornerRadius: 6).stroke(
        plain ? Color.clear : primary ? Palette.accent : Palette.outline, lineWidth: 1)
    ).overlay(
      RoundedRectangle(cornerRadius: 8).stroke(focused ? Palette.accent : Color.clear, lineWidth: 2)
        .padding(-4)
    ).opacity(configuration.isPressed ? 0.75 : 1).onHover { hover = $0 }
  }
}

struct AppIcon: View {
  let entry: Entry
  var size: CGFloat = 28
  var image: NSImage? {
    guard let b = Bundle(url: URL(fileURLWithPath: entry.appPath)),
      let file = b.object(forInfoDictionaryKey: "CFBundleIconFile") as? String, !file.isEmpty
    else { return nil }
    let filename = file.hasSuffix(".icns") ? file : file + ".icns"
    guard (filename as NSString).lastPathComponent == filename else { return nil }
    guard
      let bytes = try? Data(
        contentsOf: URL(fileURLWithPath: entry.appPath + "/Contents/Resources/" + filename)),
      bytes.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        || bytes.starts(with: [0xff, 0xd8, 0xff])
    else { return nil }
    return NSImage(data: bytes)
  }
  var body: some View {
    Group {
      if let image {
        Image(nsImage: image).resizable().scaledToFit()
      } else {
        Text(String(entry.name.prefix(1))).font(uiFont(size == 28 ? 12 : 17, .medium))
          .foregroundColor(Palette.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Palette.raised).clipShape(RoundedRectangle(cornerRadius: size == 28 ? 6 : 8))
          .overlay(RoundedRectangle(cornerRadius: size == 28 ? 6 : 8).strokeBorder(Palette.outline))
      }
    }.frame(width: size, height: size)
  }
}
struct ProfileView: View {
  @ObservedObject var model: Model
  @State private var dialogFocus: String?
  var body: some View {
    GeometryReader { g in
      ZStack {
        HStack(spacing: 0) {
          sidebar(width: g.size.width <= 720 ? 164 : 189)
          Rectangle().fill(Palette.line).frame(width: 1)
          main(width: g.size.width)
        }.background(Palette.canvas).allowsHitTesting(model.dialog.isEmpty).accessibilityHidden(
          !model.dialog.isEmpty)
        if !model.dialog.isEmpty {
          Color(red: 13 / 255, green: 15 / 255, blue: 20 / 255).opacity(0.79)
          dialog.frame(width: min(460, g.size.width - 40), height: dialogHeight(g.size.height))
        }
        if model.busy {
          Palette.canvas.opacity(0.94)
          VStack(spacing: 16) {
            ProgressView().controlSize(.small)
            Text("Working…").font(uiFont(14, .medium))
            Text("Respond to any app save or macOS permission dialog.").font(uiFont(12))
              .foregroundColor(Palette.muted)
          }
        }
      }.environment(\.compactControls, g.size.width <= 720).foregroundColor(Palette.text).font(
        uiFont(13)
      ).preferredColorScheme(.dark).tint(Palette.accent).onAppear {
        model.observeNativeFocus = { dialogFocus = $0 }
        model.cycleMainFocus = { reverse in
          let order = mainFocusOrder
          guard !order.isEmpty else { return }
          let current =
            dialogFocus.flatMap { order.firstIndex(of: $0) } ?? (reverse ? 0 : order.count - 1)
          let next = order[(current + (reverse ? order.count - 1 : 1)) % order.count]
          dialogFocus = next
        }
        model.cycleDialogFocus = { reverse in
          let order = focusOrder
          guard !order.isEmpty else { return }
          let current =
            dialogFocus.flatMap { order.firstIndex(of: $0) } ?? (reverse ? 0 : order.count - 1)
          let next = order[(current + (reverse ? order.count - 1 : 1)) % order.count]
          dialogFocus = next
        }
      }.ignoresSafeArea(.container, edges: .top).environment(\.legibilityWeight, .regular)
        .onExitCommand {
          if !model.busy {
            model.dialog = ""
            model.draft = nil
          }
        }.onChange(of: model.dialog) { value in
          DispatchQueue.main.async {
            dialogFocus =
              value == "new"
              ? "new" : value == "rename" ? "rename0" : nil
          }
        }
    }
  }
  func bottom(_ content: () -> some View) -> some View {
    content().frame(height: 45).frame(maxWidth: .infinity, alignment: .leading).padding(
      .horizontal, 11
    ).overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
  }
  func sidebar(width: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Applications").font(uiFont(12, .medium)).frame(height: 14).foregroundColor(Palette.muted).padding(
        .horizontal, 15
      ).padding(.top, 56).padding(.bottom, 13)
      HStack(spacing: 7) {
        Icon(name: "search", size: 14)
        ProfileInput(
          text: $model.query, placeholder: "Search", id: "search", label: "Find an application",
          focus: $dialogFocus).padding(.leading, 3)
      }.frame(height: 16).foregroundColor(Palette.muted).padding(8).background(Palette.raised).cornerRadius(6)
        .overlay(
          RoundedRectangle(cornerRadius: 6).strokeBorder(
            dialogFocus == "search" ? Palette.accent : Palette.outline)
        ).padding(.horizontal, 11).padding(.bottom, 12)
      ScrollView {
        VStack(spacing: 0) {
          ForEach(
            model.state.apps.filter {
              model.query.isEmpty || $0.name.localizedCaseInsensitiveContains(model.query)
            }
          ) { e in
            DialogButton(
              title: e.name, plain: true, fullWidth: true, selected: model.current?.id == e.id,
              subtitle: e.profiles[e.active].name, navImage: AppIcon(entry: e).image,
              id: "nav-\(e.id)", label: "\(e.name) \(e.profiles[e.active].name)",
              focus: $dialogFocus
            ) {
              model.selected = e.id
              model.details = false
              model.error = ""
            }
          }
          if !model.state.apps.isEmpty && !model.query.isEmpty
            && !model.state.apps.contains(where: {
              $0.name.localizedCaseInsensitiveContains(model.query)
            })
          {
            Text("No matching apps.").font(uiFont(11)).foregroundColor(Palette.muted).padding(10)
          }
        }.padding(.horizontal, 7)
      }
      bottom {
        DialogButton(
          title: "Add app", symbol: "plus", plain: true, enabled: model.fatal.isEmpty,
          id: "app-add", focus: $dialogFocus
        ) { model.chooseApp() }
      }
    }.frame(width: width)
  }
  func main(width: CGFloat) -> some View {
    VStack(spacing: 0) {
      Color.clear.frame(height: 43)
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if model.fixture {
            Text("Test data").font(uiFont(10)).frame(height: 11).foregroundColor(Palette.muted).padding(.bottom, 13)
          }
          if !model.error.isEmpty { notice(model.error, error: true) }
          if !model.recovery.isEmpty { notice(model.recovery, error: false) }
          if !model.fatal.isEmpty {
            notice(model.fatal + "\nSwitching is paused. Saved profiles are retained.", error: true)
          }
          if let e = model.current { detail(e, compact: width <= 720) } else { empty }
        }.padding(.horizontal, width <= 720 ? 19 : 26).padding(.top, width <= 720 ? 12 : 14)
          .padding(.bottom, width <= 720 ? 18 : 20).frame(maxWidth: .infinity, alignment: .leading)
      }
      bottom {
        HStack(spacing: 9.5) {
          DialogButton(
            title: "Backups", symbol: "folder", plain: true, id: "backups", focus: $dialogFocus
          ) { NSWorkspace.shared.open(URL(fileURLWithPath: model.engine.root)) }
          if let e = model.current {
            DialogButton(
              title: "Rename", symbol: "rename", plain: true, enabled: model.fatal.isEmpty,
              id: "rename", focus: $dialogFocus
            ) {
              model.names = e.profiles.map { $0.name }
              model.dialog = "rename"
            }
          }
        }
      }
    }.disabled(model.busy)
  }
  func notice(_ value: String, error: Bool) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Text(value).font(uiFont(11)).lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading)
      if error {
        Button {
          model.error = ""
        } label: {
          Icon(name: "close")
        }.buttonStyle(.plain)
      }
    }.padding(11).foregroundColor(
      error ? Color(red: 1, green: 184 / 255, blue: 198 / 255) : Palette.accent
    ).background(error ? Color(red: 91 / 255, green: 42 / 255, blue: 52 / 255) : Palette.raised)
      .cornerRadius(5).overlay(RoundedRectangle(cornerRadius: 5).stroke(Palette.outline)).padding(
        .bottom, 15)
  }
  var empty: some View {
    VStack(spacing: 0) {
      Icon(name: "switch", size: 26).frame(width: 56, height: 56).overlay(
        RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.outline)
      ).foregroundColor(Palette.muted).padding(.bottom, 20)
      Text("Add an application").font(uiFont(19, .medium))
      Text("Choose an app to create profiles.").font(uiFont(12)).foregroundColor(Palette.muted)
        .padding(.top, 12).padding(.bottom, 21)
      DialogButton(
        title: "Add app", symbol: "plus", primary: true, enabled: model.fatal.isEmpty,
        id: "app-add-empty", focus: $dialogFocus
      ) { model.chooseApp() }
    }.frame(maxWidth: .infinity, minHeight: 350)
  }
  func detail(_ e: Entry, compact: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        AppIcon(entry: e, size: 39)
        Text(e.name).font(uiFont(21, .medium)).tracking(-0.5)
      }.offset(y: 1).padding(.bottom, 23)
      Rectangle().fill(Palette.line).frame(height: 1)
      ForEach(Array(e.profiles.enumerated()), id: \.offset) { i, p in
        VStack(spacing: 0) {
          HStack(spacing: compact ? 9 : 13) {
            Icon(name: "user").foregroundColor(i == e.active ? Palette.accent : Palette.muted)
              .frame(width: compact ? 29 : 33, height: compact ? 29 : 33).background(
                i == e.active ? Palette.raised : Color.clear
              ).cornerRadius(7).overlay(
                RoundedRectangle(cornerRadius: 7).strokeBorder(
                  i == e.active ? Palette.accent : Palette.outline))
            VStack(alignment: .leading, spacing: 6) {
              Text(p.name).font(uiFont(14, .medium)).fixedSize(horizontal: false, vertical: true).frame(minHeight: 19.6)
              HStack(spacing: 5) {
                if i == e.active { Icon(name: "check", size: 12) }
                Text(i == e.active ? "Active" : p.snapshot == nil ? "Starts fresh" : "Saved").font(
                  uiFont(11))
              }.frame(height: 13.2).foregroundColor(i == e.active ? Palette.accent : Palette.muted)
            }.frame(maxWidth: .infinity, alignment: .leading)
            DialogButton(
              title: i == e.active ? "Open" : "Switch", symbol: i == e.active ? "open" : "arrow",
              primary: i != e.active, symbolTrailing: true, id: "profile-action-\(i)",
              label: i == e.active ? "Open \(e.name) with \(p.name)" : "Switch to \(p.name)",
              focus: $dialogFocus
            ) {
              if i == e.active { model.run { try $0.host.launch(e) } } else { model.switchTo(e, i) }
            }
            DialogButton(
              title: "Delete", plain: true, enabled: i != e.active, id: "profile-delete-\(i)",
              label: "Delete \(p.name)", focus: $dialogFocus
            ) { model.delete(e, i) }
          }.padding(.vertical, 21)
          Rectangle().fill(Palette.line).frame(height: 1)
        }
      }
      HStack(spacing: 0) {
        DialogButton(title: "+ Add profile", plain: true, id: "profile-add", focus: $dialogFocus) {
          model.newName = ""
          model.dialog = "new"
        }
        if !(e.deletedProfiles ?? []).isEmpty {
          DialogButton(title: "Undo delete", plain: true, id: "profile-undo", focus: $dialogFocus) {
            model.run { try $0.undoDelete(e.id) }
          }
        }
      }
      DialogButton(
        title: "Data & compatibility", symbol: "chevron", plain: true, fullWidth: true,
        selected: model.details, glyphSize: 14, id: "compatibility", focus: $dialogFocus
      ) { model.details.toggle() }.overlay(alignment: .top) {
        Rectangle().fill(Palette.line).frame(height: 1)
      }
      if model.details {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(e.paths, id: \.self) {
            Text(short($0)).font(
              Font(
                NSFont(name: "Menlo", size: 10)
                  ?? NSFont.monospacedSystemFont(ofSize: 10, weight: .regular))
            ).lineLimit(nil).fixedSize(horizontal: false, vertical: true).padding(10).frame(
              maxWidth: .infinity, alignment: .leading
            ).background(Palette.raised).cornerRadius(4)
          }
          if let note = e.compatibilityNote { Text(note) }
          Text(
            "Only these locations are switched. Keychain credentials, cloud settings, macOS preference files, and data elsewhere remain shared."
          )
          Text(
            "Apps with shared sign-ins or persistent background services may be incompatible. Stop using any other switch command for these folders."
          )
          Text(
            "Switching quits the app and saves its current profile. Interrupted changes are recovered before the next switch. Backups are retained."
          )
        }.font(uiFont(11)).lineSpacing(6).foregroundColor(Palette.muted).textSelection(.enabled)
      }
    }.disabled(!model.fatal.isEmpty)
  }
  var mainFocusOrder: [String] {
    var order = ["search"]
    order += model.state.apps.filter {
      model.query.isEmpty || $0.name.localizedCaseInsensitiveContains(model.query)
    }.map { "nav-\($0.id)" }
    if model.fatal.isEmpty { order.append("app-add") }
    if let e = model.current, model.fatal.isEmpty {
      for i in e.profiles.indices {
        order.append("profile-action-\(i)")
        if i != e.active { order.append("profile-delete-\(i)") }
      }
      order.append("profile-add")
      if !(e.deletedProfiles ?? []).isEmpty { order.append("profile-undo") }
      order.append("compatibility")
    } else if model.current == nil && model.fatal.isEmpty {
      order.append("app-add-empty")
    }
    order.append("backups")
    if model.current != nil && model.fatal.isEmpty { order.append("rename") }
    return order
  }
  func short(_ p: String) -> String {
    p.replacingOccurrences(of: "^/Users/[^/]+/", with: "~/", options: .regularExpression)
  }
  func field(_ label: String, _ value: Binding<String>, _ id: String, hint: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 5) {
        Text(label).font(uiFont(12))
        if let hint { Text(hint).font(uiFont(10)).foregroundColor(Palette.muted) }
      }.frame(height: 14.4)
      ProfileInput(
        text: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = limited($0) }),
        placeholder: id == "new" ? "New profile" : id == "name0" ? "Personal" : id == "name1" ? "Work" : "", id: id, label: label, focus: $dialogFocus
      ).padding(.horizontal, 10).frame(height: 35).background(Palette.raised).cornerRadius(5)
        .overlay(
          RoundedRectangle(cornerRadius: 5).strokeBorder(
            dialogFocus == id ? Palette.accent : Palette.outline)
        ).overlay(
          RoundedRectangle(cornerRadius: 7).stroke(
            dialogFocus == id ? Palette.accent : Color.clear, lineWidth: 2
          ).padding(-4))
    }.padding(.vertical, 7)
  }
  var dialogFields: some View {
    VStack(alignment: .leading, spacing: 0) {
      if model.dialog == "new" {
        field("Profile name", $model.newName, "new").padding(.vertical, 7)
        Text("Starts fresh. Your current profile stays active.").font(uiFont(11)).frame(height: 19.8).foregroundColor(
          Palette.muted
        ).padding(.top, 12)
      } else if model.dialog == "rename" {
        VStack(spacing: 0) {
          ForEach(model.names.indices, id: \.self) { i in
            field(
              "Profile \(i+1)", Binding(get: { model.names[i] }, set: { model.names[i] = $0 }),
              "rename\(i)")
          }
        }.padding(.vertical, 7)
      } else if let d = model.draft {
        HStack(spacing: 10) {
          AppIcon(entry: Entry(name: d.name, appPath: d.appPath, bundleId: d.bundleId, paths: d.paths, names: d.names), size: 28)
          VStack(alignment: .leading, spacing: 4) {
            Text(d.name).font(uiFont(12, .medium)).frame(height: 14.4)
            Text(short(d.appPath)).font(uiFont(10)).foregroundColor(Palette.muted).lineSpacing(3)
              .frame(height: 15 * wrappedLines(short(d.appPath), width: 373, size: 10), alignment: .leading)
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 18)
          .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
          .padding(.bottom, 18)
        if d.sandboxed {
          Text(
            "This app uses the macOS sandbox. Its containers and credentials cannot be switched safely in this version."
          ).foregroundColor(.pink)
        } else {
          ForEach(0..<2, id: \.self) { i in
            field(
              i == 0 ? "First profile" : "Second profile",
              Binding(get: { model.draft?.names[i] ?? "" }, set: { model.draft?.names[i] = $0 }),
              "name\(i)", hint: i == 0 ? "current settings" : "starts fresh").padding(.top, i == 0 ? -7 : 0)
          }
          HStack {
            Text("Data locations").font(uiFont(12, .medium))
            Spacer()
            DialogButton(
              title: "Add location", symbol: "plus", plain: true, glyphSize: 14, id: "dialog-folder",
              focus: $dialogFocus
            ) { model.chooseData() }
          }.padding(.top, 15).padding(.bottom, 11)
          VStack(spacing: 0) {
            if d.paths.isEmpty {
              Text(
                "No supported data found. Choose this app’s settings file or folder inside Library/Application Support."
              ).font(uiFont(11)).lineSpacing(5.8).foregroundColor(Palette.muted)
                .frame(height: 19.8 * wrappedLines(emptyDataMessage, width: 385, size: 11), alignment: .leading)
                .padding(.vertical, 10).padding(.horizontal, 12)
            }
            ForEach(Array(d.paths.enumerated()), id: \.offset) { i, p in
              HStack {
                Text(short(p)).font(.system(size: 10, design: .monospaced)).frame(
                  maxWidth: .infinity, alignment: .leading)
                DialogButton(
                  title: "", symbol: "close", plain: true, id: "dialog-remove\(i)",
                  label: "Remove folder \(short(p))", focus: $dialogFocus
                ) { model.draft?.paths.remove(at: i) }
              }.padding(9)
            }
          }.padding(1).frame(maxWidth: .infinity, alignment: .leading).background(Palette.raised).cornerRadius(5).overlay(
            RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.outline))
          Text(
            setupNote(d)
          ).font(uiFont(11)).lineSpacing(5.8).foregroundColor(Palette.muted)
            .frame(height: 19.8 * wrappedLines(setupNote(d), width: 411, size: 11), alignment: .leading).padding(.top, 12)
        }
      }
    }
  }
  var dialog: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(
          model.dialog == "new"
            ? "Add profile" : model.dialog == "rename" ? "Rename profiles" : "Add application"
        ).font(uiFont(17, .medium)).tracking(-0.3)
        Spacer()
        DialogButton(
          title: "", symbol: "close", plain: true, id: "dialog-close",
          label: model.dialog == "rename" ? "Close rename" : "Close setup", focus: $dialogFocus
        ) {
          model.dialog = ""
          model.draft = nil
        }
      }.padding(.bottom, 20)
      if !model.error.isEmpty { notice(model.error, error: true) }
      if model.dialog == "new" {
        dialogFields.frame(maxHeight: .infinity, alignment: .top)
      } else {
        ScrollView { dialogFields.padding(.trailing, 3) }
      }
      HStack(spacing: 9) {
        Spacer()
        DialogButton(title: "Cancel", id: "dialog-cancel", focus: $dialogFocus) {
          model.dialog = ""
          model.draft = nil
        }
        DialogButton(
          title: model.dialog == "new"
            ? "Add profile" : model.dialog == "rename" ? "Save" : "Add app", primary: true,
          enabled: model.dialog != "setup"
            || (model.draft?.paths.isEmpty == false && model.draft?.sandboxed != true),
          id: "dialog-save", focus: $dialogFocus
        ) { saveDialog() }
      }.padding(.top, 20)
    }.padding(23).background(Palette.canvas).cornerRadius(11).overlay(
      RoundedRectangle(cornerRadius: 11).strokeBorder(Palette.outline)
    ).shadow(color: .black.opacity(0.4), radius: 25, y: 16)
  }
  var focusOrder: [String] {
    var order = ["dialog-close"]
    switch model.dialog {
    case "new": order.append("new")
    case "rename": order += model.names.indices.map { "rename\($0)" }
    case "setup":
      if model.draft?.sandboxed != true {
        order += ["name0", "name1", "dialog-folder"]
        order += (model.draft?.paths.indices.map { "dialog-remove\($0)" } ?? [])
      }
    default: return []
    }
    order.append("dialog-cancel")
    if model.dialog != "setup"
      || (model.draft?.sandboxed != true && model.draft?.paths.isEmpty == false)
    {
      order.append("dialog-save")
    }
    return order
  }
  func dialogHeight(_ height: CGFloat) -> CGFloat {
    min(
      height - 40,
      model.dialog == "new"
        ? 263
        : model.dialog == "rename" ? ceil(159 + CGFloat(model.names.count) * 71.4) : setupHeight)
  }
  var emptyDataMessage: String {
    "No supported data found. Choose this app’s settings file or folder inside Library/Application Support."
  }
  func setupNote(_ draft: Draft) -> String {
    (draft.compatibilityNote.map { $0 + " " } ?? "") + "Include only this app’s own files and folders. Keychain, cloud settings, and macOS preference files stay shared. The app will quit to save its current settings."
  }
  func wrappedLines(_ text: String, width: CGFloat, size: CGFloat) -> CGFloat {
    let storage = NSTextStorage(string: text, attributes: [.font: NSFont.systemFont(ofSize: size)])
    let layout = NSLayoutManager()
    let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    layout.addTextContainer(container)
    storage.addLayoutManager(layout)
    layout.ensureLayout(for: container)
    var count = 0
    layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { _, _, _, _, _ in count += 1 }
    return CGFloat(max(1, count))
  }
  var setupHeight: CGFloat {
    guard let draft = model.draft else { return 550 }
    let chosen = max(28, 14.4 + 4 + 15 * wrappedLines(short(draft.appPath), width: 373, size: 10)) + 17 + 1 + 18
    let locations: CGFloat = draft.paths.isEmpty
      ? 22 + 19.8 * wrappedLines(emptyDataMessage, width: 385, size: 11)
      : min(120, 2 + draft.paths.reduce(CGFloat(0)) { $0 + max(25, 17 * wrappedLines(short($1), width: 349, size: 10)) + 14 } + CGFloat(max(0, draft.paths.count - 1)))
    return ceil(46 + 48 + chosen + 2 * 57 + 14 + 22 + 28 + 11 + locations + 12 + 19.8 * wrappedLines(setupNote(draft), width: 411, size: 11) + 52.4)
  }
  func limited(_ value: String) -> String {
    var result = ""
    for character in value {
      if (result + String(character)).utf16.count > 40 { break }
      result.append(character)
    }
    return result
  }
  func saveDialog() {
    guard let e = model.current, model.dialog != "setup" else {
      model.saveSetup()
      return
    }
    let mode = model.dialog
    let n = model.newName
    let names = model.names
    model.run { engine in
      if mode == "new" {
        try engine.addProfile(e.id, name: n)
      } else {
        try engine.rename(e.id, names: names)
      }
      DispatchQueue.main.async { model.dialog = "" }
    }
  }
}
@MainActor final class ProfileWindow: NSWindow {
  var model: Model?
  var activeInputID: String?
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, event.keyCode == 53, let model, !model.dialog.isEmpty {
      if !model.busy {
        model.dialog = ""
        model.draft = nil
      }
      return
    }
    if event.type == .keyDown, event.keyCode == 48, let model {
      if model.busy { return }
      if let id = (firstResponder as? DialogAction)?.identifier?.rawValue
        ?? ((firstResponder as? NSTextView)?.isFieldEditor == true ? activeInputID : nil)
      {
        model.observeNativeFocus?(id)
      }
      if !model.dialog.isEmpty {
        model.cycleDialogFocus?(event.modifierFlags.contains(.shift))
        return
      }
      model.cycleMainFocus?(event.modifierFlags.contains(.shift))
      return
    }
    super.sendEvent(event)
  }
  override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
    let editor = super.fieldEditor(createFlag, for: object)
    (editor as? NSTextView)?.insertionPointColor = NSColor(Palette.text)
    return editor
  }
}
@MainActor final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
  var window: NSWindow!
  var model: Model!
  var status: NSStatusItem!
  var foreground: NSRunningApplication?
  var fixtureMenuTarget: (name: String, bundleId: String, appPath: String)?
  var captureTimer: Timer?
  var observer: NSObjectProtocol?
  var quitting = false
  func applicationDidFinishLaunching(_ notification: Notification) {
    let fixture = CommandLine.arguments.contains("--fixture")
    let supplied = argument("--root")
    let testOnly = [
      "--root", "--capture", "--host-check", "--target", "--benchmark", "--compact-test",
      "--many-profiles", "--empty", "--import-legacy", "--probe-import", "--self-check", "--recovery-dialog-check",
    ].contains { CommandLine.arguments.contains($0) }
    guard !testOnly || fixture,
      !fixture
        || (supplied?.hasPrefix("/private/tmp/profile-switcher-fixture-") == true
          && (try? Files.canonical(supplied!)) == supplied!),
      argument("--capture") == nil
        || (supplied != nil && argument("--capture")!.hasPrefix(supplied! + "/")
          && Files.normalize(argument("--capture")!) == argument("--capture")!
          && (try? Files.noLinks(argument("--capture")!)) != nil)
    else {
      NSApp.terminate(nil)
      return
    }
    let library =
      fixture
      ? supplied! + "/Library"
      : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library").path
    let legacy = library + "/Application Support/Profile Switcher"
    let root = legacy + "/native-v1"
    let engine = Engine(
      root: root, library: library, host: fixture ? FixtureHost() : MacHost(), protectedRoot: legacy
    )
    model = Model(engine: engine, fixture: fixture, legacy: legacy)
    window = ProfileWindow(
      contentRect: NSRect(
        x: 0, y: 0, width: CommandLine.arguments.contains("--compact-test") ? 640 : 780,
        height: CommandLine.arguments.contains("--compact-test") ? 520 : 590),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    (window as? ProfileWindow)?.model = model
    window.title = "Profile Switcher"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.backgroundColor = NSColor(Palette.canvas)
    window.minSize = NSSize(width: 640, height: 520)
    window.isReleasedWhenClosed = false
    window.delegate = self
    let titlebarHeight = window.frame.height - window.contentLayoutRect.height
    let hosting = NSHostingView(
      rootView: ProfileView(model: model).frame(minWidth: 640, minHeight: 520 - titlebarHeight)
        .ignoresSafeArea(.container, edges: .top))
    hosting.sizingOptions = [.minSize]
    window.contentView = hosting
    window.minSize = NSSize(width: 640, height: 520)
    window.center()
    model.showWindow = { [weak self] in self?.show() }
    let app = NSMenu()
    let application = NSMenu()
    application.addItem(
      withTitle: "About Profile Switcher",
      action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    application.addItem(.separator())
    application.addItem(
      withTitle: "Hide Profile Switcher", action: #selector(NSApplication.hide(_:)),
      keyEquivalent: "h")
    let hideOthers = NSMenuItem(
      title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)),
      keyEquivalent: "h")
    hideOthers.keyEquivalentModifierMask = [.command, .option]
    application.addItem(hideOthers)
    application.addItem(.separator())
    application.addItem(
      withTitle: "Quit Profile Switcher", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    let item = NSMenuItem()
    item.submenu = application
    app.addItem(item)
    let edit = NSMenu(title: "Edit")
    for (title, selector, key) in [
      ("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
      ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"),
    ] {
      if title == "Cut" { edit.addItem(.separator()) }
      edit.addItem(withTitle: title, action: Selector(selector), keyEquivalent: key)
    }
    let ei = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
    ei.submenu = edit
    app.addItem(ei)
    let wm = NSMenu(title: "Window")
    wm.addItem(
      withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    wm.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
    wm.addItem(
      withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)),
      keyEquivalent: "")
    let wi = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
    wi.submenu = wm
    app.addItem(wi)
    NSApp.windowsMenu = wm
    for (scope, menu) in [("application", application), ("edit", edit), ("window", wm)] {
      for (index, entry) in menu.items.enumerated() {
        entry.identifier = NSUserInterfaceItemIdentifier("profile-switcher.authored.\(scope).\(index)")
      }
    }
    NSApp.mainMenu = app
    let initial = NSWorkspace.shared.frontmostApplication
    if initial?.processIdentifier != getpid() { foreground = initial }
    observer = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] n in
      guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
        app.processIdentifier != getpid()
      else { return }
      MainActor.assumeIsolated { self?.foreground = app }
    }
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    status.button?.toolTip = "Profile Switcher"
    if let url = Bundle.main.url(forResource: "tray", withExtension: "png"),
      let image = NSImage(contentsOf: url)
    {
      image.size = NSSize(width: 18, height: 18)
      image.isTemplate = true
      status.button?.image = image
    } else {
      status.button?.title = "⇄"
    }
    let menu = NSMenu()
    menu.delegate = self
    status.menu = menu
    if fixture, CommandLine.arguments.contains("--host-check") {
      guard let target = argument("--target"), target.hasPrefix(supplied! + "/"),
        (try? metadata(target).1) == "local.profileswitcher.nativefixture"
      else {
        NSApp.terminate(nil)
        return
      }
      model.hostCheck(supplied!, target)
      return
    }
    show()
    model.load()
    if fixture && CommandLine.arguments.contains("--self-check") {
      Task { await systemCheck(supplied!) }
    }
    if fixture && CommandLine.arguments.contains("--probe-import") {
      Task {
        for _ in 0..<200 {
          try? await Task.sleep(nanoseconds: 50_000_000)
          if !model.busy {
            try? Files.atomic(["loaded": model.fatal.isEmpty], supplied! + "/probe-results.json")
            NSApp.terminate(nil)
            return
          }
        }
      }
    }
    if fixture {
      Task {
        for _ in 0..<200 {
          try? await Task.sleep(nanoseconds: 50_000_000)
          if !model.busy && !model.state.apps.isEmpty {
            try? Files.atomic(["ready": true], supplied! + "/ready.json")
            if CommandLine.arguments.contains("--recovery-dialog-check") { self.exportRecovery() }
            break
          }
        }
      }
    }
    if fixture, let capture = argument("--capture") {
      captureTimer = startFixtureCapture(root:URL(fileURLWithPath:supplied!)) { [weak self] in self?.window?.attachedSheet?.contentView ?? NSApp.modalWindow?.contentView ?? self?.window?.contentView }
      Task {
        for _ in 0..<100 {
          try? await Task.sleep(nanoseconds: 100_000_000)
          if !model.busy && !model.state.apps.isEmpty { break }
        }
        window.displayIfNeeded()
        if let view = window.contentView,
          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        {
          view.cacheDisplay(in: view.bounds, to: rep)
          try? rep.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: capture))
        }
      }
    }
  }
  func show() {
    NSApp.setActivationPolicy(.regular)
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show()
    return true
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard !model.busy else { return false }
    sender.orderOut(nil)
    NSApp.setActivationPolicy(.accessory)
    return false
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    model?.busy == true ? .terminateCancel : .terminateNow
  }
  func menuWillOpen(_ menu: NSMenu) {
    menu.autoenablesItems = false
    menu.removeAllItems()
    let current = NSWorkspace.shared.frontmostApplication
    if current?.processIdentifier != getpid() { foreground = current }
    func item(
      _ title: String, _ action: Selector?, _ represented: Any? = nil, _ enabled: Bool = true
    ) {
      let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
      i.target = self
      i.representedObject = represented
      i.isEnabled = enabled
      menu.addItem(i)
    }
    let target =
      fixtureMenuTarget
      ?? foreground.flatMap { app in
        guard let path = app.bundleURL?.path, let id = app.bundleIdentifier else { return nil }
        return (name: app.localizedName ?? "Application", bundleId: id, appPath: path)
      }
    item(target?.name ?? "No active application", nil, nil, false)
    if let target {
      let path = target.appPath
      let id = target.bundleId
      if let e = model.state.apps.first(where: { Engine.matches($0, bundleId: id, path: path) }) {
        for (k, p) in e.profiles.enumerated() {
          item(
            p.name, #selector(quickSwitch(_:)), [e.id, String(k)],
            !model.busy && model.fatal.isEmpty && k != e.active)
          menu.items.last?.state = k == e.active ? .on : .off
        }
        item("Add profile…", #selector(quickAdd(_:)), e.id, !model.busy && model.fatal.isEmpty)
      } else {
        item(
          "Create profiles…", #selector(quickSetup(_:)), path, !model.busy && model.fatal.isEmpty)
      }
    }
    menu.addItem(.separator())
    item("Open Profile Switcher", #selector(openWindow))
    item(
      "Export recovery copy…", #selector(exportRecovery), nil, !model.busy && model.fatal.isEmpty)
    item("Quit Profile Switcher", #selector(quit), nil, !model.busy)
  }
  @objc func quickSwitch(_ item: NSMenuItem) {
    guard let values = item.representedObject as? [String],
      let e = model.state.apps.first(where: { $0.id == values[0] }), let index = Int(values[1])
    else { return }
    model.switchTo(e, index)
  }
  @objc func quickAdd(_ item: NSMenuItem) {
    guard let id = item.representedObject as? String else { return }
    show()
    model.selected = id
    model.newName = ""
    model.dialog = "new"
  }
  @objc func quickSetup(_ item: NSMenuItem) {
    guard let p = item.representedObject as? String else { return }
    show()
    model.prepare(p)
  }
  @objc func openWindow() { show() }
  @objc func exportRecovery() { model.exportRecovery() }
  @objc func quit() { NSApp.terminate(nil) }
}
if Bundle.main.object(forInfoDictionaryKey: "NativeMigrationFixtureOnly") as? Bool == true {
  guard CommandLine.arguments.contains("--fixture"), let root = argument("--root"),
    root.hasPrefix("/private/tmp/profile-switcher-fixture-"),
    (try? Files.canonical(root)) == root
  else {
    FileHandle.standardOutput.write(Data("PROFILE_SWITCHER_NATIVE_FIXTURE_ONLY_REJECTED\n".utf8))
    exit(78)
  }
}
UserDefaults.standard.register(defaults: ["AppleFontSmoothing": 0])
MainActor.assumeIsolated {
  let app = NSApplication.shared
  let delegate = Delegate()
  app.delegate = delegate
  withExtendedLifetime(delegate) { app.run() }
}
