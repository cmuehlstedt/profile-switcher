import AppKit
import ProfileCore

@MainActor extension Delegate {
  func systemCheck(_ base: String) async {
    var checks: [String: Bool] = [:]
    do {
      for _ in 0..<200 {
        if !model.busy && !model.state.apps.isEmpty { break }
        try await Task.sleep(nanoseconds: 50_000_000)
      }
      guard model.fatal.isEmpty, let entry = model.current, !model.busy else {
        throw ProfileError("Fixture initialization failed.")
      }
      checks["syntheticSecondCopyDetected"] = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier=="local.profileswitcher.desktop" && $0.processIdentifier != getpid() }
      let productionGate=Model(engine:model.engine,fixture:false,legacy:model.legacy)
      do { try productionGate.legacyStopped();checks["productionModelWriterGuard"]=false }
      catch { checks["productionModelWriterGuard"]=error.localizedDescription.contains("Quit the Electron version") }
      do { _ = try MacHost().running(entry);checks["productionFilesystemWriterGuard"]=false }
      catch { checks["productionFilesystemWriterGuard"]=error.localizedDescription.contains("The Electron version opened") }
      let digest = try Files.digest([model.engine.stateFile, model.engine.root + "/snapshots"])
      checks["defaultDimensions"] = window.frame.size == NSSize(width: 780, height: 590)
      try Files.atomic(
        [
          "minimumWidth": window.minSize.width, "minimumHeight": window.minSize.height,
          "contentMinimumWidth": window.contentMinSize.width,
          "contentMinimumHeight": window.contentMinSize.height, "frameWidth": window.frame.width,
          "frameHeight": window.frame.height,
        ], base + "/geometry.json")
      checks["minimumDimensions"] = window.minSize == NSSize(width: 640, height: 520)
      let inventory = NSApp.mainMenu?.items.map { top in
        ["title": top.title, "items": top.submenu?.items.map { item in
          ["title": item.title, "key": item.keyEquivalent,
           "action": item.action.map(NSStringFromSelector) ?? "",
           "id": item.identifier?.rawValue ?? "",
           "modifiers": String(item.keyEquivalentModifierMask.rawValue),
           "separator": String(item.isSeparatorItem)]
        } ?? []] as [String: Any]
      } ?? []
      try JSONSerialization.data(withJSONObject: inventory, options: [.prettyPrinted, .sortedKeys])
        .write(to: URL(fileURLWithPath: base + "/menus.json"))
      let edit = NSApp.mainMenu?.items.first { $0.title == "Edit" }?.submenu
      try Files.atomic(edit?.items.map {
        ["title": $0.title, "key": $0.keyEquivalent, "separator": String($0.isSeparatorItem)]
      } ?? [], base + "/edit-menu.json")
      // The original template defines roles. AppKit can insert its own items
      // anywhere; retain ownership rather than infer it from runtime positions.
      func owned(_ menu: NSMenu?, _ scope: String) -> [NSMenuItem] {
        menu?.items.filter { $0.identifier?.rawValue.hasPrefix("profile-switcher.authored.\(scope).") == true } ?? []
      }
      func roles(_ items: [NSMenuItem], _ scope: String, _ actions: [String], _ keys: [String]) -> Bool {
        items.map { $0.identifier?.rawValue ?? "" } == actions.indices.map { "profile-switcher.authored.\(scope).\($0)" }
          && items.map { $0.action.map(NSStringFromSelector) ?? "" } == actions
          && items.map(\.keyEquivalent) == keys
      }
      let authoredEdit = owned(edit, "edit")
      checks["editMenuParity"] = authoredEdit.map { $0.isSeparatorItem ? "separator" : $0.title }
        == ["Undo", "Redo", "separator", "Cut", "Copy", "Paste", "Select All"]
        && roles(authoredEdit, "edit", ["undo:", "redo:", "", "cut:", "copy:", "paste:", "selectAll:"], ["z", "Z", "", "x", "c", "v", "a"])
      let application = NSApp.mainMenu?.items.first?.submenu
      let authoredApplication = owned(application, "application")
      checks["applicationMenuParity"] = authoredApplication.map {
        $0.isSeparatorItem ? "separator" : $0.title
      } == ["About Profile Switcher", "separator", "Hide Profile Switcher", "Hide Others",
        "separator", "Quit Profile Switcher"]
        && roles(authoredApplication, "application", ["orderFrontStandardAboutPanel:", "", "hide:", "hideOtherApplications:", "", "terminate:"], ["", "", "h", "h", "", "q"])
        && authoredApplication.first { $0.action == #selector(NSApplication.hideOtherApplications(_:)) }?.keyEquivalentModifierMask
          == [.command, .option]
      let windowMenu = NSApp.mainMenu?.items.first { $0.title == "Window" }?.submenu
      let authoredWindow = owned(windowMenu, "window")
      checks["windowMenuParity"] = authoredWindow.map(\.title)
        == ["Minimize", "Zoom", "Bring All to Front"]
        && roles(authoredWindow, "window", ["performMiniaturize:", "performZoom:", "arrangeInFront:"], ["m", "", ""])
      for (scope, items, actions, keys) in [
        ("application", authoredApplication, ["orderFrontStandardAboutPanel:", "", "hide:", "hideOtherApplications:", "", "terminate:"], ["", "", "h", "h", "", "q"]),
        ("edit", authoredEdit, ["undo:", "redo:", "", "cut:", "copy:", "paste:", "selectAll:"], ["z", "Z", "", "x", "c", "v", "a"]),
        ("window", authoredWindow, ["performMiniaturize:", "performZoom:", "arrangeInFront:"], ["m", "", ""])
      ] {
        checks[scope + "MenuParity"] = checks[scope + "MenuParity"] == true
          && !roles(Array(items.dropFirst()), scope, actions, keys)
          && !roles(Array(items.reversed()), scope, actions, keys)
      }
      checks["separateStore"] = model.engine.root == model.legacy + "/native-v1"
      let beforeConfirmation = model.state
      func cancelledConfirmation(_ style: NSAlert.Style, _ cancel: Int, _ titles: [String], _ action: () -> Void) async -> Bool {
        var observed = false
        model.confirmationProbe = { alert in
          observed = alert.window.sheetParent === self.window && alert.alertStyle == style
            && alert.buttons.map(\.title) == titles && self.model.busy
            && alert.buttons[cancel].keyEquivalent == (cancel == 0 ? "\r" : "\u{1b}")
            && alert.buttons.first?.keyEquivalent == "\r"
            && alert.window.defaultButtonCell === alert.buttons.first?.cell
          DispatchQueue.main.async { alert.buttons[cancel].performClick(nil) }
        }
        action()
        for _ in 0..<100 {
          if !model.busy { break }
          try? await Task.sleep(nanoseconds: 20_000_000)
        }
        model.confirmationProbe = nil
        return observed && !model.busy && model.state == beforeConfirmation
      }
      checks["switchConfirmationCancellation"] = await cancelledConfirmation(.warning, 1, ["Switch profile", "Cancel"]) {
        model.switchTo(entry, 1)
      }
      checks["deleteConfirmationCancellation"] = await cancelledConfirmation(.critical, 0, ["Cancel", "Delete profile"]) {
        model.delete(entry, 1)
      }
      model.draft = Draft(name: entry.name, appPath: entry.appPath, bundleId: entry.bundleId,
        paths: entry.paths, sandboxed: false)
      checks["setupConfirmationCancellation"] = await cancelledConfirmation(.warning, 1, ["Save first profile", "Cancel"]) {
        model.saveSetup()
      }
      model.draft = nil
      var keyTraces: [[String: String]] = []
      func keyedConfirmation(_ cancel: Int, _ keyCode: UInt16, _ expected: NSApplication.ModalResponse) async throws -> Bool {
        let alert = NSAlert()
        alert.messageText = "Disposable keyboard confirmation"
        alert.addButton(withTitle: cancel == 0 ? "Cancel" : "Accept")
        alert.addButton(withTitle: cancel == 0 ? "Delete fixture" : "Cancel")
        var received: NSApplication.ModalResponse?
        var ownSheet = false
        model.busy = true
        runAlert(alert, cancel: cancel, presented: { shown in
          ownSheet = shown.window.sheetParent === self.window && self.model.busy
          guard ownSheet, let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: shown.window.windowNumber, context: nil,
            characters: keyCode == 53 ? "\u{1b}" : "\r",
            charactersIgnoringModifiers: keyCode == 53 ? "\u{1b}" : "\r",
            isARepeat: false, keyCode: keyCode) else { return }
          // Queue only inside this disposable application's own event stream.
          DispatchQueue.main.async { NSApp.postEvent(event, atStart: false) }
        }) { response in
          received = response
          self.model.busy = false
        }
        for _ in 0..<100 {
          if received != nil { break }
          try await Task.sleep(nanoseconds: 20_000_000)
        }
        keyTraces.append(["cancelIndex": String(cancel), "keyCode": String(keyCode),
          "expected": String(expected.rawValue), "received": received.map { String($0.rawValue) } ?? "timeout",
          "ownSheet": String(ownSheet), "busyReleased": String(!model.busy)])
        try Files.atomic(keyTraces, base + "/confirmation-keys.json")
        guard received != nil else { throw ProfileError("Disposable sheet key event timed out.") }
        return ownSheet && received == expected && !model.busy && window.attachedSheet == nil
          && model.state == beforeConfirmation
      }
      checks["confirmationEscapeDefaultCancel"] = try await keyedConfirmation(0, 53, .alertFirstButtonReturn)
      checks["confirmationEscapeSecondCancel"] = try await keyedConfirmation(1, 53, .alertSecondButtonReturn)
      checks["confirmationReturnDefaultCancel"] = try await keyedConfirmation(0, 36, .alertFirstButtonReturn)
      checks["confirmationReturnDefaultAccept"] = try await keyedConfirmation(1, 36, .alertFirstButtonReturn)
      fixtureMenuTarget = (entry.name, entry.bundleId, entry.appPath)
      let menu = NSMenu()
      menuWillOpen(menu)
      let profiles = menu.items.filter { $0.representedObject is [String] }
      checks["profileMenu"] =
        profiles.count == entry.profiles.count
        && profiles.enumerated().allSatisfy { index, item in
          item.state == (index == entry.active ? .on : .off)
            && item.isEnabled == (index != entry.active)
        }
      fixtureMenuTarget = (entry.name, entry.bundleId, entry.appPath + ".other.app")
      menuWillOpen(menu)
      checks["alternateCopyNotMatched"] =
        menu.items.filter { $0.representedObject is [String] }.isEmpty
        && menu.items.contains { $0.title == "Create profiles…" }
      fixtureMenuTarget = (entry.name, entry.bundleId, entry.appPath)
      model.busy = true
      menuWillOpen(menu)
      checks["busyMenuDisabled"] =
        menu.items.filter { $0.representedObject is [String] }.allSatisfy { !$0.isEnabled }
        && menu.items.first { $0.title == "Quit Profile Switcher" }?.isEnabled == false
      model.busy = false
      _ = windowShouldClose(window)
      try await Task.sleep(nanoseconds: 100_000_000)
      checks["closeHidesWindowAndDock"] =
        !window.isVisible && NSApp.activationPolicy() == .accessory && status.button != nil
      show()
      try await Task.sleep(nanoseconds: 100_000_000)
      checks["openRestoresWindowAndDock"] = window.isVisible && NSApp.activationPolicy() == .regular
      checks["browsingPreservesArchive"] =
        try Files.digest([model.engine.stateFile, model.engine.root + "/snapshots"]) == digest
      fixtureMenuTarget = nil
    } catch { checks["complete"] = false }
    try? Files.atomic(checks, base + "/system-results.json")
    NSApp.terminate(nil)
  }
}
