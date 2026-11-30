import AppKit
import SwiftUI

/// Keeps the native text system and its selection alive while chat state changes.
struct PromptEditor: NSViewRepresentable {
    @Binding var text: String
    let focusRequest: UUID
    let accessibilityLabel: String

    private let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        if let editor = scroll.documentView as? NSTextView {
            editor.drawsBackground = false
            editor.isRichText = false
            editor.importsGraphics = false
            editor.allowsUndo = true
            editor.isAutomaticSpellingCorrectionEnabled = false
            editor.isAutomaticTextCompletionEnabled = false
            editor.isAutomaticDashSubstitutionEnabled = false
            editor.isAutomaticQuoteSubstitutionEnabled = false
            editor.font = font
            editor.textColor = NSColor(named: "StudioInk") ?? .labelColor
            editor.insertionPointColor = NSColor(named: "StudioAccent") ?? .controlAccentColor
            editor.selectedTextAttributes = [
                .backgroundColor: NSColor(named: "StudioSelection") ?? NSColor.selectedTextBackgroundColor,
                .foregroundColor: NSColor(named: "StudioInk") ?? NSColor.labelColor
            ]
            editor.textContainerInset = .zero
            editor.textContainer?.lineFragmentPadding = 0
            editor.setAccessibilityIdentifier("composer")
            editor.setAccessibilityLabel(accessibilityLabel)
            editor.delegate = context.coordinator
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let editor = scroll.documentView as? NSTextView else { return }
        if editor.accessibilityLabel() != accessibilityLabel {
            editor.setAccessibilityLabel(accessibilityLabel)
        }
        if editor.string != text {
            editor.string = text
            editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
        if coordinator.focusRequest != focusRequest {
            coordinator.focusRequest = focusRequest
            DispatchQueue.main.async { [weak editor] in
                if let editor, let window = editor.window { window.makeFirstResponder(editor) }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let width = max(1, proposal.width ?? 240)
        let line = ceil(font.ascender - font.descender + font.leading)
        let measure = text.isEmpty || text.hasSuffix("\n") ? text + " " : text
        let height = (measure as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        ).height
        return CGSize(width: width, height: min(ceil(max(height, line)), line * 6) + 1)
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PromptEditor
        var focusRequest: UUID?

        init(_ parent: PromptEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.text = editor.string
        }
    }
}
