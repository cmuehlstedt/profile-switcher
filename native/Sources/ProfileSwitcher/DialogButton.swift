import AppKit
import SwiftUI

private struct CompactControlsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
  var compactControls: Bool {
    get { self[CompactControlsKey.self] }
    set { self[CompactControlsKey.self] = newValue }
  }
}

// AppKit responders keep modal keyboard navigation independent of the system's
// optional Full Keyboard Access setting, matching the original web controls.
final class DialogAction: NSButton {
  var symbol = "", plain = false, primary = false, hover = false, wantsFocus = false,
    fullWidth = false, selected = false, symbolTrailing = false
  var subtitle: String?
  var navImage: NSImage?
  var glyphSize: CGFloat = 16
  var glyphGap: CGFloat?
  var compact = false
  var focused: (() -> Void)?
  var invoke: (() -> Void)?
  override var acceptsFirstResponder: Bool { isEnabled }
  override var isFlipped: Bool { true }
  override var wantsDefaultClipping: Bool { false }
  override var intrinsicContentSize: NSSize {
    let font = NSFont.systemFont(ofSize: plain ? 11 : 12, weight: plain ? .regular : .medium)
    let width = (title as NSString).size(withAttributes: [.font: font]).width
    return NSSize(
      width: subtitle != nil
        ? 160
        : symbol == "close"
          ? 28
          : ceil(width) + (plain ? 12 : compact ? 22 : 28)
            + (symbol.isEmpty ? 0 : glyphSize + (glyphGap ?? (plain ? 6 : 7))),
      height: subtitle != nil ? 50 : fullWidth ? 42 : plain ? 28 : !compact && !symbol.isEmpty ? 34 : 32)
  }
  override func becomeFirstResponder() -> Bool {
    let accepted = super.becomeFirstResponder()
    needsDisplay = true
    if accepted {
      DispatchQueue.main.async { if self.window?.firstResponder === self { self.focused?() } }
    }
    return accepted
  }
  override func resignFirstResponder() -> Bool {
    needsDisplay = true
    return super.resignFirstResponder()
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if wantsFocus, window?.isKeyWindow == true { window?.makeFirstResponder(self) }
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas { removeTrackingArea(area) }
    addTrackingArea(
      NSTrackingArea(
        rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
        owner: self))
  }
  override func mouseEntered(with event: NSEvent) {
    hover = true
    needsDisplay = true
  }
  override func mouseExited(with event: NSEvent) {
    hover = false
    needsDisplay = true
  }
  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    super.mouseDown(with: event)
    needsDisplay = true
  }
  override func keyDown(with event: NSEvent) {
    if [36, 49, 76].contains(event.keyCode) {
      performClick(nil)
    } else {
      super.keyDown(with: event)
    }
  }
  @objc func activate() { invoke?() }
  override func draw(_ dirtyRect: NSRect) {
    NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
    if let subtitle {
      drawNav(subtitle)
      return
    }
    let bg: Color =
      !isEnabled
      ? Palette.raised
      : primary
        ? (isHighlighted
          ? Color(red: 165 / 255, green: 181 / 255, blue: 246 / 255)
          : hover ? Color(red: 199 / 255, green: 209 / 255, blue: 1) : Palette.accent)
        : (hover || isHighlighted) && !fullWidth ? Palette.hover : plain ? .clear : Palette.raised
    let fg: Color =
      !isEnabled
      ? Palette.muted : primary ? Palette.canvas : plain && !hover ? Palette.muted : Palette.text
    let shape = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: plain ? 4 : 6, yRadius: plain ? 4 : 6)
    NSColor(bg).setFill()
    shape.fill()
    if !plain {
      NSColor(primary ? Palette.accent : Palette.outline).setStroke()
      shape.lineWidth = 1
      shape.stroke()
    }

    let font = NSFont.systemFont(ofSize: plain ? 11 : 12, weight: plain ? .regular : .medium)
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(fg)]
    let size = (title as NSString).size(withAttributes: attributes)
    let gap = glyphGap ?? (plain ? 6 : 7)
    let extra = symbol.isEmpty ? 0 : glyphSize + gap
    let total = size.width + extra
    let x = fullWidth ? 0 : (bounds.width - total) / 2
    if !title.isEmpty {
      (title as NSString).draw(
        at: NSPoint(
          x: x + (symbol.isEmpty || symbolTrailing || fullWidth ? 0 : extra),
          y: (bounds.height - size.height) / 2), withAttributes: attributes)
    }
    if !symbol.isEmpty {
      let ox =
        symbol == "close"
        ? (bounds.width - glyphSize) / 2
        : fullWidth ? bounds.width - glyphSize : symbolTrailing ? x + size.width + gap : x
      let oy = (bounds.height - glyphSize) / 2
      drawGlyph(at: NSPoint(x: ox, y: oy), color: NSColor(fg))
    }
  }
  func drawGlyph(at origin: NSPoint, color: NSColor) {
    let path = NSBezierPath()
    func m(_ x: CGFloat, _ y: CGFloat) {
      path.move(to: NSPoint(x: origin.x + x * glyphSize / 16, y: origin.y + y * glyphSize / 16))
    }
    func l(_ x: CGFloat, _ y: CGFloat) {
      path.line(to: NSPoint(x: origin.x + x * glyphSize / 16, y: origin.y + y * glyphSize / 16))
    }
    switch symbol {
    case "close":
      m(4, 4)
      l(12, 12)
      m(12, 4)
      l(4, 12)
    case "arrow":
      m(3, 8)
      l(13, 8)
      m(9, 4)
      l(13, 8)
      l(9, 12)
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
      path.close()
    case "rename":
      m(3, 11)
      l(2, 14)
      l(5, 13)
      l(13, 5)
      l(11, 3)
      path.close()
      m(9, 5)
      l(11, 7)
    case "chevron":
      m(4, selected ? 10 : 6)
      l(8, selected ? 6 : 10)
      l(12, selected ? 10 : 6)
    default:
      m(8, 3)
      l(8, 13)
      m(3, 8)
      l(13, 8)
    }
    color.setStroke()
    path.lineWidth = 1.6
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.stroke()
  }
  func drawNav(_ subtitle: String) {
    let bg = selected ? Palette.raised : hover ? Palette.hover : Color.clear
    let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
    NSColor(bg).setFill()
    shape.fill()
    if selected {
      NSColor(Palette.outline).setStroke()
      shape.lineWidth = 1
      shape.stroke()
    }
    let icon = NSRect(x: 8, y: (bounds.height - 28) / 2, width: 28, height: 28)
    if let navImage {
      navImage.draw(
        in: icon, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil
      )
    } else {
      let box = NSBezierPath(roundedRect: icon.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
      NSColor(Palette.raised).setFill()
      box.fill()
      NSColor(Palette.outline).setStroke()
      box.stroke()
      let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12, weight: .medium),
        .foregroundColor: NSColor(selected ? Palette.accent : Palette.muted),
      ]
      let letter = String(title.prefix(1))
      let size = (letter as NSString).size(withAttributes: attributes)
      (letter as NSString).draw(
        at: NSPoint(x: icon.midX - size.width / 2, y: icon.midY - size.height / 2),
        withAttributes: attributes)
    }
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail
    let textRect = NSRect(x: 45, y: 9, width: max(1, bounds.width - 53), height: 17)
    (title as NSString).draw(
      in: textRect,
      withAttributes: [
        .font: NSFont.systemFont(ofSize: 12, weight: .medium),
        .foregroundColor: NSColor(selected ? Palette.accent : Palette.text),
        .paragraphStyle: paragraph,
      ])
    (subtitle as NSString).draw(
      in: NSRect(x: 45, y: 28, width: textRect.width, height: 13),
      withAttributes: [
        .font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor(Palette.muted),
        .paragraphStyle: paragraph,
      ])
  }
}
struct DialogButton: View {
  var title: String
  var symbol = ""
  var plain = false
  var primary = false
  var enabled = true
  var fullWidth = false
  var selected = false
  var subtitle: String?
  var navImage: NSImage?
  var symbolTrailing = false
  var glyphSize: CGFloat = 16
  var glyphGap: CGFloat?
  var id: String
  var label: String?
  @Binding var focus: String?
  var action: () -> Void
  var body: some View {
    NativeDialogButton(config: self).disabled(!enabled).overlay(
      RoundedRectangle(cornerRadius: subtitle != nil ? 7 : plain ? 6 : 8).stroke(
        focus == id && enabled ? Palette.accent : Color.clear, lineWidth: 2
      ).padding(-4).allowsHitTesting(false))
  }
}
struct NativeDialogButton: NSViewRepresentable {
  var config: DialogButton
  func makeNSView(context: Context) -> DialogAction {
    let button = DialogAction()
    button.isBordered = false
    button.focusRingType = .none
    button.target = button
    button.action = #selector(DialogAction.activate)
    return button
  }
  func updateNSView(_ button: DialogAction, context: Context) {
    button.identifier = NSUserInterfaceItemIdentifier(config.id)
    button.compact = context.environment.compactControls
    button.title = config.title
    button.symbol = config.symbol
    button.plain = config.plain
    button.primary = config.primary
    button.isEnabled = config.enabled && context.environment.isEnabled
    button.fullWidth = config.fullWidth
    button.selected = config.selected
    button.subtitle = config.subtitle
    button.navImage = config.navImage
    button.symbolTrailing = config.symbolTrailing
    button.glyphSize = config.glyphSize
    button.glyphGap = config.glyphGap
    button.setAccessibilityLabel(config.label ?? config.title)
    button.invoke = config.action
    button.focused = { config.focus = config.id }
    let requested = config.focus == config.id
    if requested && !button.wantsFocus, button.window?.isKeyWindow == true,
      button.window?.firstResponder !== button
    {
      button.window?.makeFirstResponder(button)
    }
    button.wantsFocus = requested
    button.invalidateIntrinsicContentSize()
    button.needsDisplay = true
  }
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: DialogAction, context: Context) -> CGSize?
  {
    var size = nsView.intrinsicContentSize
    if config.fullWidth { size.width = proposal.width ?? size.width }
    return size
  }
}
