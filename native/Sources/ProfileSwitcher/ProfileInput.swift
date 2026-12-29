import AppKit
import SwiftUI

final class ProfileField: NSTextField {
  var wantsFocus = false
  var assigningFocus = false
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if wantsFocus {
      DispatchQueue.main.async {
        guard self.wantsFocus, self.window?.isKeyWindow == true, self.currentEditor() == nil else {
          return
        }
        self.assigningFocus = true
        self.window?.makeFirstResponder(self)
        self.assigningFocus = false
      }
    }
  }
}
struct ProfileInput: NSViewRepresentable {
  @Binding var text: String
  var placeholder: String
  var id: String
  var label: String
  @Binding var focus: String?
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> ProfileField {
    let field = ProfileField()
    field.isBordered = false
    field.isBezeled = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = .systemFont(ofSize: 12)
    field.textColor = NSColor(Palette.text)
    field.isEditable = true
    field.isSelectable = true
    field.cell?.usesSingleLineMode = true
    field.cell?.isScrollable = true
    field.delegate = context.coordinator
    return field
  }
  func updateNSView(_ field: ProfileField, context: Context) {
    context.coordinator.parent = self
    field.identifier = NSUserInterfaceItemIdentifier(id)
    field.setAccessibilityLabel(label)
    field.placeholderAttributedString = NSAttributedString(
      string: placeholder,
      attributes: [.foregroundColor: NSColor(Palette.muted), .font: NSFont.systemFont(ofSize: 12)])
    if field.stringValue != text { field.stringValue = text }
    let requested = focus == id
    if requested && !field.wantsFocus, field.window?.isKeyWindow == true,
      field.currentEditor() == nil
    {
      field.assigningFocus = true
      field.window?.makeFirstResponder(field)
      field.assigningFocus = false
    }
    field.wantsFocus = requested
  }
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: ProfileField, context: Context) -> CGSize?
  { CGSize(width: proposal.width ?? 120, height: 14.4) }
  final class Coordinator: NSObject, NSTextFieldDelegate {
    var parent: ProfileInput
    init(_ parent: ProfileInput) { self.parent = parent }
    func controlTextDidBeginEditing(_ notification: Notification) {
      guard let field = notification.object as? ProfileField else { return }
      (field.window as? ProfileWindow)?.activeInputID = parent.id
      if field.assigningFocus {
        DispatchQueue.main.async {
          if let editor = field.currentEditor(), field.window?.firstResponder === editor {
            self.parent.focus = self.parent.id
          }
        }
      } else {
        parent.focus = parent.id
      }
    }
    func controlTextDidEndEditing(_ notification: Notification) {
      guard let field = notification.object as? ProfileField,
        let window = field.window as? ProfileWindow
      else { return }
      if window.activeInputID == parent.id { window.activeInputID = nil }
    }
    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? ProfileField else { return }
      parent.text = field.stringValue
      if field.stringValue != parent.text {
        field.stringValue = parent.text
        if let editor = field.currentEditor() as? NSTextView {
          editor.string = parent.text
          editor.setSelectedRange(NSRange(location: parent.text.utf16.count, length: 0))
        }
      }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool
    { selector == #selector(NSResponder.insertNewline(_:)) }
  }
}
