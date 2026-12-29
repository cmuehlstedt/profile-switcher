import CryptoKit
import Darwin
import Foundation

// Preserve String.trim() from the original store, including its Unicode edges.
private let profileNameWhitespace = CharacterSet(charactersIn:
  "\u{0009}\u{000A}\u{000B}\u{000C}\u{000D}\u{0020}\u{00A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}")
private func trimmedProfileName(_ name: String) -> String {
  name.trimmingCharacters(in: profileNameWhitespace)
}

public struct Profile: Codable, Equatable {
  public var name: String
  public var snapshot: String?
  public var savedAt: String?
  public init(name: String, snapshot: String? = nil, savedAt: String? = nil) {
    self.name = name
    self.snapshot = snapshot
    self.savedAt = savedAt
  }
  enum CodingKeys: String, CodingKey { case name, snapshot, savedAt }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(name, forKey: .name)
    try c.encode(snapshot, forKey: .snapshot)
    try c.encode(savedAt, forKey: .savedAt)
  }
}
public struct Entry: Codable, Equatable, Identifiable {
  public var id: String
  public var name: String
  public var appPath: String
  public var bundleId: String
  public var paths: [String]
  public var profiles: [Profile]
  public var active: Int
  public var lastSwitched: String?
  public var compatibilityNote: String?
  public var deletedProfiles: [Profile]?
  public init(
    name: String, appPath: String, bundleId: String, paths: [String], names: [String],
    compatibilityNote: String? = nil
  ) {
    id = UUID().uuidString.lowercased()
    self.name = name
    self.appPath = appPath
    self.bundleId = bundleId
    self.paths = paths
    profiles = names.map { Profile(name: $0) }
    active = 0
    self.compatibilityNote = compatibilityNote
  }
  enum CodingKeys: String, CodingKey {
    case id, name, appPath, bundleId, paths, profiles, active, lastSwitched, compatibilityNote,
      deletedProfiles
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encode(name, forKey: .name)
    try c.encode(appPath, forKey: .appPath)
    try c.encode(bundleId, forKey: .bundleId)
    try c.encode(paths, forKey: .paths)
    try c.encode(profiles, forKey: .profiles)
    try c.encode(active, forKey: .active)
    try c.encode(lastSwitched, forKey: .lastSwitched)
    try c.encodeIfPresent(compatibilityNote, forKey: .compatibilityNote)
    try c.encodeIfPresent(deletedProfiles, forKey: .deletedProfiles)
  }
}
public struct Database: Codable, Equatable {
  public var version = 1
  public var apps: [Entry] = []
  public var pendingTransaction: PendingTransaction?
  public init() {}
}
public struct Item: Codable, Equatable {
  public var live: String
  public var stage: String
  public var backup: String
  public var existed: Bool
  public var installAttempted: Bool
}
public struct Journal: Codable, Equatable {
  public var entryId: String
  public var target: Int
  public var previousActive: Int?
  public var items: [Item]
  public var phase: String
}
public struct PendingTransaction: Codable, Equatable {
  public var id: String
  public var journal: Journal
}
public struct Manifest: Codable {
  public var paths: [String]
  public var present: [Bool]
}
public struct SwitchResult {
  public let launched: Bool
  public let message: String
}
public protocol Host: AnyObject {
  func running(_ entry: Entry) throws -> Bool
  func stop(_ entry: Entry) throws
  func launch(_ entry: Entry) throws
}
public struct ProfileError: LocalizedError {
  public let errorDescription: String?
  public init(_ text: String) { errorDescription = text }
}
public enum Files {
  public static let fm = FileManager.default
  public static func timestamp() -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.string(from: Date())
  }
  public static func normalize(_ p: String) -> String {
    var parts: [String] = []
    for part in p.split(separator: "/") {
      if part == "." { continue }
      if part == ".." {
        if !parts.isEmpty { parts.removeLast() }
      } else {
        parts.append(String(part))
      }
    }
    return "/" + parts.joined(separator: "/")
  }
  public static func noLinks(_ p: String) throws {
    var cursor = ""
    for component in p.split(separator: "/") {
      cursor += "/" + component
      if try present(cursor), try info(cursor).st_mode & S_IFMT == S_IFLNK {
        throw ProfileError("Symbolic-link storage paths are not supported.")
      }
    }
  }
  public static func canonical(_ p: String) throws -> String {
    guard let resolved = realpath(p, nil) else {
      throw ProfileError("A required path cannot be resolved.")
    }
    defer { free(resolved) }
    return String(cString: resolved)
  }
  public static func exists(_ p: String) -> Bool { (try? present(p)) ?? false }
  public static func present(_ p: String) throws -> Bool {
    guard !p.contains("\0") else { throw ProfileError("Invalid file path.") }
    var s = stat()
    if lstat(p, &s) == 0 { return true }
    guard errno == ENOENT else {
      throw ProfileError("Cannot inspect a data location. No replacement was authorized.")
    }
    return false
  }
  public static func info(_ p: String) throws -> stat {
    var s = stat()
    guard lstat(p, &s) == 0 else { throw ProfileError("A required file is unavailable.") }
    return s
  }
  public static func dir(_ p: String) throws {
    var cursor = ""
    for component in p.split(separator: "/") {
      cursor += "/" + component
      if try present(cursor), try info(cursor).st_mode & S_IFMT == S_IFLNK {
        throw ProfileError("Storage directories must not contain symbolic links.")
      }
    }
    try fm.createDirectory(
      atPath: p, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard chmod(p, 0o700) == 0 else { throw ProfileError("Cannot protect the storage directory.") }
  }
  public static func remove(_ p: String) throws {
    if try present(p) { try fm.removeItem(atPath: p) }
  }
  public static func atomic<T: Encodable>(_ value: T, _ p: String) throws {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    try atomicData(enc.encode(value), p)
  }
  public static func atomicData(_ data: Data, _ p: String) throws {
    try noLinks(p)
    let temp = p + "." + UUID().uuidString.lowercased() + ".tmp"
    let fd = open(temp, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw ProfileError("Cannot create the atomic save.") }
    var installed = false
    defer {
      close(fd)
      if !installed { unlink(temp) }
    }
    try data.withUnsafeBytes { bytes in
      var offset = 0
      while offset < bytes.count {
        let n = write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
        if n < 0 && errno == EINTR { continue }
        guard n > 0 else { throw ProfileError("Cannot write the atomic save.") }
        offset += n
      }
    }
    guard fsync(fd) == 0, rename(temp, p) == 0 else {
      throw ProfileError("Cannot commit the atomic save.")
    }
    installed = true
    try syncDir((p as NSString).deletingLastPathComponent)
  }
  public static func syncDir(_ p: String) throws {
    let fd = open(p, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard fd >= 0 else { throw ProfileError("Cannot open a data directory.") }
    defer { close(fd) }
    guard fsync(fd) == 0 else { throw ProfileError("Cannot synchronize a data directory.") }
  }
  public static func read<T: Decodable>(_ type: T.Type, _ p: String) throws -> T {
    try noLinks(p)
    let fd = open(p, O_RDONLY | O_NOFOLLOW)
    guard fd >= 0 else { throw ProfileError("Cannot read the saved profile.") }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    let data = try handle.readToEnd() ?? Data()
    return try JSONDecoder().decode(type, from: data)
  }
  public static func inspect(_ p: String) throws {
    try noLinks(p)
    guard try present(p) else { return }
    let s = try info(p)
    let kind = s.st_mode & S_IFMT
    guard kind == S_IFREG || kind == S_IFDIR else {
      throw ProfileError("Symbolic links, sockets and special files are not supported.")
    }
    let n = (p as NSString).lastPathComponent.lowercased()
    guard n != ".env", !n.hasPrefix(".env."), n != ".ssh", n != ".gnupg" else {
      throw ProfileError("Secret configuration files cannot be included.")
    }
    if kind == S_IFDIR {
      for name in try fm.contentsOfDirectory(atPath: p) { try inspect(p + "/" + name) }
    }
  }
  public static func copy(_ from: String, _ to: String) throws {
    try inspect(from)
    guard try !present(to) else { throw ProfileError("A staging location already exists.") }
    try fm.copyItem(atPath: from, toPath: to)
    try inspect(to)
    try syncTree(to)
  }
  static func syncTree(_ p: String) throws {
    let s = try info(p)
    if s.st_mode & S_IFMT == S_IFDIR {
      for n in try fm.contentsOfDirectory(atPath: p) { try syncTree(p + "/" + n) }
      try syncDir(p)
    } else {
      let fd = open(p, O_RDONLY | O_NOFOLLOW)
      guard fd >= 0 else { throw ProfileError("Cannot verify copied data.") }
      defer { close(fd) }
      guard fsync(fd) == 0 else { throw ProfileError("Cannot synchronize copied data.") }
    }
  }
  public static func digest(_ paths: [String]) throws -> String {
    var hash = SHA256()
    func add(_ p: String, _ relative: String) throws {
      hash.update(data: try JSONEncoder().encode(relative))
      guard try present(p) else {
        hash.update(data: Data("missing".utf8))
        return
      }
      try inspect(p)
      let s = try info(p)
      if s.st_mode & S_IFMT == S_IFDIR {
        hash.update(data: Data("directory".utf8))
        for n in try fm.contentsOfDirectory(atPath: p).sorted() {
          try add(p + "/" + n, relative + "/" + n)
        }
      } else {
        hash.update(data: Data("file:\(s.st_size):".utf8))
        let h = try FileHandle(forReadingFrom: URL(fileURLWithPath: p))
        defer { try? h.close() }
        while let d = try h.read(upToCount: 1024 * 1024), !d.isEmpty { hash.update(data: d) }
      }
    }
    for (i, p) in paths.enumerated() { try add(p, String(i)) }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }
}
public final class WriterLock {
  private let fd: Int32
  public init(_ root: String) throws {
    try Files.dir(root)
    let p = root + "/writer.lock"
    fd = open(p, O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw ProfileError("Cannot open the writer lock.") }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
      close(fd)
      throw ProfileError("Another native writer is using this store.")
    }
  }
  deinit {
    flock(fd, LOCK_UN)
    close(fd)
  }
}
// A single operation owns the mutation lock; UI consumers publish value snapshots only.
public final class Engine: @unchecked Sendable {
  public let root: String
  public let library: String
  public let host: Host
  public let protectedRoot: String
  public private(set) var state = Database()
  public private(set) var recoveryMessage = ""
  public private(set) var busy = false
  public var fault: ((String) throws -> Void)?
  private let gate = NSLock()
  private var writer: WriterLock?
  public var stateFile: String { root + "/state.json" }
  public var journalFile: String { root + "/transaction.json" }
  public init(root: String, library: String, host: Host, protectedRoot: String? = nil) {
    self.root = Files.normalize(root)
    self.library = Files.normalize(library)
    self.host = host
    self.protectedRoot = protectedRoot ?? root
  }
  public func load() throws {
    try Files.dir(root)
    writer = try WriterLock(root)
    if try Files.present(stateFile) { state = try Files.read(Database.self, stateFile) }
    try validateDatabase()
    try recover()
  }
  public func entry(_ id: String) throws -> Entry {
    guard let e = state.apps.first(where: { $0.id == id }) else {
      throw ProfileError("Application not found.")
    }
    return e
  }
  func index(_ id: String) throws -> Int {
    guard let i = state.apps.firstIndex(where: { $0.id == id }) else {
      throw ProfileError("Application not found.")
    }
    return i
  }
  public static func matches(_ e: Entry, bundleId: String, path: String) -> Bool {
    e.bundleId == bundleId && e.appPath == path
  }
  func validToken(_ s: String) -> Bool {
    UUID(uuidString: s) != nil && !s.contains("/") && s.count == 36
  }
  public func validateDatabase() throws {
    guard [1, 2].contains(state.version), Set(state.apps.map { $0.id }).count == state.apps.count
    else { throw ProfileError("Unsupported profile database.") }
    for e in state.apps {
      guard validToken(e.id), !e.profiles.isEmpty, e.profiles.indices.contains(e.active),
        e.profiles.allSatisfy({
          validName($0.name) && ($0.snapshot == nil || validToken($0.snapshot!))
        })
      else { throw ProfileError("Invalid profile database.") }
    }
  }
  func validName(_ n: String) -> Bool {
    !trimmedProfileName(n).isEmpty && n.utf16.count <= 40
  }
  func within(_ p: String, _ r: String) -> Bool { p.lowercased().hasPrefix(r.lowercased() + "/") }
  @discardableResult public func validatePath(_ input: String) throws -> String {
    guard input.hasPrefix("/"), !input.contains("\0") else {
      throw ProfileError("Choose an absolute app-specific data location.")
    }
    let p = Files.normalize(input)
    guard p.hasPrefix(library + "/") else {
      throw ProfileError(
        "Choose an app-specific location inside Library/Application Support or Caches.")
    }
    let rel = String(p.dropFirst(library.count + 1)).split(
      separator: "/", omittingEmptySubsequences: false
    ).map(String.init)
    guard rel.count >= 2, ["Application Support", "Caches"].contains(rel[0]),
      rel.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") })
    else {
      throw ProfileError("Shared roots, preferences and sandbox containers are not supported.")
    }
    if rel.count == 2
      && ["google", "microsoft", "adobe", "apple", "mozilla", "bravesoftware"].contains(
        rel[1].lowercased())
    {
      throw ProfileError("Choose the specific application inside this shared vendor folder.")
    }
    for own in [root, protectedRoot] {
      guard p.lowercased() != own.lowercased(), !within(p, own), !within(own, p) else {
        throw ProfileError("Profile Switcher cannot manage its own storage.")
      }
    }
    guard try Files.canonical(library) == library else {
      throw ProfileError("The Library folder must not be a symbolic link.")
    }
    var cursor = library
    for part in rel {
      cursor += "/" + part
      if try Files.present(cursor), try Files.info(cursor).st_mode & S_IFMT == S_IFLNK {
        throw ProfileError("Symbolic-link data locations are not supported.")
      }
    }
    try Files.inspect(p)
    return p
  }
  public func validateEntry(_ e: Entry) throws {
    guard !e.paths.isEmpty, e.paths.count <= 20 else {
      throw ProfileError("Choose between 1 and 20 data locations.")
    }
    for (i, p) in e.paths.enumerated() {
      guard try validatePath(p) == p else { throw ProfileError("A data path is not canonical.") }
      for (k, q) in e.paths.enumerated() where i != k {
        guard p.lowercased() != q.lowercased(), !within(p, q), !within(q, p) else {
          throw ProfileError("Choose separate data locations.")
        }
      }
      for other in state.apps where other.id != e.id {
        guard
          !other.paths.contains(where: {
            $0.lowercased() == p.lowercased() || within($0, p) || within(p, $0)
          })
        else { throw ProfileError("That location overlaps another application's data.") }
      }
    }
  }
  func exclusive<T>(_ work: () throws -> T) throws -> T {
    guard gate.try() else { throw ProfileError("Another operation is in progress.") }
    busy = true
    defer {
      busy = false
      gate.unlock()
    }
    return try work()
  }
  func persist() throws { try Files.atomic(state, stateFile) }
  func beginTransaction(_ entry: Entry, target: Int) throws -> Journal {
    guard state.pendingTransaction == nil, try !Files.present(journalFile) else {
      throw ProfileError("Finish recovery before switching.")
    }
    let token = UUID().uuidString.lowercased()
    let items = try entry.paths.enumerated().map { k, live in
      let parent = (live as NSString).deletingLastPathComponent
      let stage = parent + "/.profiles-stage-\(token)-\(k)"
      let backup = parent + "/.profiles-backup-\(token)-\(k)"
      guard try !Files.present(stage), try !Files.present(backup) else {
        throw ProfileError("Transaction locations already exist. No data changed.")
      }
      return Item(
        live: live, stage: stage, backup: backup, existed: try Files.present(live),
        installAttempted: false)
    }
    let journal = Journal(
      entryId: entry.id, target: target, previousActive: entry.active, items: items,
      phase: "prepared")
    try change { state.pendingTransaction = PendingTransaction(id: token, journal: journal) }
    return journal
  }
  func markInstallAttempt(_ index: Int) throws {
    guard let pending = state.pendingTransaction, pending.journal.items.indices.contains(index),
      pending.journal.phase == "prepared"
    else { throw ProfileError("No authorized installation is pending.") }
    try change { state.pendingTransaction!.journal.items[index].installAttempted = true }
  }
  func commitTransaction() throws {
    guard let pending = state.pendingTransaction, pending.journal.phase == "prepared" else {
      throw ProfileError("No authorized transaction is pending.")
    }
    let index = try index(pending.journal.entryId)
    try change {
      state.apps[index].active = pending.journal.target
      state.apps[index].lastSwitched = Files.timestamp()
      state.pendingTransaction!.journal.phase = "committed"
    }
  }
  func change(_ work: () throws -> Void) throws {
    let before = state
    do {
      try work()
      try persist()
    } catch {
      state = before
      throw error
    }
  }
  @discardableResult public func snapshot(_ e: Entry) throws -> Profile {
    guard validToken(e.id) else { throw ProfileError("Invalid application identifier.") }
    let id = UUID().uuidString.lowercased()
    let dir = root + "/snapshots/" + e.id + "/" + id
    try Files.dir(dir)
    var present: [Bool] = []
    for (i, p) in e.paths.enumerated() {
      try Files.inspect(p)
      present.append(try Files.present(p))
      if present[i] { try Files.copy(p, dir + "/" + String(i)) }
    }
    try Files.atomic(Manifest(paths: e.paths, present: present), dir + "/manifest.json")
    return Profile(name: "", snapshot: id, savedAt: Files.timestamp())
  }
  @discardableResult public func add(_ input: Entry) throws -> Entry {
    try exclusive {
      try recover()
      guard
        !state.apps.contains(where: { $0.appPath == input.appPath || $0.bundleId == input.bundleId }
        )
      else { throw ProfileError("This application is already added.") }
      guard !input.profiles.isEmpty, input.profiles.allSatisfy({ validName($0.name) }) else {
        throw ProfileError("Give each profile a name, up to 40 characters.")
      }
      var e = input
      for i in e.profiles.indices { e.profiles[i].name = trimmedProfileName(e.profiles[i].name) }
      try validateEntry(e)
      try host.stop(e)
      guard try !host.running(e) else {
        throw ProfileError("The application is still running. Nothing was changed.")
      }
      let captured = try snapshot(e)
      e.profiles[0].snapshot = captured.snapshot
      e.profiles[0].savedAt = captured.savedAt
      try change {
        state.apps.append(e)
        if e.profiles.count != 2 { state.version = 2 }
      }
      return e
    }
  }
  public func rename(_ id: String, names: [String]) throws {
    try exclusive {
      try recover()
      let i = try index(id)
      guard names.count == state.apps[i].profiles.count, names.allSatisfy(validName) else {
        throw ProfileError("Give each profile a name, up to 40 characters.")
      }
      try change {
        for k in names.indices {
          state.apps[i].profiles[k].name = trimmedProfileName(names[k])
        }
      }
    }
  }
  public func addProfile(_ id: String, name: String) throws {
    try exclusive {
      try recover()
      let i = try index(id)
      guard validName(name) else {
        throw ProfileError("Give the profile a name, up to 40 characters.")
      }
      try change {
        state.apps[i].profiles.append(
          Profile(name: trimmedProfileName(name)))
        state.version = 2
      }
    }
  }
  public func deleteProfile(_ id: String, target: Int, expected: Profile? = nil) throws {
    try exclusive {
      guard state.pendingTransaction == nil, try !Files.present(journalFile) else {
        throw ProfileError("Finish recovery before deleting profiles.")
      }
      let i = try index(id)
      let e = state.apps[i]
      guard e.profiles.indices.contains(target), e.profiles.count > 1, target != e.active else {
        throw ProfileError("Switch to another profile before deleting this profile.")
      }
      if let expected, expected != e.profiles[target] {
        throw ProfileError("This profile changed. Refresh and try again.")
      }
      try change {
        let removed = state.apps[i].profiles.remove(at: target)
        if state.apps[i].deletedProfiles == nil { state.apps[i].deletedProfiles = [] }
        state.apps[i].deletedProfiles!.append(removed)
        if e.active > target { state.apps[i].active -= 1 }
        state.version = 2
      }
    }
  }
  public func undoDelete(_ id: String) throws {
    try exclusive {
      guard state.pendingTransaction == nil, try !Files.present(journalFile) else {
        throw ProfileError("Finish recovery before restoring profiles.")
      }
      let i = try index(id)
      guard !(state.apps[i].deletedProfiles ?? []).isEmpty else {
        throw ProfileError("No deleted profile to restore.")
      }
      try change { state.apps[i].profiles.append(state.apps[i].deletedProfiles!.removeLast()) }
    }
  }
  public func recover() throws {
    let hasJournal = try Files.present(journalFile)
    guard let pending = state.pendingTransaction else {
      guard !hasJournal else {
        throw ProfileError(
          "Recovery has no durable transaction authority. Existing files are retained.")
      }
      return
    }
    let authorized = pending.journal
    let i = try index(authorized.entryId)
    let entry = state.apps[i]
    guard validToken(pending.id), ["prepared", "committed"].contains(authorized.phase),
      entry.profiles.indices.contains(authorized.target), let previous = authorized.previousActive,
      entry.profiles.indices.contains(previous), previous != authorized.target,
      authorized.items.count == entry.paths.count
    else { throw ProfileError("Invalid transaction authority. No files changed.") }
    guard try !host.running(entry) else {
      throw ProfileError("The affected app is running. Quit it before recovery.")
    }
    try validateEntry(entry)
    for (k, item) in authorized.items.enumerated() {
      let parent = (entry.paths[k] as NSString).deletingLastPathComponent
      guard item.live == entry.paths[k],
        item.stage == parent + "/.profiles-stage-\(pending.id)-\(k)",
        item.backup == parent + "/.profiles-backup-\(pending.id)-\(k)"
      else { throw ProfileError("Invalid authorized locations. No files changed.") }
      try Files.inspect(item.stage)
      try Files.inspect(item.backup)
    }
    if hasJournal {
      let journal = try Files.read(Journal.self, journalFile)
      let journalPrevious =
        journal.previousActive ?? (entry.profiles.count == 2 ? (journal.target == 0 ? 1 : 0) : (-1))
      guard journal.entryId == authorized.entryId, journal.target == authorized.target,
        journalPrevious == previous,
        journal.items.count == authorized.items.count,
        journal.phase == authorized.phase
          || (authorized.phase == "committed" && journal.phase == "prepared")
      else {
        throw ProfileError("Journal does not match the authorized transaction. No files changed.")
      }
      for (item, owned) in zip(journal.items, authorized.items) {
        guard item.live == owned.live, item.stage == owned.stage, item.backup == owned.backup,
          item.existed == owned.existed, !item.installAttempted || owned.installAttempted
        else {
          throw ProfileError(
            "Journal locations do not match transaction authority. No files changed.")
        }
      }
    }
    if authorized.phase != "committed" {
      for item in authorized.items.reversed() {
        guard try !host.running(entry) else {
          throw ProfileError("The app restarted. Recovery is paused.")
        }
        if try Files.present(item.backup) {
          try Files.remove(item.live)
          guard Darwin.rename(item.backup, item.live) == 0 else {
            throw ProfileError("Cannot restore the previous data.")
          }
        } else if !item.existed && item.installAttempted {
          try Files.remove(item.live)
        }
      }
      if state.apps[i].active == authorized.target {
        try change { state.apps[i].active = previous }
      }
      recoveryMessage = "Recovered the previous profile after an interrupted switch."
    }
    for item in authorized.items {
      try Files.remove(item.stage)
      try Files.remove(item.backup)
      let parent = (item.live as NSString).deletingLastPathComponent
      if try Files.present(parent) { try Files.syncDir(parent) }
    }
    if hasJournal {
      try Files.remove(journalFile)
      try Files.syncDir(root)
    }
    try change { state.pendingTransaction = nil }
  }
  public func switchProfile(_ id: String, target: Int) throws -> SwitchResult {
    try exclusive {
      try recover()
      let i = try index(id)
      var e = state.apps[i]
      guard e.profiles.indices.contains(target) else { throw ProfileError("Invalid profile.") }
      guard target != e.active else {
        return SwitchResult(launched: false, message: "This profile is already active.")
      }
      try validateEntry(e)
      try host.stop(e)
      guard try !host.running(e) else {
        throw ProfileError("The application is still running. Nothing was switched.")
      }
      let captured = try snapshot(e)
      state.apps[i].profiles[e.active].snapshot = captured.snapshot
      state.apps[i].profiles[e.active].savedAt = captured.savedAt
      try persist()
      e = state.apps[i]
      var present = e.paths.map { _ in false }
      var dir = ""
      if let snapshot = e.profiles[target].snapshot {
        guard validToken(snapshot) else { throw ProfileError("Invalid saved profile identifier.") }
        dir = root + "/snapshots/" + e.id + "/" + snapshot
        let m = try Files.read(Manifest.self, dir + "/manifest.json")
        guard m.paths == e.paths, m.present.count == e.paths.count else {
          throw ProfileError("Saved profile locations do not match.")
        }
        present = m.present
      }
      var j = try beginTransaction(e, target: target)
      do {
        try fault?("after-authority")
        for (k, x) in j.items.enumerated() {
          if present[k] { try Files.copy(dir + "/" + String(k), x.stage) }
          try fault?("after-stage-\(k)")
        }
        try Files.atomic(j, journalFile)
        try fault?("after-staging")
        guard try !host.running(e) else {
          throw ProfileError("The app restarted. Switching was cancelled.")
        }
        for k in j.items.indices {
          guard try !host.running(e) else {
            throw ProfileError("The app restarted. Switching is paused.")
          }
          let x = j.items[k]
          if x.existed {
            guard Darwin.rename(x.live, x.backup) == 0 else {
              throw ProfileError("Cannot back up active data.")
            }
            try Files.syncDir((x.live as NSString).deletingLastPathComponent)
          }
          try fault?("after-backup-\(k)")
          try markInstallAttempt(k)
          j.items[k].installAttempted = true
          try Files.atomic(j, journalFile)
          guard try !host.running(e) else {
            throw ProfileError("The app restarted. Switching is paused.")
          }
          if present[k] {
            guard Darwin.rename(x.stage, x.live) == 0 else {
              throw ProfileError("Cannot activate saved data.")
            }
            try Files.syncDir((x.live as NSString).deletingLastPathComponent)
          }
          try fault?("after-install-\(k)")
        }
        try fault?("before-commit")
        try commitTransaction()
        try fault?("after-commit")
        j.phase = "committed"
        try Files.atomic(j, journalFile)
      } catch {
        try recover()
        throw error
      }
      try recover()
      do {
        try host.launch(state.apps[i])
        return SwitchResult(
          launched: true, message: "Switched to \(state.apps[i].profiles[target].name).")
      } catch {
        return SwitchResult(
          launched: false,
          message:
            "Profile switched and saved, but the application could not open. Open it from Finder.")
      }
    }
  }
  // The native database keeps the legacy wire schema. Only the enclosing store is versioned.
  public func importLegacy(_ legacy: String) throws {
    try exclusive {
      guard try !Files.present(stateFile), try Files.present(legacy + "/state.json") else { return }
      guard try !Files.present(legacy + "/transaction.json") else {
        throw ProfileError("Recover the interrupted switch in the original app before importing.")
      }
      let selected = [legacy + "/state.json", legacy + "/snapshots", legacy + "/transaction.json"]
      let before = try Files.digest(selected)
      let stage = root + "/import-" + UUID().uuidString.lowercased()
      try Files.dir(stage)
      defer { try? Files.remove(stage) }
      try Files.copy(legacy + "/state.json", stage + "/state.json")
      if try Files.present(legacy + "/snapshots") {
        try Files.copy(legacy + "/snapshots", stage + "/snapshots")
      }
      let staged = [stage + "/state.json", stage + "/snapshots", stage + "/transaction.json"]
      guard try Files.digest(staged) == before, try Files.digest(selected) == before else {
        throw ProfileError("The source changed during import. Original data is retained.")
      }
      let source = try Files.read(Database.self, stage + "/state.json")
      guard source.pendingTransaction == nil else {
        throw ProfileError("Finish the source transaction before importing.")
      }
      let previous = state
      state = source
      defer { if !Files.exists(stateFile) { state = previous } }
      try validateDatabase()
      for e in source.apps {
        try validateEntry(e)
        guard try !host.running(e) else {
          throw ProfileError("Quit managed applications before importing profiles.")
        }
        for p in e.profiles + (e.deletedProfiles ?? []) {
          guard validName(p.name) else { throw ProfileError("Invalid saved profile name.") }
          if let snapshot = p.snapshot {
            guard validToken(snapshot) else {
              throw ProfileError("Invalid saved profile identifier.")
            }
            let dir = stage + "/snapshots/" + e.id + "/" + snapshot
            let m = try Files.read(Manifest.self, dir + "/manifest.json")
            guard m.paths == e.paths, m.present.count == e.paths.count else {
              throw ProfileError(
                "A saved profile manifest does not match its registered locations.")
            }
            for (k, present) in m.present.enumerated() where present {
              let item = dir + "/" + String(k)
              guard try Files.present(item) else {
                throw ProfileError("A saved profile is missing data.")
              }
              try Files.inspect(item)
            }
          }
        }
      }
      guard try Files.digest(staged) == before,
        try Files.digest(selected) == before
      else { throw ProfileError("The source changed during import. Original data is retained.") }
      try fault?("import-verified")
      if try Files.present(root + "/snapshots") { try Files.remove(root + "/snapshots") }
      if try Files.present(stage + "/snapshots") {
        guard Darwin.rename(stage + "/snapshots", root + "/snapshots") == 0 else {
          throw ProfileError("Cannot activate imported snapshots.")
        }
      }
      try Files.atomic(["version": "1", "sourceDigest": before], root + "/migration.json")
      try Files.atomicData(Data(contentsOf: URL(fileURLWithPath: stage + "/state.json")), stateFile)
      try Files.remove(stage)
    }
  }
  public func exportRecovery(_ destination: String) throws {
    guard destination.hasPrefix("/") else { throw ProfileError("Choose an absolute recovery destination.") }
    let target = Files.normalize(destination)
    try exclusive {
      let source = Files.normalize(root).lowercased()
      guard target.lowercased() != source, !target.lowercased().hasPrefix(source + "/") else {
        throw ProfileError("Choose a recovery destination outside the native store.")
      }
      try Files.noLinks(target)
      guard state.pendingTransaction == nil, try !Files.present(journalFile),
        try !Files.present(target)
      else {
        throw ProfileError("Finish recovery and choose a new destination.")
      }
      try Files.dir(target)
      try Files.copy(stateFile, target + "/state.json")
      if try Files.present(root + "/snapshots") {
        try Files.copy(root + "/snapshots", target + "/snapshots")
      }
      guard
        try Files.digest([stateFile, root + "/snapshots"])
          == Files.digest([target + "/state.json", target + "/snapshots"])
      else { throw ProfileError("Recovery copy did not verify.") }
    }
  }
}
