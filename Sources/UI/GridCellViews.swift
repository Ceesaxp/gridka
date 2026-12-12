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
    private static let linkActivationModifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    static func shouldOpenLink(clickCount: Int, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        return clickCount == 1 && modifierFlags.intersection(linkActivationModifiers).isEmpty
    }

    static func shouldSuppressEditingForLink(clickCount: Int, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        return clickCount == 2 && modifierFlags.intersection(linkActivationModifiers).isEmpty
    }

    static func linkTextColor(isSelected: Bool, isEmphasized: Bool = true) -> NSColor {
        guard isSelected else { return .linkColor }
        return isEmphasized ? .alternateSelectedControlTextColor : .unemphasizedSelectedTextColor
    }

    var linkURL: URL? {
        didSet {
            if linkURL != oldValue {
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
