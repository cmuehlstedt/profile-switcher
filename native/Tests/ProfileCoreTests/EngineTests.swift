import Darwin
import Foundation
import XCTest

@testable import ProfileCore

final class TestHost: ProfileCore.Host {
  var isRunning = false
  var refuses = false
  var startsAfterStage = false
  var launches = 0
  var launchFails = false
  var onStop: (() throws -> Void)?
  var onRunning: (() throws -> Void)?
  func running(_ e: Entry) throws -> Bool {
    try onRunning?()
    return isRunning
  }
  func stop(_ e: Entry) throws {
    try onStop?()
    if refuses { throw ProfileError("Quit cancelled") }
    isRunning = false
  }
  func launch(_ e: Entry) throws {
    if launchFails { throw ProfileError("Unavailable") }
    launches += 1
  }
}
final class EngineTests: XCTestCase {
  var base = "", library = "", data = "", root = ""
  var engine: Engine!
  var host: TestHost!
  override func setUpWithError() throws {
    base =
      try Files.canonical(FileManager.default.temporaryDirectory.path)
      + "/profile-switcher-fixture-" + UUID().uuidString
    library = base + "/Library"
    data = library + "/Application Support/Fixture Editor"
    root = library + "/Application Support/Profile Switcher"
    try Files.dir(data)
    try Data("original".utf8).write(to: URL(fileURLWithPath: data + "/settings"))
    host = TestHost()
    engine = Engine(root: root, library: library, host: host)
    try engine.load()
  }
  override func tearDownWithError() throws {
    engine = nil
    try Files.remove(base)
  }
  func add(_ names: [String] = ["Personal", "Work"], extra: [String] = []) throws -> Entry {
    try engine.add(
      Entry(
        name: "Fixture Editor", appPath: base + "/Fixture Editor.app",
        bundleId: "local.fixture.editor", paths: [data] + extra, names: names))
  }
  func text(_ path: String? = nil) throws -> String {
    try String(contentsOfFile: (path ?? data) + "/settings", encoding: .utf8)
  }
  func write(_ s: String, _ p: String? = nil) throws {
    let d = p ?? data
    try Files.dir(d)
    try Data(s.utf8).write(to: URL(fileURLWithPath: d + "/settings"))
  }
  func reopen() throws {
    engine = nil
    engine = Engine(root: root, library: library, host: host)
    try engine.load()
  }
  func testRegistrationCapturesFirstFreshSecond() throws {
    let e = try add()
    XCTAssertNotNil(e.profiles[0].snapshot)
    XCTAssertNil(e.profiles[1].snapshot)
    let s = root + "/snapshots/" + e.id + "/" + e.profiles[0].snapshot!
    XCTAssertEqual(try text(s + "/0"), "original")
    XCTAssertEqual(try text(), "original")
    XCTAssertEqual(host.launches, 0)
  }
  func testRecoveryExportRejectsSourceDescendantBeforeCreatingDestination() throws {
    _ = try add()
    let before = try Files.digest([engine.stateFile, root + "/snapshots"])
    for destination in [root + "/snapshots/recovery-copy", root + "/recovery-copy", root + "/snapshots/../recovery-copy", root.uppercased() + "/recovery-copy"] {
      XCTAssertThrowsError(try engine.exportRecovery(destination))
      XCTAssertFalse(Files.exists(Files.normalize(destination)))
    }
    XCTAssertEqual(try Files.digest([engine.stateFile, root + "/snapshots"]), before)
    XCTAssertEqual(try text(), "original")
  }
  func testRoundTripPreservesEveryOutgoingEdit() throws {
    let e = try add()
    _ = try engine.switchProfile(e.id, target: 1)
    XCTAssertFalse(Files.exists(data))
    try write("work")
    _ = try engine.switchProfile(e.id, target: 0)
    XCTAssertEqual(try text(), "original")
    try write("personal edited")
    _ = try engine.switchProfile(e.id, target: 1)
    XCTAssertEqual(try text(), "work")
    _ = try engine.switchProfile(e.id, target: 0)
    XCTAssertEqual(try text(), "personal edited")
  }
  func testMultipleAndMissingLocations() throws {
    let second = library + "/Caches/Fixture Editor"
    try Files.dir((second as NSString).deletingLastPathComponent)
    let e = try add(extra: [second])
    _ = try engine.switchProfile(e.id, target: 1)
    try write("B")
    try write("cache B", second)
    _ = try engine.switchProfile(e.id, target: 0)
    XCTAssertEqual(try text(), "original")
    XCTAssertFalse(Files.exists(second))
    _ = try engine.switchProfile(e.id, target: 1)
    XCTAssertEqual(try text(second), "cache B")
  }
  func test128ProfilesPersist() throws {
    let e = try add()
    for i in 2..<128 { try engine.addProfile(e.id, name: "Profile \(i+1)") }
    try reopen()
    XCTAssertEqual(try engine.entry(e.id).profiles.count, 128)
    XCTAssertEqual(engine.state.version, 2)
    _ = try engine.switchProfile(e.id, target: 127)
    XCTAssertEqual(try engine.entry(e.id).active, 127)
  }
  func testRenamePreservesSnapshots() throws {
    let e = try add()
    let before = try Files.digest([root + "/snapshots"])
    try engine.rename(e.id, names: ["Home", "Office"])
    try reopen()
    XCTAssertEqual(try engine.entry(e.id).profiles.map { $0.name }, ["Home", "Office"])
    XCTAssertEqual(try Files.digest([root + "/snapshots"]), before)
  }
  func testNamesValidateWithoutMutation() throws {
    let e = try add()
    let before = engine.state
    for n in ["", "  ", String(repeating: "x", count: 41), String(repeating: "😀", count: 21)] {
      XCTAssertThrowsError(try engine.addProfile(e.id, name: n))
      XCTAssertThrowsError(try engine.rename(e.id, names: [n, "B"]))
    }
    XCTAssertEqual(engine.state, before)
  }
  func testNameWhitespaceMatchesOriginalReader() throws {
    let whitespace = "\u{0009}\u{000A}\u{000B}\u{000C}\u{000D}\u{0020}\u{00A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}"
    let e = try add(["\u{FEFF}Personal\u{FEFF}", "\u{0085}Work\u{0085}"])
    XCTAssertEqual(e.profiles.map(\.name), ["Personal", "\u{0085}Work\u{0085}"])
    for scalar in whitespace.unicodeScalars {
      let padding = String(scalar)
      XCTAssertThrowsError(try engine.addProfile(e.id, name: padding))
      try engine.rename(e.id, names: [padding + "Home" + padding, "Work"])
      XCTAssertEqual(try engine.entry(e.id).profiles[0].name, "Home")
    }
    try engine.addProfile(e.id, name: "\u{0085}")
    XCTAssertEqual(try engine.entry(e.id).profiles.last?.name, "\u{0085}")
  }
  func testRegistrationValidatesUntrimmedNameLength() throws {
    let before = engine.state
    let padding = " " + String(repeating: "x", count: 39) + " "
    XCTAssertThrowsError(try add([padding, "Work"]))
    XCTAssertEqual(engine.state, before)
    XCTAssertFalse(Files.exists(root + "/snapshots"))
  }
  func testDeleteBeforeActiveAndPersistentUndo() throws {
    let e = try add(["A", "B", "C"])
    _ = try engine.switchProfile(e.id, target: 2)
    try write("C edited")
    let expected = try engine.entry(e.id).profiles[0]
    let active = try Files.digest([data])
    try engine.deleteProfile(e.id, target: 0)
    XCTAssertEqual(try engine.entry(e.id).active, 1)
    XCTAssertEqual(try Files.digest([data]), active)
    try reopen()
    try engine.undoDelete(e.id)
    let restored = try engine.entry(e.id)
    XCTAssertEqual(restored.profiles.last, expected)
    _ = try engine.switchProfile(e.id, target: 2)
    XCTAssertEqual(try text(), "original")
  }
  func testDeleteAfterActivePreservesCurrent() throws {
    let e = try add(["A", "B", "C"])
    try engine.deleteProfile(e.id, target: 2)
    XCTAssertEqual(try engine.entry(e.id).active, 0)
    XCTAssertEqual(try text(), "original")
  }
  func testForbiddenDeletionNeverMutates() throws {
    let e = try add()
    let before = engine.state
    for index in [-1, 0, 3] { XCTAssertThrowsError(try engine.deleteProfile(e.id, target: index)) }
    XCTAssertThrowsError(
      try engine.deleteProfile(e.id, target: 1, expected: Profile(name: "stale")))
    XCTAssertEqual(engine.state, before)
    try engine.deleteProfile(e.id, target: 1)
    XCTAssertThrowsError(try engine.deleteProfile(e.id, target: 0))
  }
  func testFaultMatrixRestoresActualPreviousProfile() throws {
    for step in ["after-backup-0", "after-install-0", "before-commit"] {
      let e = try add(["A", "B", "C", "D"])
      _ = try engine.switchProfile(e.id, target: 3)
      try write("D edited")
      engine.fault = { if $0 == step { throw ProfileError("Injected") } }
      XCTAssertThrowsError(try engine.switchProfile(e.id, target: 0))
      XCTAssertEqual(try engine.entry(e.id).active, 3)
      XCTAssertEqual(try text(), "D edited")
      XCTAssertFalse(Files.exists(engine.journalFile))
      engine.fault = nil
      engine = nil
      try Files.remove(root)
      host = TestHost()
      engine = Engine(root: root, library: library, host: host)
      try engine.load()
    }
  }
  func testMultiLocationRollback() throws {
    let second = library + "/Caches/Fixture Editor"
    try write("cache original", second)
    let e = try add(extra: [second])
    engine.fault = { if $0 == "after-install-1" { throw ProfileError("Injected") } }
    XCTAssertThrowsError(try engine.switchProfile(e.id, target: 1))
    XCTAssertEqual(try text(), "original")
    XCTAssertEqual(try text(second), "cache original")
  }
  func journal(
    _ e: Entry, target: Int, previous: Int? = nil, phase: String = "prepared", existed: Bool = true,
    attempted: Bool = true
  ) throws -> Journal {
    var result = try engine.beginTransaction(e, target: target)
    XCTAssertEqual(result.items[0].existed, existed)
    if attempted {
      for k in result.items.indices {
        try engine.markInstallAttempt(k)
        result.items[k].installAttempted = true
      }
    }
    if phase == "committed" { try engine.commitTransaction() }
    result.previousActive = previous
    result.phase = phase
    return result
  }
  func testLegacyBinaryJournalRecovery() throws {
    let e = try add()
    let j = try journal(e, target: 1)
    try Files.copy(data, j.items[0].backup)
    try write("partial incoming")
    try Files.atomic(j, engine.journalFile)
    try reopen()
    XCTAssertEqual(try text(), "original")
    XCTAssertFalse(Files.exists(engine.journalFile))
  }
  func testCommittedJournalOnlyCleans() throws {
    let e = try add()
    let j = try journal(e, target: 1, previous: 0, phase: "committed")
    try Files.copy(data, j.items[0].backup)
    try write("committed")
    try Files.atomic(j, engine.journalFile)
    try engine.recover()
    XCTAssertEqual(try text(), "committed")
    XCTAssertFalse(Files.exists(j.items[0].backup))
  }
  func testRecoveryRefusesRunningApp() throws {
    let e = try add()
    let j = try journal(e, target: 1)
    try Files.copy(data, j.items[0].backup)
    try write("partial")
    try Files.atomic(j, engine.journalFile)
    host.isRunning = true
    XCTAssertThrowsError(try engine.recover())
    XCTAssertEqual(try text(), "partial")
    XCTAssertTrue(Files.exists(engine.journalFile))
  }
  func testTamperedJournalCannotRedirect() throws {
    let e = try add()
    var j = try journal(e, target: 1)
    let victim = base + "/victim"
    try write("sentinel", victim)
    j.items[0].live = victim
    try Files.atomic(j, engine.journalFile)
    XCTAssertThrowsError(try engine.recover())
    XCTAssertEqual(try text(victim), "sentinel")
    XCTAssertEqual(try text(), "original")
  }
  func testTamperedJournalCannotSwapPairedTransactionPaths() throws {
    let e = try add()
    var j = try journal(e, target: 1, previous: 0, phase: "committed")
    let parent = (data as NSString).deletingLastPathComponent
    let other = UUID().uuidString.lowercased()
    j.items[0].stage = parent + "/.profiles-stage-\(other)-0"
    j.items[0].backup = parent + "/.profiles-backup-\(other)-0"
    try write("unrelated sentinel", j.items[0].backup)
    try Files.atomic(j, engine.journalFile)
    XCTAssertThrowsError(try engine.recover())
    XCTAssertTrue(Files.exists(j.items[0].backup + "/settings"))
    XCTAssertEqual(try text(), "original")
  }
  func testPendingAuthorityBlocksDeleteAndUndoWithoutJournal() throws {
    let e = try add()
    try engine.deleteProfile(e.id, target: 1)
    try engine.addProfile(e.id, name: "Replacement")
    let current = try engine.entry(e.id)
    _ = try engine.beginTransaction(current, target: 1)
    XCTAssertFalse(Files.exists(engine.journalFile))
    host.isRunning = true
    XCTAssertThrowsError(try engine.deleteProfile(e.id, target: 1))
    XCTAssertEqual(try engine.entry(e.id), current)
    XCTAssertThrowsError(try engine.undoDelete(e.id))
    XCTAssertEqual(try engine.entry(e.id), current)
    host.isRunning = false
    try engine.recover()
    XCTAssertNil(engine.state.pendingTransaction)
    XCTAssertEqual(try text(), "original")
  }
  func testInvalidNonBinaryJournalRefused() throws {
    let e = try add(["A", "B", "C"])
    try Files.atomic(try journal(e, target: 2), engine.journalFile)
    XCTAssertThrowsError(try engine.recover())
    XCTAssertTrue(Files.exists(engine.journalFile))
  }
  func testQuitCancellationLeavesDataUntouched() throws {
    let e = try add()
    host.refuses = true
    host.isRunning = true
    XCTAssertThrowsError(try engine.switchProfile(e.id, target: 1))
    XCTAssertEqual(try text(), "original")
    XCTAssertFalse(Files.exists(engine.journalFile))
  }
  func testBackgroundRestartRetainsJournalWithoutReplacement() throws {
    let e = try add()
    engine.fault = { step in if step == "after-staging" { self.host.isRunning = true } }
    XCTAssertThrowsError(try engine.switchProfile(e.id, target: 1))
    XCTAssertEqual(try text(), "original")
    XCTAssertTrue(Files.exists(engine.journalFile))
    host.isRunning = false
    try engine.recover()
    XCTAssertFalse(Files.exists(engine.journalFile))
  }
  func testLaunchFailureReportsCommittedSwitch() throws {
    let e = try add()
    host.launchFails = true
    let result = try engine.switchProfile(e.id, target: 1)
    XCTAssertFalse(result.launched)
    XCTAssertEqual(try engine.entry(e.id).active, 1)
    XCTAssertFalse(Files.exists(data))
  }
  func testUnsafePathMatrix() throws {
    for path in [
      library, library + "/Application Support", library + "/Caches", library + "/Containers/App",
      library + "/Preferences/app.plist", root, root + "/nested",
      library + "/Application Support/Google", library + "/Application Support/google",
      base + "/outside",
    ] { XCTAssertThrowsError(try engine.validatePath(path), path) }
    XCTAssertNoThrow(try engine.validatePath(library + "/Application Support/Google/Chrome"))
  }
  func testDuplicateNestedAndCrossAppPaths() throws {
    XCTAssertThrowsError(try add(extra: [data]))
    XCTAssertThrowsError(try add(extra: [data + "/nested"]))
    _ = try add()
    XCTAssertThrowsError(
      try engine.add(
        Entry(
          name: "Other", appPath: base + "/Other.app", bundleId: "local.other", paths: [data],
          names: ["A"])))
  }
  func testSymlinkLeafAncestorAndContentsRejected() throws {
    let victim = base + "/victim"
    try write("sentinel", victim)
    let link = library + "/Application Support/Link"
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: victim)
    XCTAssertThrowsError(try engine.validatePath(link))
    XCTAssertThrowsError(try engine.validatePath(link + "/nested"))
    try FileManager.default.createSymbolicLink(atPath: data + "/link", withDestinationPath: victim)
    XCTAssertThrowsError(try add())
    XCTAssertEqual(try text(victim), "sentinel")
  }
  func testSpecialFileRejected() throws {
    XCTAssertEqual(mkfifo(data + "/socket-like", 0o600), 0)
    XCTAssertThrowsError(try add())
  }
  func testCredentialNamesRejected() throws {
    for n in [".env", ".env.local", ".ssh", ".gnupg"] {
      let p = data + "/" + n
      try Data("fixture".utf8).write(to: URL(fileURLWithPath: p))
      XCTAssertThrowsError(try add())
      try Files.remove(p)
    }
  }
  func testWriterLockRejectsSecondWriter() throws {
    let other = Engine(root: root, library: library, host: host)
    XCTAssertThrowsError(try other.load())
  }
  func testExclusiveOperationRejectsNestedMutation() throws {
    let e = try add()
    host.onStop = { XCTAssertThrowsError(try self.engine.addProfile(e.id, name: "Nested")) }
    _ = try engine.switchProfile(e.id, target: 1)
    XCTAssertEqual(try engine.entry(e.id).profiles.count, 2)
  }
  func testPrivateSnapshotPermissions() throws {
    let e = try add()
    let s = try Files.info(root + "/snapshots/" + e.id + "/" + e.profiles[0].snapshot!)
    XCTAssertEqual(s.st_mode & 0o777, 0o700)
    XCTAssertEqual(try Files.info(engine.stateFile).st_mode & 0o777, 0o600)
  }
  func testLegacyImportRetryAndRecoveryCompatibility() throws {
    let e = try add()
    try engine.addProfile(e.id, name: "Third")
    let before = try Files.digest([engine.stateFile, root + "/snapshots"])
    let native = root + "/native-v1"
    let migrated = Engine(root: native, library: library, host: host, protectedRoot: root)
    try migrated.load()
    migrated.fault = { if $0 == "import-verified" { throw ProfileError("Injected") } }
    XCTAssertThrowsError(try migrated.importLegacy(root))
    XCTAssertFalse(Files.exists(migrated.stateFile))
    XCTAssertEqual(try Files.digest([engine.stateFile, root + "/snapshots"]), before)
    migrated.fault = nil
    try migrated.importLegacy(root)
    XCTAssertEqual(migrated.state, engine.state)
    try migrated.rename(e.id, names: ["Changed", "Work", "Third"])
    try migrated.importLegacy(root)
    XCTAssertEqual(try migrated.entry(e.id).profiles[0].name, "Changed")
    XCTAssertEqual(try Files.digest([engine.stateFile, root + "/snapshots"]), before)
    let recovery = base + "/recovery"
    try migrated.exportRecovery(recovery)
    let restored = try Files.read(Database.self, recovery + "/state.json")
    XCTAssertEqual(restored, migrated.state)
  }
  func testSourceChangingDuringValidationCannotActivate() throws {
    _ = try add()
    let migrated = Engine(
      root: root + "/native-v1", library: library, host: host, protectedRoot: root)
    try migrated.load()
    host.onRunning = {
      self.host.onRunning = nil
      var changed = self.engine.state
      changed.version = 2
      changed.apps[0].profiles.append(Profile(name: "Arrived during import"))
      try Files.atomic(changed, self.engine.stateFile)
    }
    XCTAssertThrowsError(try migrated.importLegacy(root))
    XCTAssertFalse(Files.exists(migrated.stateFile))
    XCTAssertEqual(try Files.read(Database.self, engine.stateFile).apps[0].profiles.count, 3)
  }
  func testForegroundRequiresExactIdentity() throws {
    let e = try add()
    XCTAssertTrue(Engine.matches(e, bundleId: e.bundleId, path: e.appPath))
    XCTAssertFalse(Engine.matches(e, bundleId: e.bundleId, path: "/Other.app"))
    XCTAssertFalse(Engine.matches(e, bundleId: "other", path: e.appPath))
  }
  func testNullFieldsAndTimestampWireFormat() throws {
    let e = try add()
    let json =
      try JSONSerialization.jsonObject(
        with: Data(contentsOf: URL(fileURLWithPath: engine.stateFile))) as! [String: Any]
    let app = (json["apps"] as! [[String: Any]])[0]
    let profiles = app["profiles"] as! [[String: Any]]
    XCTAssertTrue(app["lastSwitched"] is NSNull)
    XCTAssertTrue(profiles[1]["snapshot"] is NSNull)
    XCTAssertTrue(profiles[1]["savedAt"] is NSNull)
    XCTAssertTrue(e.profiles[0].savedAt!.contains("."))
  }
  func testNormalizationDoesNotRewriteExistingStoredPaths() throws {
    XCTAssertEqual(Files.normalize(data), data)
    XCTAssertEqual(Files.normalize(data + "/../Fixture Editor"), data)
    XCTAssertEqual(engine.library, library)
    XCTAssertEqual(try Files.canonical(library), library)
  }
  func testSnapshotAncestorSymlinkRejected() throws {
    let e = try add()
    _ = try engine.switchProfile(e.id, target: 1)
    let dir = root + "/snapshots/" + e.id
    let retained = base + "/retained-snapshots"
    try FileManager.default.moveItem(atPath: dir, toPath: retained)
    try FileManager.default.createSymbolicLink(atPath: dir, withDestinationPath: retained)
    XCTAssertThrowsError(try engine.switchProfile(e.id, target: 0))
    XCTAssertFalse(Files.exists(data))
  }
  func testMalformedLegacyManifestCannotActivate() throws {
    let e = try add()
    let native = root + "/native-v1"
    let manifest = root + "/snapshots/" + e.id + "/" + e.profiles[0].snapshot! + "/manifest.json"
    try Files.atomic(Manifest(paths: [], present: []), manifest)
    let before = try Files.digest([engine.stateFile, root + "/snapshots"])
    let migrated = Engine(root: native, library: library, host: host, protectedRoot: root)
    try migrated.load()
    XCTAssertThrowsError(try migrated.importLegacy(root))
    XCTAssertFalse(Files.exists(migrated.stateFile))
    XCTAssertEqual(try Files.digest([engine.stateFile, root + "/snapshots"]), before)
  }
  func testBambuAdapterMatchesSelectedData() throws {
    let base = library + "/Application Support/BambuStudio"
    try Files.dir(base + "/user")
    try Data("fixture".utf8).write(to: URL(fileURLWithPath: base + "/BambuStudio.conf"))
    try FileManager.default.createSymbolicLink(
      atPath: base + "/plugins", withDestinationPath: self.base)
    let adapter = try CompatibilityAdapter.bambu(engine)
    XCTAssertEqual(adapter.paths, [base + "/BambuStudio.conf", base + "/user"])
    XCTAssertEqual(adapter.note, "Bambu plugins, logs and caches remain shared.")
  }
  func testBambuAdapterRefusesUnsafeSelectedLocation() throws {
    let base = library + "/Application Support/BambuStudio"
    try Files.dir(base)
    try FileManager.default.createSymbolicLink(
      atPath: base + "/user", withDestinationPath: self.base)
    XCTAssertThrowsError(try CompatibilityAdapter.bambu(engine))
  }
  func testMissingNestedParentCanSwitchFresh() throws {
    let missing = library + "/Application Support/Missing Parent/nested/settings"
    let e = try engine.add(
      Entry(
        name: "Missing Fixture", appPath: base + "/Missing.app", bundleId: "local.fixture.missing",
        paths: [missing], names: ["A", "B"]))
    let result = try engine.switchProfile(e.id, target: 1)
    XCTAssertTrue(result.launched)
    XCTAssertFalse(Files.exists(missing))
    XCTAssertFalse(Files.exists(engine.journalFile))
  }
  func testPermissionFailureCannotMasqueradeAsMissing() throws {
    let denied = library + "/Application Support/Denied"
    try Files.dir(denied)
    try Data("sentinel".utf8).write(to: URL(fileURLWithPath: denied + "/settings"))
    XCTAssertEqual(chmod(denied, 0), 0)
    defer { chmod(denied, 0o700) }
    XCTAssertThrowsError(try Files.present(denied + "/settings"))
    var stopped = false
    host.onStop = { stopped = true }
    XCTAssertThrowsError(
      try engine.add(
        Entry(
          name: "Denied", appPath: base + "/Denied.app", bundleId: "local.fixture.denied",
          paths: [denied + "/settings"], names: ["A", "B"])))
    XCTAssertFalse(stopped)
    XCTAssertTrue(engine.state.apps.isEmpty)
  }
}
