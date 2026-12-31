#if os(iOS)
  import SwiftUI
  import UIKit

  class CompositionTextView: UITextView {
    var didUnmark: (() -> Void)?
    override func unmarkText() {
      super.unmarkText()
      // Some keyboards end composition without a final textViewDidChange.
      DispatchQueue.main.async { [weak self] in self?.didUnmark?() }
    }
  }

  /// Measure with the same text engine that draws the draft. A CJK fallback font
  /// or emoji can require more height than the default body font's line height.
  struct QuestionField: UIViewRepresentable {
    @Binding var draft: String
    @Binding var composing: Bool
    let focus: Binding<Bool>
    let lines: Int
    var label: String = "问问说书人"

    final class Editor: CompositionTextView {
      var wantsFocus = false
      func synchronizeFocus() {
        if wantsFocus && window != nil && !isFirstResponder {
          becomeFirstResponder()
        } else if !wantsFocus && isFirstResponder {
          resignFirstResponder()
        }
      }
      override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { synchronizeFocus() }
      }
      override func layoutSubviews() {
        super.layoutSubviews()
        // Keep selection and long-draft scrolling native, with no rubber banding.
        if contentSize.height <= bounds.height && contentOffset.y != 0 {
          contentOffset.y = 0
        }
      }
    }

    func makeUIView(context: Context) -> Editor {
      let view = Editor()
      view.delegate = context.coordinator
      view.didUnmark = { [weak view, weak coordinator = context.coordinator] in
        if let view { coordinator?.syncComposition(view) }
      }
      view.backgroundColor = .clear
      view.textColor = .label
      view.adjustsFontForContentSizeCategory = true
      view.textContainerInset = .zero
      view.textContainer.lineFragmentPadding = 0
      view.bounces = false
      view.alwaysBounceVertical = false
      view.accessibilityLabel = label
      view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      return view
    }

    func updateUIView(_ view: Editor, context: Context) {
      context.coordinator.parent = self
      let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: view.traitCollection)
      if view.font != font { view.font = font }
      // Never replace marked text while a Chinese input method is composing.
      if view.markedTextRange == nil && view.text != draft {
        view.text = draft
        view.selectedRange = NSRange(location: draft.utf16.count, length: 0)
        view.invalidateIntrinsicContentSize()
      }
      // Let SwiftUI complete the current layout before UIKit changes the keyboard safe area.
      if view.wantsFocus != focus.wrappedValue {
        view.wantsFocus = focus.wrappedValue
        DispatchQueue.main.async { [weak view] in view?.synchronizeFocus() }
      }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Editor, context: Context) -> CGSize? {
      guard let width = proposal.width, width > 0, width.isFinite else { return nil }
      let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        .height
      let line = ceil(uiView.font?.lineHeight ?? 22) + 2
      return CGSize(width: width, height: min(max(line, ceil(height)), line * CGFloat(lines)))
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    final class Coordinator: NSObject, UITextViewDelegate {
      var parent: QuestionField
      init(parent: QuestionField) { self.parent = parent }
      func syncComposition(_ view: UITextView) {
        let marked = view.markedTextRange != nil
        if parent.composing != marked { parent.composing = marked }
      }
      func textViewDidChange(_ view: UITextView) {
        syncComposition(view)
        parent.draft = view.text
        view.invalidateIntrinsicContentSize()
      }
      func textViewDidBeginEditing(_ view: UITextView) {
        if !parent.focus.wrappedValue { parent.focus.wrappedValue = true }
      }
      func textViewDidEndEditing(_ view: UITextView) {
        syncComposition(view)
        if parent.focus.wrappedValue { parent.focus.wrappedValue = false }
      }
    }
  }
#endif
