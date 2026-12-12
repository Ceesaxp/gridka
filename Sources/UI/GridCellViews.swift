import AppKit

final class GridTableRowView: NSTableRowView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("GridTableRowView")

    override var isSelected: Bool {
        didSet {
            guard isSelected != oldValue else { return }
            updateLinkTextColors()
        }
    }

    override var isEmphasized: Bool {
        didSet {
            guard isEmphasized != oldValue else { return }
            updateLinkTextColors()
        }
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if let cell = subview as? GridCellTextField {
            cell.updateLinkTextColor(isSelected: isSelected, isEmphasized: isEmphasized)
        }
    }

    private func updateLinkTextColors() {
        for case let cell as GridCellTextField in subviews {
            cell.updateLinkTextColor(isSelected: isSelected, isEmphasized: isEmphasized)
        }
    }
}

final class GridCellTextField: NSTextField {
    /// Modifier keys that are significant for link activation. Other device-independent
    /// flags (Caps Lock, Fn, numeric pad, help) are ignored.
    private static let linkModifierMask: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    /// Links open only on a single ⌘-click with no other significant modifiers, so a plain
    /// click selects the cell and a double-click edits it as usual.
    static func shouldOpenLink(clickCount: Int, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        return clickCount == 1 && modifierFlags.intersection(linkModifierMask) == .command
    }

    static func linkToolTip(for url: URL) -> String {
        return "⌘-click to open \(url.absoluteString)"
    }

    static func linkTextColor(isSelected: Bool, isEmphasized: Bool = true) -> NSColor {
        guard isSelected else { return .linkColor }
        return isEmphasized ? .alternateSelectedControlTextColor : .unemphasizedSelectedTextColor
    }

    var linkURL: URL? {
        didSet {
            if linkURL != oldValue {
                toolTip = linkURL.map(Self.linkToolTip(for:))
                window?.invalidateCursorRects(for: self)
            }
        }
    }

    func updateLinkTextColor(isSelected: Bool, isEmphasized: Bool = true) {
        guard linkURL != nil, attributedStringValue.length > 0 else { return }

        let value = NSMutableAttributedString(attributedString: attributedStringValue)
        value.addAttribute(
            .foregroundColor,
            value: Self.linkTextColor(isSelected: isSelected, isEmphasized: isEmphasized),
            range: NSRange(location: 0, length: value.length)
        )
        attributedStringValue = value
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard linkURL != nil else { return }

        let cursorRect = linkTextRect.intersection(visibleRect)
        if !cursorRect.isEmpty {
            addCursorRect(cursorRect, cursor: .pointingHand)
        }
    }

    func isLink(at point: NSPoint) -> Bool {
        return linkURL != nil && linkTextRect.contains(point)
    }

    private var linkTextRect: NSRect {
        guard let cell else { return .zero }

        var textRect = cell.drawingRect(forBounds: bounds)
        textRect.size.width = min(ceil(attributedStringValue.size().width), textRect.width)
        return textRect
    }
}
