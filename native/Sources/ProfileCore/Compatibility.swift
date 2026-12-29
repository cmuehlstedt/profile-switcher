import Foundation

public enum CompatibilityAdapter {
  public static func bambu(_ engine: Engine) throws -> (paths: [String], note: String) {
    let base = engine.library + "/Application Support/BambuStudio"
    var paths: [String] = []
    for name in [
      "BambuStudio.conf", "BambuNetworkEngine.conf", "user", "printers", "system", "certs", "hms",
    ] {
      let p = base + "/" + name
      if try Files.present(p) { paths.append(try engine.validatePath(p)) }
    }
    return (paths, "Bambu plugins, logs and caches remain shared.")
  }
}
