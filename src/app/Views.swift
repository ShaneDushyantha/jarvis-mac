import AppKit

// Small helpers so the Settings and Welcome windows stay readable.

final class ActionBox: NSObject {
    let block: (NSControl) -> Void
    init(_ block: @escaping (NSControl) -> Void) { self.block = block }
    @objc func fire(_ sender: NSControl) { block(sender) }
}

private var actionBoxKey: UInt8 = 0

extension NSControl {
    func onAction(_ block: @escaping (NSControl) -> Void) {
        let box = ActionBox(block)
        objc_setAssociatedObject(self, &actionBoxKey, box, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        target = box
        action = #selector(ActionBox.fire(_:))
    }
}

enum UI {
    static let accent = NSColor(calibratedRed: 0.24, green: 0.78, blue: 0.96, alpha: 1)

    static func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
                      color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        return field
    }

    static func note(_ text: String, width: CGFloat = 520) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: 12)
        field.textColor = .secondaryLabelColor
        field.preferredMaxLayoutWidth = width
        field.widthAnchor.constraint(lessThanOrEqualToConstant: width).isActive = true
        return field
    }

    static let headingID = NSUserInterfaceItemIdentifier("jarvis.heading")

    /// Section heading. `page` turns each heading into a glowing card.
    static func heading(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.attributedStringValue = NSAttributedString(string: text.uppercased(), attributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .bold),
            .kern: 1.8,
            .foregroundColor: Theme.tint,
        ])
        field.identifier = headingID
        return field
    }

    static func button(_ title: String, action: @escaping () -> Void) -> NSButton {
        let b = NSButton(title: title, target: nil, action: nil)
        b.bezelStyle = .rounded
        b.onAction { _ in action() }
        return b
    }

    static func primaryButton(_ title: String, action: @escaping () -> Void) -> NSButton {
        let b = button(title, action: action)
        b.keyEquivalent = "\r"
        b.bezelColor = accent
        return b
    }

    /// A checkbox bound to a boolean setting.
    static func toggle(_ title: String, _ key: String, onChange: ((Bool) -> Void)? = nil) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        b.state = Settings.shared.bool(key) ? .on : .off
        b.onAction { control in
            let on = (control as! NSButton).state == .on
            Settings.shared.set(key, on)
            onChange?(on)
        }
        return b
    }

    /// A labelled slider bound to a numeric setting, with a live readout.
    static func slider(_ title: String, _ key: String, min: Double, max: Double, step: Double? = nil,
                       format: @escaping (Double) -> String) -> NSView {
        let name = label(title)
        name.widthAnchor.constraint(equalToConstant: 190).isActive = true
        let value = label(format(Settings.shared.double(key)), color: .secondaryLabelColor)
        value.widthAnchor.constraint(equalToConstant: 90).isActive = true
        let slider = NSSlider(value: Settings.shared.double(key), minValue: min, maxValue: max, target: nil, action: nil)
        slider.widthAnchor.constraint(equalToConstant: 260).isActive = true
        slider.isContinuous = true
        slider.onAction { control in
            var v = (control as! NSSlider).doubleValue
            if let step { v = (v / step).rounded() * step }
            value.stringValue = format(v)
            Settings.shared.set(key, v)
        }
        return row([name, slider, value], spacing: 12)
    }

    static func popup(_ items: [String], selected: String, onChange: @escaping (Int, String) -> Void) -> NSPopUpButton {
        let p = NSPopUpButton()
        p.addItems(withTitles: items)
        p.selectItem(withTitle: selected)
        p.onAction { control in
            let popup = control as! NSPopUpButton
            onChange(popup.indexOfSelectedItem, popup.titleOfSelectedItem ?? "")
        }
        return p
    }

    static func row(_ views: [NSView], spacing: CGFloat = 10) -> NSStackView {
        let r = NSStackView(views: views)
        r.orientation = .horizontal
        r.alignment = .centerY
        r.spacing = spacing
        return r
    }

    static func column(_ views: [NSView], spacing: CGFloat = 10) -> NSStackView {
        let c = NSStackView(views: views)
        c.orientation = .vertical
        c.alignment = .leading
        c.spacing = spacing
        return c
    }

    static let spacerID = NSUserInterfaceItemIdentifier("jarvis.spacer")

    static func spacer(_ height: CGFloat) -> NSView {
        let v = NSView()
        v.identifier = spacerID
        v.heightAnchor.constraint(equalToConstant: height).isActive = true
        return v
    }

    /// A scrolling page; each heading starts a new glowing card.
    static func page(_ views: [NSView]) -> NSView {
        var groups: [[NSView]] = []
        for view in views {
            if view.identifier == headingID || groups.isEmpty { groups.append([]) }
            groups[groups.count - 1].append(view)
        }
        let cards: [NSView] = groups.map { group in
            // Cards already space sections apart, so drop the old spacers.
            let content = column(group.filter { $0.identifier != spacerID }, spacing: 10)
            return CardView(content: content)
        }
        let stack = column(cards, spacing: 14)
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 24, bottom: 24, right: 24)
        for card in cards { card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48).isActive = true }
        stack.translatesAutoresizingMaskIntoConstraints = false
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = document
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        return scroll
    }

    static func symbol(_ name: String, size: CGFloat, color: NSColor = accent) -> NSImageView {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        let view = NSImageView(image: image ?? NSImage())
        view.contentTintColor = color
        return view
    }

    static func statusLine(_ ok: Bool, _ text: String) -> NSView {
        let icon = symbol(ok ? "checkmark.circle.fill" : "circle", size: 14, color: ok ? .systemGreen : .tertiaryLabelColor)
        return row([icon, label(text)], spacing: 6)
    }

    static func hourName(_ hour: Int) -> String {
        switch hour {
        case 0: return "12 AM"
        case 12: return "12 PM"
        case 1..<12: return "\(hour) AM"
        default: return "\(hour - 12) PM"
        }
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

// MARK: - Holographic theme

enum Theme {
    static var tint: NSColor { HUDTint.current.color }
    static let deep = NSColor(calibratedRed: 0.027, green: 0.051, blue: 0.094, alpha: 1)
    static let panel = NSColor(calibratedRed: 0.043, green: 0.082, blue: 0.145, alpha: 1)
    static let dark = NSAppearance(named: .darkAqua)
}

/// Navy gradient with a faint grid and a soft glow, like a holographic table.
final class GridBackgroundView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let space = CGColorSpaceCreateDeviceRGB()
        let gradient = CGGradient(colorsSpace: space, colors: [
            NSColor(calibratedRed: 0.035, green: 0.07, blue: 0.13, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.02, green: 0.035, blue: 0.065, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: bounds.height), options: [])
        let glow = CGGradient(colorsSpace: space, colors: [Theme.tint.withAlphaComponent(0.16).cgColor,
                                                          Theme.tint.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
        let spot = CGPoint(x: bounds.maxX - 80, y: 40)
        ctx.drawRadialGradient(glow, startCenter: spot, startRadius: 0, endCenter: spot, endRadius: 420, options: [])
        ctx.setStrokeColor(Theme.tint.withAlphaComponent(0.045).cgColor)
        ctx.setLineWidth(1)
        var x: CGFloat = 0
        while x < bounds.width { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: bounds.height)); x += 28 }
        var y: CGFloat = 0
        while y < bounds.height { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: bounds.width, y: y)); y += 28 }
        ctx.strokePath()
    }
}

/// Translucent rounded panel with a faint glowing edge.
final class CardView: NSView {
    init(content: NSView) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.035).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = Theme.tint.withAlphaComponent(0.22).cgColor
        layer?.shadowColor = Theme.tint.cgColor
        layer?.shadowOpacity = 0.12
        layer?.shadowRadius = 10
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
        ])
    }
    required init?(coder: NSCoder) { fatalError("not used") }
}

/// A clickable tile used in galleries and the sidebar.
final class ClickView: NSView {
    var onClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
