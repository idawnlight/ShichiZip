import Cocoa

func szShowDetailsDialog(title: String,
                         summary: String? = nil,
                         details: String,
                         detailsHeight: CGFloat = 220,
                         style: SZDialogStyle = .informational,
                         for window: NSWindow?)
{
    let present: @Sendable () -> Void = {
        MainActor.assumeIsolated {
            let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 380, height: detailsHeight))
            textView.string = details
            textView.isEditable = false
            textView.isSelectable = true
            textView.drawsBackground = false
            textView.textContainerInset = NSSize(width: 0, height: 4)
            textView.font = .systemFont(ofSize: 12)

            let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 380, height: detailsHeight))
            scrollView.hasVerticalScroller = true
            scrollView.borderType = .bezelBorder
            scrollView.documentView = textView
            scrollView.heightAnchor.constraint(equalToConstant: detailsHeight).isActive = true

            let controller = SZModalDialogController(style: style,
                                                     title: title,
                                                     message: summary,
                                                     actions: [
                                                         SZDialogAction(title: SZL10n.string("common.ok"),
                                                                        roles: [.default, .cancel]),
                                                     ],
                                                     accessoryView: scrollView,
                                                     preferredFirstResponder: nil)

            controller.szBeginSheetOrRunModal(for: window) { _ in }
        }
    }

    if Thread.isMainThread {
        present()
    } else {
        DispatchQueue.main.async(execute: present)
    }
}
