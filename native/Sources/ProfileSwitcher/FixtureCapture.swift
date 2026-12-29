import AppKit

/// Captures only the real current view of an explicitly isolated synthetic fixture.
@MainActor func startFixtureCapture(root:URL,view:@escaping @MainActor ()->NSView?)->Timer {
  let timer=Timer(timeInterval:0.2,repeats:true) { _ in
    MainActor.assumeIsolated {
      let request=root.appendingPathComponent("capture.request")
      guard let values=try? request.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),values.isRegularFile==true,values.isSymbolicLink != true else{return}
      try? FileManager.default.removeItem(at:request)
      guard let target=view() else{return}
      target.layoutSubtreeIfNeeded();target.displayIfNeeded()
      guard let rep=target.bitmapImageRepForCachingDisplay(in:target.bounds) else{return}
      target.cacheDisplay(in:target.bounds,to:rep)
      if let data=rep.representation(using:.png,properties:[:]) { try? data.write(to:root.appendingPathComponent("current-view.png"),options:.atomic) }
    }
  }
  for mode in [RunLoop.Mode.default,.modalPanel,.eventTracking] { RunLoop.main.add(timer,forMode:mode) }
  return timer
}
