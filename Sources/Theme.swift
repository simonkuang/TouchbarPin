import AppKit

enum Theme {
    static let pad: CGFloat = 16
    static let gap: CGFloat = 14
    static let cardRadius: CGFloat = 12

    static func title(_ text: String) -> NSTextField {
        label(text, size: 13, weight: .semibold, color: .labelColor)
    }

    static func heading(_ text: String) -> NSTextField {
        label(text, size: 11, weight: .semibold, color: .secondaryLabelColor)
    }

    static func hint(_ text: String) -> NSTextField {
        let l = label(text, size: 11, weight: .regular, color: .secondaryLabelColor)
        l.maximumNumberOfLines = 0
        l.lineBreakMode = .byWordWrapping
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }

    static func label(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.translatesAutoresizingMaskIntoConstraints = false
        l.isSelectable = false
        return l
    }

    /// A rounded card container. Content is added to `content` (a vertical stack).
    static func card() -> (box: NSBox, stack: NSStackView) {
        let box = NSBox()
        box.boxType = .custom
        box.titlePosition = .noTitle
        box.cornerRadius = cardRadius
        box.borderWidth = 1
        box.borderColor = .separatorColor
        box.fillColor = .controlBackgroundColor
        box.contentViewMargins = .zero
        box.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: pad, left: pad, bottom: pad, right: pad)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = box.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        return (box, stack)
    }

    static func switchControl(isOn: Bool, target: AnyObject, action: Selector) -> NSSwitch {
        let s = NSSwitch()
        s.state = isOn ? .on : .off
        s.target = target
        s.action = action
        s.translatesAutoresizingMaskIntoConstraints = false
        s.setContentHuggingPriority(.required, for: .horizontal)
        return s
    }

    /// Title + optional subtitle on the left, a control on the right.
    static func row(title: String, subtitle: String?, control: NSView) -> NSView {
        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.addArrangedSubview(Theme.label(title, size: 13, weight: .regular, color: .labelColor))
        if let sub = subtitle { textStack.addArrangedSubview(hint(sub)) }

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        row.addArrangedSubview(textStack)
        row.addArrangedSubview(control)
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        return row
    }

    static func popup(items: [String], selected: Int, target: AnyObject, action: Selector) -> NSPopUpButton {
        let p = NSPopUpButton(frame: .zero, pullsDown: false)
        p.addItems(withTitles: items)
        p.selectItem(at: selected)
        p.target = target
        p.action = action
        p.translatesAutoresizingMaskIntoConstraints = false
        p.setContentHuggingPriority(.required, for: .horizontal)
        p.font = .systemFont(ofSize: 12)
        return p
    }

    static func hSeparator() -> NSView {
        let v = NSBox()
        v.boxType = .separator
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }
}

/// A slider that ignores scroll-wheel events and only reports value changes caused
/// by genuine user interaction (mouse drag / key press). Stray events that fire the
/// action without user interaction are rejected by the controller, so the brightness
/// setting can never be corrupted by incidental layout / system events.
final class NoScrollSlider: NSSlider {
    private(set) var isUserInteracting = false

    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        isUserInteracting = true
        super.mouseDown(with: event)   // runs the drag tracking loop; actions fire here
        isUserInteracting = false
    }

    override func keyDown(with event: NSEvent) {
        isUserInteracting = true
        defer { isUserInteracting = false }
        let direction: Double
        switch event.keyCode {
        case 123, 125: direction = -1
        case 124, 126: direction = 1
        default: super.keyDown(with: event); return
        }
        guard isEnabled else { return }
        doubleValue = min(maxValue, max(minValue, ((doubleValue * 100).rounded() + direction) / 100))
        sendAction(action, to: target)
    }
}
