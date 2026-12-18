import AppKit

// MARK: - Styles and colours

enum HUDStyle: String, CaseIterable {
    case core = "Core"
    case holo = "Holo Ring"
    case orb = "Orb"
    case spectrum = "Spectrum"
    case pulse = "Pulse"
    case sentinel = "Sentinel"
    case globe = "Hologlobe"
    case image = "Your Image"

    var blurb: String {
        switch self {
        case .core: return "Segmented rings with orbiting satellites"
        case .holo: return "Holographic gauge with the JARVIS name"
        case .orb: return "Wireframe globe inside rippling sound rings"
        case .spectrum: return "Radial voice meter"
        case .pulse: return "Calm ripples, minimal"
        case .sentinel: return "Armoured helmet whose visor lights up as I speak"
        case .globe: return "Golden particle globe with orbiting data rings"
        case .image: return "Your own picture inside JARVIS rings; its bright parts glow as I speak"
        }
    }

    static var current: HUDStyle { HUDStyle(rawValue: Settings.shared.string("hudStyle")) ?? .core }
}

enum HUDTint: String, CaseIterable {
    case cyan = "Cyan"
    case ice = "Ice White"
    case emerald = "Emerald"
    case amber = "Amber"
    case crimson = "Crimson"

    var color: NSColor {
        switch self {
        case .cyan: return NSColor(calibratedRed: 0.29, green: 0.82, blue: 1.00, alpha: 1)
        case .ice: return NSColor(calibratedRed: 0.82, green: 0.92, blue: 1.00, alpha: 1)
        case .emerald: return NSColor(calibratedRed: 0.25, green: 0.95, blue: 0.62, alpha: 1)
        case .amber: return NSColor(calibratedRed: 1.00, green: 0.72, blue: 0.25, alpha: 1)
        case .crimson: return NSColor(calibratedRed: 1.00, green: 0.30, blue: 0.32, alpha: 1)
        }
    }
    /// Secondary accent used for small highlights.
    var accent: NSColor {
        switch self {
        case .amber, .crimson: return NSColor(calibratedRed: 0.29, green: 0.82, blue: 1.00, alpha: 1)
        default: return NSColor(calibratedRed: 1.00, green: 0.72, blue: 0.25, alpha: 1)
        }
    }
    /// Bright centre colour.
    var core: NSColor { color.blended(withFraction: 0.72, of: .white) ?? .white }

    static var current: HUDTint { HUDTint(rawValue: Settings.shared.string("hudTint")) ?? .cyan }
}

// MARK: - The floating display

/// Floats above every window and Space while JARVIS speaks, never takes focus,
/// and lets clicks pass straight through.
final class HUD {
    static let shared = HUD()

    private var panel: NSPanel?
    private let view = ReactorView(frame: NSRect(x: 0, y: 0, width: 300, height: 340))
    private var timer: Timer?
    private var silentSince: Date?
    private var bootUntil: Date?

    static let positions = ["Top Right", "Top Left", "Bottom Right", "Bottom Left", "Centre"]

    func start() {
        view.captionHeight = 58
        NotificationCenter.default.addObserver(forName: .jarvisActivity, object: nil, queue: .main) { [weak self] note in
            guard Settings.shared.bool("hudEnabled") else { return }
            let caption = note.userInfo?["caption"] as? String
            self?.show(caption: Settings.shared.bool("hudCaptions") ? caption : nil)
        }
        NotificationCenter.default.addObserver(forName: Settings.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.view.style = HUDStyle.current
            self.view.tint = HUDTint.current
            if self.panel?.isVisible == true { self.place() }
        }
    }

    /// Login animation: the rings power up and "ALL SYSTEMS ONLINE" appears.
    func boot() {
        guard Settings.shared.bool("hudEnabled") else { return }
        bootUntil = Date().addingTimeInterval(4.5)
        view.bootStart = Date()
        show(caption: "J.A.R.V.I.S.  ·  ALL SYSTEMS ONLINE")
    }

    func preview() {
        bootUntil = Date().addingTimeInterval(3.5)
        view.bootStart = Date()
        show(caption: "\(HUDStyle.current.rawValue) · \(HUDTint.current.rawValue)")
    }

    private func show(caption: String?) {
        if panel == nil { makePanel() }
        view.style = HUDStyle.current
        view.tint = HUDTint.current
        if let caption { view.caption = caption }
        silentSince = nil
        place()
        if panel?.isVisible != true {
            view.appear = 0
            panel?.alphaValue = 1
            panel?.orderFrontRegardless()
        }
        panel?.alphaValue = 1
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func tick() {
        let speaking = Speaker.shared.isActive
        let booting = (bootUntil ?? .distantPast) > Date()
        view.step(level: speaking ? Speaker.shared.level : (booting ? 0.35 : 0))

        if speaking || booting { silentSince = nil; panel?.alphaValue = 1; return }
        if silentSince == nil { silentSince = Date() }
        let quiet = Date().timeIntervalSince(silentSince!)
        if quiet > 0.9 {
            let fade = CGFloat(max(0, 1 - (quiet - 0.9) / 0.5))
            panel?.alphaValue = fade
            if fade <= 0 { hide() }
        }
    }

    private func hide() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil)
        view.caption = nil
        view.bootStart = nil
        bootUntil = nil
    }

    private func makePanel() {
        let p = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.contentView = view
        panel = p
    }

    private func place() {
        guard let panel, let screen = NSScreen.main else { return }
        let area = screen.visibleFrame, size = panel.frame.size, margin: CGFloat = 14
        var origin: NSPoint
        switch Settings.shared.string("hudPosition") {
        case "Top Left": origin = NSPoint(x: area.minX + margin, y: area.maxY - size.height - margin)
        case "Bottom Right": origin = NSPoint(x: area.maxX - size.width - margin, y: area.minY + margin)
        case "Bottom Left": origin = NSPoint(x: area.minX + margin, y: area.minY + margin)
        case "Centre": origin = NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        default: origin = NSPoint(x: area.maxX - size.width - margin, y: area.maxY - size.height - margin)
        }
        panel.setFrameOrigin(origin)
    }
}

// MARK: - Drawing

/// Draws one of the display styles. Used by the floating display, the
/// Settings header, the style gallery and the welcome screen.
final class ReactorView: NSView {
    var style: HUDStyle = .core { didSet { needsDisplay = true } }
    var tint: HUDTint = .cyan { didSet { needsDisplay = true } }
    var caption: String?
    var captionHeight: CGFloat = 0
    var bootStart: Date?
    var appear: CGFloat = 1
    var showsBackdrop = true
    /// Animate on its own (gallery, header). Reacts to JARVIS's voice when speaking.
    var autoAnimate = false { didSet { updateTimer() } }
    /// Off when drawing into an image (wallpaper) so the background stays.
    var clearsBackground = true

    private var phase: Double = Double.random(in: 0...6)
    private var level: CGFloat = 0
    private var bars = [CGFloat](repeating: 0, count: 64)
    private var timer: Timer?

    override var isFlipped: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTimer()
    }

    private func updateTimer() {
        timer?.invalidate(); timer = nil
        guard autoAnimate, window != nil else { return }
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let speaking = Speaker.shared.isActive
            let idle = 0.12 + 0.08 * sin(Date().timeIntervalSinceReferenceDate * 1.6)
            self.step(level: speaking ? Speaker.shared.level : Float(idle))
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Advance one frame.
    func step(level target: Float) {
        level += (CGFloat(target) - level) * 0.35
        appear = min(1, appear + 0.08)
        phase += 0.012 + Double(level) * 0.05
        for i in 0..<bars.count {
            let wave = abs(sin(Double(i) * 0.7 + phase * 3.1)) * 0.65 + 0.35
            let goal = level * CGFloat(wave) * CGFloat.random(in: 0.6...1.0)
            bars[i] += (goal - bars[i]) * 0.4
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if clearsBackground { ctx.clear(bounds) }
        let ease = 1 - pow(1 - appear, 3)
        let boot: CGFloat = bootStart.map { CGFloat(min(1, Date().timeIntervalSince($0) / 2.2)) } ?? 1
        let area = NSRect(x: 0, y: captionHeight, width: bounds.width, height: bounds.height - captionHeight)
        let center = CGPoint(x: area.midX, y: area.midY)
        let scale = min(area.width, area.height) / 260 * (0.84 + 0.16 * ease)
        let c = tint.color

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: (14 + 26 * level) * max(scale, 0.4), color: c.withAlphaComponent(0.9).cgColor)
        if showsBackdrop {
            let r = 120 * scale
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: [NSColor(calibratedRed: 0.03, green: 0.09, blue: 0.16, alpha: 0.75 * ease).cgColor,
                                               NSColor(calibratedRed: 0.01, green: 0.03, blue: 0.06, alpha: 0.0).cgColor] as CFArray,
                                      locations: [0.6, 1.0])!
            ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: r, options: [])
        }
        switch style {
        case .core: drawCore(ctx, center, scale, ease, boot)
        case .holo: drawHolo(ctx, center, scale, ease, boot)
        case .orb: drawOrb(ctx, center, scale, ease, boot)
        case .spectrum: drawSpectrum(ctx, center, scale, ease, boot)
        case .pulse: drawPulse(ctx, center, scale, ease, boot)
        case .sentinel: drawSentinel(ctx, center, scale, ease, boot)
        case .globe: drawGlobe(ctx, center, scale, ease, boot)
        case .image: drawImage(ctx, center, scale, ease, boot)
        }
        ctx.restoreGState()
        drawCaption(ease)
    }

    // MARK: Primitives

    private func ring(_ ctx: CGContext, _ center: CGPoint, _ radius: CGFloat, _ color: NSColor, _ width: CGFloat) {
        ctx.setLineWidth(width)
        ctx.setStrokeColor(color.cgColor)
        ctx.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private func arc(_ ctx: CGContext, _ center: CGPoint, _ radius: CGFloat, _ start: CGFloat, _ end: CGFloat,
                     _ color: NSColor, _ width: CGFloat, clockwise: Bool = false) {
        ctx.setLineWidth(width)
        ctx.setLineCap(.butt)
        ctx.setStrokeColor(color.cgColor)
        ctx.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: clockwise)
        ctx.strokePath()
    }

    private func dot(_ ctx: CGContext, _ p: CGPoint, _ radius: CGFloat, _ color: NSColor) {
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
    }

    private func glowCore(_ ctx: CGContext, _ center: CGPoint, _ radius: CGFloat, _ ease: CGFloat) {
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: [NSColor.white.withAlphaComponent(ease).cgColor,
                                           tint.core.withAlphaComponent(0.95 * ease).cgColor,
                                           tint.color.withAlphaComponent(0).cgColor] as CFArray,
                                  locations: [0, 0.55, 1])!
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius * 1.6, options: [])
    }

    private func point(_ center: CGPoint, _ radius: CGFloat, _ angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
    }

    // MARK: Styles

    private func drawCore(_ ctx: CGContext, _ center: CGPoint, _ s: CGFloat, _ ease: CGFloat, _ boot: CGFloat) {
        let c = tint.color, p = CGFloat(phase)
        for i in 0..<18 where CGFloat(i) / 18 <= boot {
            let start = p + CGFloat(i) * (2 * .pi / 18)
            arc(ctx, center, 100 * s, start, start + 0.23, c.withAlphaComponent((0.55 + 0.45 * level) * ease), 7 * s)
        }
        ctx.setLineWidth(1.5 * s)
        for i in 0..<60 where i % 3 != 0 {
            let a = -p * 1.6 + CGFloat(i) * (2 * .pi / 60)
            ctx.setStrokeColor(c.withAlphaComponent(0.45 * ease * boot).cgColor)
            ctx.move(to: point(center, 84 * s, a))
            ctx.addLine(to: point(center, (88 + 4 * level) * s, a))
            ctx.strokePath()
        }
        for i in 0..<24 {
            let start = p * 2 + CGFloat(i) * (2 * .pi / 24)
            arc(ctx, center, 72 * s, start, start + 0.15, c.withAlphaComponent(0.55 * ease), 2 * s)
        }
        let inner = (54 + 12 * level) * s
        ring(ctx, center, inner, c.withAlphaComponent(0.9 * ease), 3 * s)
        for k in 0..<3 {
            dot(ctx, point(center, inner, p * 2.2 + CGFloat(k) * 2 * .pi / 3), 4.5 * s, tint.core.withAlphaComponent(ease))
        }
        glowCore(ctx, center, (16 + 12 * level) * s, ease)
    }

    private func drawHolo(_ ctx: CGContext, _ center: CGPoint, _ s: CGFloat, _ ease: CGFloat, _ boot: CGFloat) {
        let c = tint.color, p = CGFloat(phase)
        ring(ctx, center, 112 * s, c.withAlphaComponent(0.8 * ease), 2 * s)
        for i in 0..<120 where CGFloat(i) / 120 <= boot {
            let a = CGFloat(i) * (2 * .pi / 120) - p * 0.15
            let length: CGFloat = (i % 5 == 0 ? 10 : 5) * s
            ctx.setLineWidth(1.4 * s)
            ctx.setStrokeColor(c.withAlphaComponent(0.6 * ease).cgColor)
            ctx.move(to: point(center, 104 * s, a))
            ctx.addLine(to: point(center, 104 * s - length, a))
            ctx.strokePath()
        }
        // The gauge band sweeps over the top and fills with the voice.
        let start: CGFloat = 200 * .pi / 180, sweep: CGFloat = 220 * .pi / 180
        arc(ctx, center, 84 * s, start, start - sweep, c.withAlphaComponent(0.22 * ease), 22 * s, clockwise: true)
        let filled = sweep * (0.25 + 0.75 * level) * boot
        arc(ctx, center, 84 * s, start, start - filled, c.withAlphaComponent(0.75 * ease), 22 * s, clockwise: true)
        for i in 0..<22 {
            let a = start - CGFloat(i) * sweep / 22
            ctx.setLineWidth(1 * s)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.35 * ease).cgColor)
            ctx.move(to: point(center, 73 * s, a)); ctx.addLine(to: point(center, 95 * s, a)); ctx.strokePath()
        }
        // Accent arc and indicator dots.
        let wobble = sin(p * 0.8) * 0.25
        arc(ctx, center, 64 * s, 2.5 + wobble, 3.45 + wobble, tint.accent.withAlphaComponent(ease), 4 * s)
        for k in 0..<5 {
            let lit = CGFloat(k) / 5 <= level + 0.2
            dot(ctx, point(center, 70 * s, (120 - CGFloat(k) * 10) * .pi / 180), 2.8 * s,
                tint.accent.withAlphaComponent((lit ? 1 : 0.3) * ease))
        }
        ring(ctx, center, 58 * s, c.withAlphaComponent(ease), 4 * s)
        ctx.setFillColor(NSColor(calibratedRed: 0.02, green: 0.07, blue: 0.12, alpha: 0.92 * ease).cgColor)
        ctx.fillEllipse(in: CGRect(x: center.x - 55 * s, y: center.y - 55 * s, width: 110 * s, height: 110 * s))
        // Name in the centre.
        let font = NSFont.systemFont(ofSize: 17 * s, weight: .heavy)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font, .kern: 1.2 * s,
            .foregroundColor: tint.core.withAlphaComponent((0.75 + 0.25 * level) * ease),
        ]
        let text = NSAttributedString(string: "J.A.R.V.I.S.", attributes: attrs)
        let size = text.size()
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 10 * s, color: c.cgColor)
        text.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
        ctx.restoreGState()
    }

    private func drawOrb(_ ctx: CGContext, _ center: CGPoint, _ s: CGFloat, _ ease: CGFloat, _ boot: CGFloat) {
        let c = tint.color, p = CGFloat(phase)
        let rings: [(CGFloat, CGFloat)] = [(108, 0.9), (97, 0.6), (87, 0.4)]
        for (k, entry) in rings.enumerated() {
            let (base, alpha) = entry
            let path = CGMutablePath()
            var t: CGFloat = 0
            while t <= 2 * .pi + 0.01 {
                let wave = sin(t * CGFloat(5 + k) + p * CGFloat(2 + k)) * (1.5 + 7 * level)
                let pt = point(center, (base + wave) * s * boot, t)
                if t == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                t += 0.05
            }
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setLineWidth(1.8 * s)
            ctx.setStrokeColor(c.withAlphaComponent(alpha * ease).cgColor)
            ctx.strokePath()
        }
        // Wireframe globe.
        let r = (46 + 8 * level) * s
        ctx.setLineWidth(1 * s)
        ctx.setStrokeColor(c.withAlphaComponent(0.55 * ease).cgColor)
        for lon in 0..<6 {
            let rx = abs(cos(p + CGFloat(lon) * .pi / 6)) * r
            ctx.strokeEllipse(in: CGRect(x: center.x - rx, y: center.y - r, width: rx * 2, height: r * 2))
        }
        for lat in [-60.0, -30.0, 0.0, 30.0, 60.0] {
            let y = center.y + r * CGFloat(sin(lat * .pi / 180))
            let half = r * CGFloat(cos(lat * .pi / 180))
            ctx.move(to: CGPoint(x: center.x - half, y: y)); ctx.addLine(to: CGPoint(x: center.x + half, y: y))
            ctx.strokePath()
        }
        ring(ctx, center, r, c.withAlphaComponent(0.95 * ease), 2 * s)
        glowCore(ctx, center, (6 + 10 * level) * s, ease * 0.8)
    }

    private func drawSpectrum(_ ctx: CGContext, _ center: CGPoint, _ s: CGFloat, _ ease: CGFloat, _ boot: CGFloat) {
        let c = tint.color, p = CGFloat(phase)
        ctx.setLineCap(.round)
        for i in 0..<bars.count where CGFloat(i) / CGFloat(bars.count) <= boot {
            let a = p * 0.3 + CGFloat(i) * (2 * .pi / CGFloat(bars.count))
            let v = max(0.04, bars[i])
            ctx.setLineWidth(3.6 * s)
            ctx.setStrokeColor(c.withAlphaComponent((0.5 + 0.5 * v) * ease).cgColor)
            ctx.move(to: point(center, 64 * s, a))
            ctx.addLine(to: point(center, (68 + v * 46) * s, a))
            ctx.strokePath()
        }
        ctx.setLineCap(.butt)
        ring(ctx, center, 56 * s, c.withAlphaComponent(0.9 * ease), 3 * s)
        ring(ctx, center, 116 * s, c.withAlphaComponent(0.25 * ease), 1 * s)
        glowCore(ctx, center, (14 + 14 * level) * s, ease)
    }

    private func drawPulse(_ ctx: CGContext, _ center: CGPoint, _ s: CGFloat, _ ease: CGFloat, _ boot: CGFloat) {
        let c = tint.color
        for k in 0..<3 {
            let t = CGFloat((phase * 0.8 + Double(k) / 3).truncatingRemainder(dividingBy: 1))
            ring(ctx, center, (34 + t * 84) * s * boot, c.withAlphaComponent((1 - t) * (0.25 + 0.75 * level) * ease), 3 * s)
        }
        ring(ctx, center, 34 * s, c.withAlphaComponent(ease), 3 * s)
        glowCore(ctx, center, (12 + 10 * level) * s, ease)
    }

    /// An original armoured helmet: one wide visor that glows, scans and
    /// brightens with the voice, plus a grille that lights like a level meter.
    private func drawSentinel(_ ctx: CGContext, _ center: CGPoint, _ s: CGFloat, _ ease: CGFloat, _ boot: CGFloat) {
        let k = s * 0.95
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: center.x + x * k, y: center.y - y * k) }
        func polygon(_ points: [CGPoint]) -> CGPath {
            let path = CGMutablePath()
            path.addLines(between: points)
            path.closeSubpath()
            return path
        }
        let c = tint.color
        let shell = polygon([p(-70, -20), p(-66, -62), p(-44, -92), p(0, -104), p(44, -92), p(66, -62), p(70, -20),
                             p(62, 30), p(44, 70), p(24, 88), p(-24, 88), p(-44, 70), p(-62, 30)])
        let face = polygon([p(-56, -30), p(-50, -70), p(0, -86), p(50, -70), p(56, -30), p(48, 24), p(30, 62),
                            p(14, 76), p(-14, 76), p(-30, 62), p(-48, 24)])

        // Shell with a soft metallic gradient.
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.addPath(shell)
        ctx.clip()
        let metal = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor(calibratedRed: 0.30, green: 0.34, blue: 0.40, alpha: ease).cgColor,
            NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.18, alpha: ease).cgColor] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(metal, start: p(0, -104), end: p(0, 88), options: [])
        ctx.addPath(face)
        ctx.setFillColor(NSColor(calibratedRed: 0.24, green: 0.28, blue: 0.33, alpha: 0.9 * ease).cgColor)
        ctx.fillPath()
        // Centre ridge and panel lines.
        ctx.addPath(polygon([p(-5, -86), p(5, -86), p(3, -38), p(-3, -38)]))
        ctx.setFillColor(NSColor(calibratedRed: 0.36, green: 0.41, blue: 0.48, alpha: ease).cgColor)
        ctx.fillPath()
        ctx.setStrokeColor(NSColor(calibratedRed: 0.08, green: 0.10, blue: 0.13, alpha: ease).cgColor)
        ctx.setLineWidth(1.6 * k)
        for side: CGFloat in [-1, 1] {
            ctx.move(to: p(side * 56, -30)); ctx.addLine(to: p(side * 36, 6)); ctx.addLine(to: p(side * 30, 62))
            ctx.move(to: p(side * 36, 6)); ctx.addLine(to: p(side * 14, 10))
        }
        ctx.strokePath()
        // Visor housing.
        ctx.addPath(polygon([p(-58, -36), p(58, -36), p(52, -16), p(-52, -16)]))
        ctx.setFillColor(NSColor(calibratedRed: 0.02, green: 0.04, blue: 0.07, alpha: ease).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Rim light.
        ctx.addPath(shell)
        ctx.setLineWidth(1.6 * k)
        ctx.setStrokeColor(c.withAlphaComponent((0.35 + 0.3 * level) * ease).cgColor)
        ctx.strokePath()

        // Glowing visor: powers on from the centre during boot, brightens with the voice.
        let reach = 54 * boot
        ctx.addPath(polygon([p(-reach, -33), p(reach, -33), p(reach * 0.91, -19), p(-reach * 0.91, -19)]))
        ctx.setFillColor(c.withAlphaComponent((0.45 + 0.55 * level) * ease).cgColor)
        ctx.fillPath()
        let sweep = CGFloat(sin(phase * 1.5)) * 42 * boot
        let spot = p(sweep, -26)
        let spotW = (14 + 10 * level) * k, spotH = 6 * k
        ctx.setFillColor(NSColor.white.withAlphaComponent((0.7 + 0.3 * level) * ease).cgColor)
        ctx.fillEllipse(in: CGRect(x: spot.x - spotW, y: spot.y - spotH, width: spotW * 2, height: spotH * 2))

        // Grille lights up like a level meter.
        ctx.setLineCap(.round)
        for (i, half) in [CGFloat(22), 16, 10].enumerated() {
            let lit = level > CGFloat(i) * 0.28 + 0.05
            ctx.setLineWidth(3 * k)
            ctx.setStrokeColor(c.withAlphaComponent((lit ? 0.95 : 0.15) * ease).cgColor)
            ctx.move(to: p(-half, 40 + CGFloat(i) * 8)); ctx.addLine(to: p(half, 40 + CGFloat(i) * 8))
            ctx.strokePath()
        }
        ctx.setLineCap(.butt)
    }

    // MARK: 3.5 styles

    /// Evenly spread points on a unit sphere (Fibonacci lattice).
    private static let spherePoints: [(Double, Double, Double)] = {
        let n = 320
        let golden = Double.pi * (3 - sqrt(5))
        return (0..<n).map { i in
            let y = 1 - 2 * (Double(i) + 0.5) / Double(n)
            let r = sqrt(1 - y * y)
            let t = golden * Double(i)
            return (cos(t) * r, y, sin(t) * r)
        }
    }()

    private func drawGlobe(_ ctx: CGContext, _ center: CGPoint, _ s: CGFloat, _ ease: CGFloat, _ boot: CGFloat) {
        let c = tint.color, p = phase
        let r = Double((70 + 10 * level) * s * boot)
        let tilt = 0.38, ct = cos(tilt), st = sin(tilt)
        func project(_ x: Double, _ y: Double, _ z: Double, spin: Double) -> (CGPoint, Double) {
            let x1 = x * cos(spin) + z * sin(spin), z1 = -x * sin(spin) + z * cos(spin)
            let y2 = y * ct - z1 * st, z2 = y * st + z1 * ct
            return (CGPoint(x: center.x + CGFloat(x1 * r), y: center.y + CGFloat(y2 * r)), z2)
        }
        // Meridians and parallels.
        ctx.setLineWidth(0.8 * s)
        for m in 0..<8 {
            let path = CGMutablePath()
            let lon = Double(m) * .pi / 8
            for k in 0...40 {
                let lat = -Double.pi / 2 + Double(k) * .pi / 40
                let (pt, _) = project(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon), spin: p * 0.6)
                if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            ctx.addPath(path)
        }
        for lat in stride(from: -60.0, through: 60.0, by: 30.0) {
            let path = CGMutablePath()
            let a = lat * .pi / 180
            for k in 0...48 {
                let lon = Double(k) * 2 * .pi / 48
                let (pt, _) = project(cos(a) * cos(lon), sin(a), cos(a) * sin(lon), spin: p * 0.6)
                if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            ctx.addPath(path)
        }
        ctx.setStrokeColor(c.withAlphaComponent(0.22 * ease).cgColor)
        ctx.strokePath()
        // Particles, brighter at the front (no shadow: hundreds of dots).
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        for (i, v) in ReactorView.spherePoints.enumerated() {
            let (pt, z) = project(v.0, v.1, v.2, spin: p * 0.6)
            let depth = CGFloat((z + 1) / 2)
            let flicker = CGFloat(0.6 + 0.4 * sin(Double(i) * 1.7 + p * 6))
            let size = (0.8 + 1.6 * depth + 1.2 * level * flicker) * s
            dot(ctx, pt, size, (depth > 0.5 ? tint.core : c).withAlphaComponent((0.2 + 0.8 * depth) * flicker * ease))
        }
        ctx.restoreGState()
        // Data streaks shoot out while speaking.
        ctx.setLineWidth(1.2 * s)
        for i in 0..<18 {
            let a = CGFloat(i) * (2 * .pi / 18) + CGFloat(p) * 0.4
            let len = CGFloat(r) * 0.25 * level * CGFloat(abs(sin(Double(i) * 2.3 + p * 4)))
            guard len > 1 else { continue }
            ctx.setStrokeColor(tint.core.withAlphaComponent(0.8 * ease).cgColor)
            ctx.move(to: point(center, CGFloat(r) + 6 * s, a))
            ctx.addLine(to: point(center, CGFloat(r) + 6 * s + len, a))
            ctx.strokePath()
        }
        // Two tilted orbit rings with travelling satellites.
        for (k, angle) in [0.5, -0.9].enumerated() {
            ctx.saveGState()
            ctx.translateBy(x: center.x, y: center.y)
            ctx.rotate(by: CGFloat(angle))
            let rx = CGFloat(r) * 1.42, ry = CGFloat(r) * 0.42
            ctx.setLineWidth(1.3 * s)
            ctx.setStrokeColor(c.withAlphaComponent(0.5 * ease).cgColor)
            ctx.strokeEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
            let t = CGFloat(p * (1.3 + Double(k) * 0.5))
            dot(ctx, CGPoint(x: cos(t) * rx, y: sin(t) * ry), (3 + 2 * level) * s, tint.core.withAlphaComponent(ease))
            ctx.restoreGState()
        }
        glowCore(ctx, center, (10 + 16 * level) * s, ease * 0.9)
    }

    private func drawImage(_ ctx: CGContext, _ center: CGPoint, _ s: CGFloat, _ ease: CGFloat, _ boot: CGFloat) {
        let c = tint.color, p = CGFloat(phase)
        // JARVIS frame: tick ring, sweeping arcs, voice ring.
        ctx.setLineWidth(1.3 * s)
        for i in 0..<90 where CGFloat(i) / 90 <= boot {
            let a = CGFloat(i) * (2 * .pi / 90) - p * 0.2
            ctx.setStrokeColor(c.withAlphaComponent((i % 3 == 0 ? 0.7 : 0.3) * ease).cgColor)
            ctx.move(to: point(center, 114 * s, a))
            ctx.addLine(to: point(center, (i % 3 == 0 ? 106 : 110) * s, a))
            ctx.strokePath()
        }
        for k in 0..<3 {
            let start = p * 0.9 + CGFloat(k) * 2 * .pi / 3
            arc(ctx, center, 100 * s, start, start + 1.1, c.withAlphaComponent(0.75 * ease), 3 * s)
        }
        arc(ctx, center, 94 * s, -p * 1.4, -p * 1.4 + 0.5 + 2.5 * level, tint.accent.withAlphaComponent(0.8 * ease), 2 * s)

        guard let art = HUDImage.shared.art else {
            ring(ctx, center, 70 * s, c.withAlphaComponent(0.6 * ease), 2 * s)
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11 * s, weight: .semibold),
                                                        .foregroundColor: tint.core.withAlphaComponent(ease)]
            let text = NSAttributedString(string: "CHOOSE AN IMAGE", attributes: attrs)
            let size = text.size()
            text.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
            return
        }
        let box = 172 * s * (0.94 + 0.06 * level)
        let w = CGFloat(art.width), h = CGFloat(art.height)
        let fit = box / max(w, h)
        let rect = CGRect(x: center.x - w * fit / 2, y: center.y - h * fit / 2, width: w * fit, height: h * fit)
        ctx.saveGState()
        if HUDImage.shared.clipCircle {
            ctx.addEllipse(in: CGRect(x: center.x - 88 * s, y: center.y - 88 * s, width: 176 * s, height: 176 * s))
            ctx.clip()
        }
        ctx.setAlpha(ease)
        ctx.draw(art, in: rect)
        ctx.restoreGState()
        // Bright parts (eyes, lights, cores) glow with the voice.
        if let glow = HUDImage.shared.glow, let bloom = HUDImage.shared.bloom {
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setBlendMode(.plusLighter)
            ctx.setAlpha((0.15 + 0.85 * level) * ease)
            ctx.draw(glow, in: rect)
            ctx.setAlpha((0.25 + 1.0 * level) * ease)
            ctx.draw(bloom, in: rect)
            ctx.restoreGState()
        }
        // Holographic scan line.
        let y = rect.minY + rect.height * CGFloat((sin(Double(p) * 1.2) + 1) / 2)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(c.withAlphaComponent(0.35 * ease).cgColor)
        ctx.setLineWidth(1.2 * s)
        ctx.move(to: CGPoint(x: rect.minX, y: y)); ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
        ctx.strokePath()
    }

    private func drawCaption(_ ease: CGFloat) {
        guard captionHeight > 0, let caption, !caption.isEmpty else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byWordWrapping
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.85)
        shadow.shadowBlurRadius = 5
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.96 * ease),
            .paragraphStyle: style,
            .shadow: shadow,
        ]
        let box = NSRect(x: 10, y: 2, width: bounds.width - 20, height: captionHeight - 4)
        let text = caption.count > 150 ? String(caption.prefix(147)) + "…" : caption
        (text as NSString).draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
    }
}
