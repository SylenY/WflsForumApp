#if os(iOS)
  import SwiftUI
  import UIKit

  // UIKit owns both the selection and the marked range throughout a Pinyin session.
  // Only committed text crosses the SwiftUI binding, never a selection from an older draft.
  struct PostEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var command: ComposerEdit?
    @Binding var focused: Bool
    @Binding var composing: Bool

    typealias Editor = CompositionTextView

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> Editor {
      let view = Editor()
      view.backgroundColor = .clear
      view.font = .preferredFont(forTextStyle: .body)
      view.adjustsFontForContentSizeCategory = true
      view.textColor = .label
      view.keyboardDismissMode = .interactive
      view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
      view.delegate = context.coordinator
      view.didUnmark = { [weak view, weak coordinator = context.coordinator] in
        if let view { coordinator?.syncDraft(view) }
      }
      return view
    }

    func updateUIView(_ view: Editor, context: Context) {
      let coordinator = context.coordinator
      coordinator.parent = self
      if view.isEditable != context.environment.isEnabled {
        view.isEditable = context.environment.isEnabled
      }
      if view.markedTextRange == nil, !composing, coordinator.lastDraft != text {
        coordinator.lastDraft = text
        if view.text != text {
          view.text = text
          view.selectedRange = NSRange(location: text.utf16.count, length: 0)
        }
      }
      if focused != view.isFirstResponder || command != nil {
        DispatchQueue.main.async { [weak view, weak coordinator] in
          guard let view, let coordinator, view.window != nil else { return }
          coordinator.performUpdates(view)
        }
      }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
      var parent: PostEditor
      var lastDraft = ""
      init(_ parent: PostEditor) { self.parent = parent }

      func syncDraft(_ view: UITextView) {
        let marked = view.markedTextRange != nil
        if parent.composing != marked { parent.composing = marked }
        guard !marked, lastDraft != view.text else { return }
        lastDraft = view.text
        parent.text = lastDraft
      }

      func textViewDidChange(_ textView: UITextView) { syncDraft(textView) }
      func textViewDidBeginEditing(_ textView: UITextView) { parent.focused = true }
      func textViewDidEndEditing(_ textView: UITextView) {
        syncDraft(textView)
        parent.focused = false
      }

      func performUpdates(_ view: Editor) {
        if parent.focused != view.isFirstResponder {
          if parent.focused { view.becomeFirstResponder() } else { view.resignFirstResponder() }
        }
        guard let edit = parent.command, view.markedTextRange == nil, !parent.composing,
          let selection = view.selectedTextRange else { return }
        parent.command = nil
        let start = view.offset(from: view.beginningOfDocument, to: selection.start)
        let atLineStart = start == 0 || (view.text as NSString).character(at: start - 1) == 10
        let input = edit.insertText(selection: view.text(in: selection) ?? "", startOfLine: atLineStart)
        view.replace(selection, withText: input)
        let cursor = NSRange(location: start + input.utf16.count, length: 0)
        view.selectedRange = cursor
        view.scrollRangeToVisible(cursor)
        syncDraft(view)
      }
    }
  }
#endif
