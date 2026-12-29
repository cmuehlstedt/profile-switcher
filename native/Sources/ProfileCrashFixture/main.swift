import Darwin
import Foundation
import ProfileCore

final class SyntheticHost: ProfileCore.Host {
  func running(_ entry: Entry) throws -> Bool { false }
  func stop(_ entry: Entry) throws {}
  func launch(_ entry: Entry) throws {}
}
func arg(_ name: String) -> String? {
  guard let index = CommandLine.arguments.firstIndex(of: name),
    index + 1 < CommandLine.arguments.count
  else { return nil }
  return CommandLine.arguments[index + 1]
}
do {
  guard let base = arg("--root"), base.hasPrefix("/private/tmp/profile-switcher-crash-"),
    Files.normalize(base) == base, try Files.canonical(base) == base,
    let direction = arg("--direction"), ["fresh", "restore"].contains(direction),
    let boundary = arg("--boundary")
  else { exit(2) }
  let library = base + "/Library"
  let root = library + "/Application Support/Profile Switcher"
  let locations = [
    library + "/Application Support/Fixture Editor", library + "/Caches/Fixture Editor",
  ]
  try Files.dir(library)
  let engine = Engine(root: root, library: library, host: SyntheticHost())
  try engine.load()
  if CommandLine.arguments.contains("--initialize") {
    guard engine.state.apps.isEmpty else { exit(2) }
    for (k, path) in locations.enumerated() {
      try Files.dir(path)
      try Data("original-\(k)".utf8).write(to: URL(fileURLWithPath: path + "/settings"))
    }
    try Files.dir(base + "/outside")
    try Data("untouched".utf8).write(to: URL(fileURLWithPath: base + "/outside/sentinel"))
    let entry = try engine.add(
      Entry(
        name: "Disposable", appPath: base + "/Synthetic.app", bundleId: "local.fixture.crash",
        paths: locations, names: ["Personal", "Work"]))
    if direction == "restore" {
      _ = try engine.switchProfile(entry.id, target: 1)
      for (k, path) in locations.enumerated() {
        try Files.dir(path)
        try Data("work-\(k)".utf8).write(to: URL(fileURLWithPath: path + "/settings"))
      }
    }
    engine.fault = { step in
      if step == boundary {
        kill(getpid(), SIGKILL)
        exit(90)
      }
    }
    _ = try engine.switchProfile(entry.id, target: direction == "fresh" ? 1 : 0)
    exit(91)  // A requested boundary must terminate this disposable process.
  }
  guard CommandLine.arguments.contains("--recover"), let entry = engine.state.apps.first else {
    exit(2)
  }
  let committed = boundary == "after-commit"
  let previous = direction == "fresh" ? 0 : 1
  let expected = committed ? (direction == "fresh" ? 1 : 0) : previous
  var checks: [String: Bool] = [
    "activeIndex": entry.active == expected,
    "authorityCleared": engine.state.pendingTransaction == nil,
    "journalCleared": try !Files.present(engine.journalFile),
  ]
  checks["liveFiles"] = try locations.enumerated().allSatisfy { k, path in
    if direction == "fresh" && committed { return try !Files.present(path) }
    let text = try String(contentsOfFile: path + "/settings", encoding: .utf8)
    return text == (expected == 0 ? "original-\(k)" : "work-\(k)")
  }
  checks["previousSnapshot"] =
    try entry.profiles[previous].snapshot.map { snapshot in
      try locations.indices.allSatisfy { k in
        try String(
          contentsOfFile: root + "/snapshots/" + entry.id + "/" + snapshot + "/\(k)/settings",
          encoding: .utf8) == (previous == 0 ? "original-\(k)" : "work-\(k)")
      }
    } ?? false
  checks["noTransactionDebris"] = try locations.allSatisfy { path in
    let parent = (path as NSString).deletingLastPathComponent
    return try !FileManager.default.contentsOfDirectory(atPath: parent).contains {
      $0.hasPrefix(".profiles-stage-") || $0.hasPrefix(".profiles-backup-")
    }
  }
  checks["unrelatedSentinel"] =
    try String(contentsOfFile: base + "/outside/sentinel", encoding: .utf8) == "untouched"
  print(String(data: try JSONEncoder().encode(checks), encoding: .utf8)!)
  exit(checks.values.allSatisfy { $0 } ? 0 : 1)
} catch {
  fputs("Disposable crash fixture failed.\n", stderr)
  exit(1)
}
