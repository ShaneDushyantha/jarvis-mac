import AppKit
import ScreenSaver
import IOKit.ps

/// JARVIS screen saver. Self-contained: it runs inside Apple's screen saver
/// host, not inside JARVIS. JARVIS leaves a small JSON file next to it with the
/// chosen style, colour and a few lines of status (weather, next meeting).
@objc(JARVISSaverView)
final class JARVISSaverView: ScreenSaverView {
    private struct Config {
        var tint = NSColor(calibratedRed: 0.29, green: 0.82, blue: 1.00, alpha: 1)
        var globe = false
        var title = "J.A.R.V.I.S."
        var lines: [String] = []
        var name = ""
        var credit = "Developed by Shane D"
    }

    private var config = Config()
    private var phase = Double.random(in: 0...6)
    private var lastConfigRead = Date.distantPast
    private var lastBattery = Date.distantPast
    private var batteryText = ""

    private static let points: [(Double, Double, Double)] = {
        let n = 420, golden = Double.pi * (3 - sqrt(5))
        return (0..<n).map { i in
            let y = 1 - 2 * (Double(i) + 0.5) / Double(n)
            let r = sqrt(1 - y * y), t = golden * Double(i)
            return (cos(t) * r, y, sin(t) * r)
        }
    }()

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        animationTimeInterval = 1.0 / 30.0
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        animationTimeInterval = 1.0 / 30.0
    }

    override var hasConfigureSheet: Bool { false }
    override var configureSheet: NSWindow? { nil }

    override func animateOneFrame() {
        phase += 0.012
        if Date().timeIntervalSince(lastConfigRead) > 60 { readConfig() }
        if Date().timeIntervalSince(lastBattery) > 30 { readBattery() }
        needsDisplay = true
    }

    // MARK: Data

    private func readConfig() {
        lastConfigRead = Date()
        guard let home = getpwuid(getuid())?.pointee.pw_dir.map({ String(cString: $0) }) else { return }
        let url = URL(fileURLWithPath: home).appendingPathComponent("Library/Screen Savers/JARVIS-saver.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        var c = Config()
        if let rgb = json["tint"] as? [Double], rgb.count == 3 {
            c.tint = NSColor(calibratedRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1)
        }
        c.globe = (json["style"] as? String) == "Hologlobe"
        c.lines = (json["lines"] as? [String]) ?? []
        c.name = (json["name"] as? String) ?? ""
        c.credit = (json["credit"] as? String) ?? c.credit
        config = c
    }

    private func readBattery() {
        lastBattery = Date()
        batteryText = ""
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let cap = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let charging = (d[kIOPSIsChargingKey] as? Bool) == true
            batteryText = "POWER \(cap * 100 / max)%\(charging ? " · CHARGING" : "")"
        }
    }

    // MARK: Drawing

    override func draw(_ rect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let b = bounds
        let unit = min(b.width, b.height)
        let tint = config.tint
        let core = tint.blended(withFraction: 0.72, of: .white) ?? .white
        let space = CGColorSpaceCreateDeviceRGB()

        // Background: navy gradient, faint grid, centre glow.
        let bg = CGGradient(colorsSpace: space, colors: [NSColor(calibratedRed: 0.03, green: 0.06, blue: 0.11, alpha: 1).cgColor,
                                                         NSColor(calibratedRed: 0.005, green: 0.012, blue: 0.025, alpha: 1).cgColor] as CFArray,
                            locations: [0, 1])!
        ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: b.maxY), end: CGPoint(x: 0, y: 0), options: [])
        let step = max(18, unit / 30)
        ctx.setStrokeColor(tint.withAlphaComponent(0.035).cgColor)
        ctx.setLineWidth(1)
        var x: CGFloat = 0
        while x < b.width { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: b.height)); x += step }
        var y: CGFloat = 0
        while y < b.height { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: b.width, y: y)); y += step }
        ctx.strokePath()

        let breathe = CGFloat(0.5 + 0.5 * sin(phase * 2.2))
        let level = 0.15 + 0.2 * breathe
        let center = CGPoint(x: b.midX, y: b.midY + unit * 0.1)
        let glow = CGGradient(colorsSpace: space, colors: [tint.withAlphaComponent(0.16).cgColor, tint.withAlphaComponent(0).cgColor] as CFArray,
                              locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: unit * 0.55, options: [])

        let r = unit * 0.2
        drawFrameRings(ctx, center, r, tint)
        if config.globe { drawGlobe(ctx, center, r * 0.62, tint, core, level) } else { drawReactor(ctx, center, r * 0.75, tint, core, level) }

        // Clock and date under the reactor.
        let now = Date()
        let tf = DateFormatter(); tf.dateFormat = "HH:mm"
        let df = DateFormatter(); df.locale = Locale(identifier: "en_GB"); df.dateFormat = "EEEE d MMMM"
        let clockY = center.y - r * 1.5 - unit * 0.085 * 1.25
        text(tf.string(from: now), NSFont.monospacedDigitSystemFont(ofSize: unit * 0.085, weight: .ultraLight), .white, CGPoint(x: b.midX, y: clockY), center: true)
        text(df.string(from: now).uppercased(), NSFont.systemFont(ofSize: unit * 0.02, weight: .medium), NSColor.white.withAlphaComponent(0.6),
             CGPoint(x: b.midX, y: clockY - unit * 0.04), center: true, kern: unit * 0.004)

        // Corners.
        let m = unit * 0.045, small = max(9, unit * 0.016)
        text("J.A.R.V.I.S.", NSFont.systemFont(ofSize: small * 1.5, weight: .heavy), core, CGPoint(x: m, y: b.maxY - m - small * 1.5), kern: small * 0.25)
        text("STANDING BY  ·  ALL SYSTEMS NOMINAL", NSFont.monospacedSystemFont(ofSize: small, weight: .medium), tint,
             CGPoint(x: m, y: b.maxY - m - small * 3.3))
        var lines = config.lines
        if !batteryText.isEmpty { lines.append(batteryText) }
        for (i, line) in lines.prefix(4).enumerated() {
            text(line.uppercased(), NSFont.monospacedSystemFont(ofSize: small, weight: .regular), NSColor.white.withAlphaComponent(0.6),
                 CGPoint(x: m, y: m + CGFloat(lines.prefix(4).count - 1 - i) * small * 1.7))
        }
        if !config.name.isEmpty {
            let label = "SECURED FOR \(config.name.uppercased())"
            text(label, NSFont.monospacedSystemFont(ofSize: small, weight: .regular), NSColor.white.withAlphaComponent(0.45),
                 CGPoint(x: b.maxX - m, y: m), right: true)
        }
        text("\(config.credit.uppercased())  ·  FAN PROJECT", NSFont.monospacedSystemFont(ofSize: small, weight: .medium), tint.withAlphaComponent(0.7),
             CGPoint(x: b.maxX - m, y: b.maxY - m - small * 1.5), right: true)
        drawBrackets(ctx, b.insetBy(dx: m * 0.5, dy: m * 0.5), unit * 0.05, tint)
    }

    private func pt(_ c: CGPoint, _ r: CGFloat, _ a: CGFloat) -> CGPoint { CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r) }

    private func arc(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ a: CGFloat, _ b: CGFloat, _ color: NSColor, _ w: CGFloat) {
        ctx.setLineWidth(w); ctx.setStrokeColor(color.cgColor)
        ctx.addArc(center: c, radius: r, startAngle: a, endAngle: b, clockwise: false); ctx.strokePath()
    }

    private func drawFrameRings(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ tint: NSColor) {
        let p = CGFloat(phase)
        ctx.setLineWidth(max(1, r * 0.006))
        for i in 0..<180 {
            let a = CGFloat(i) * (2 * .pi / 180) + p * 0.05
            ctx.setStrokeColor(tint.withAlphaComponent(i % 5 == 0 ? 0.55 : 0.22).cgColor)
            ctx.move(to: pt(c, r * 1.32, a)); ctx.addLine(to: pt(c, r * (i % 5 == 0 ? 1.26 : 1.29), a)); ctx.strokePath()
        }
        for k in 0..<4 {
            let s = -p * 0.25 + CGFloat(k) * .pi / 2
            arc(ctx, c, r * 1.42, s, s + 0.9, tint.withAlphaComponent(0.45), max(1.5, r * 0.012))
        }
        arc(ctx, c, r * 1.18, p * 0.4, p * 0.4 + 2.2, tint.withAlphaComponent(0.25), max(1, r * 0.006))
    }

    private func drawReactor(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ tint: NSColor, _ core: NSColor, _ level: CGFloat) {
        let p = CGFloat(phase)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: r * 0.12, color: tint.withAlphaComponent(0.9).cgColor)
        for i in 0..<18 {
            let s = p + CGFloat(i) * (2 * .pi / 18)
            arc(ctx, c, r, s, s + 0.23, tint.withAlphaComponent(0.6 + 0.4 * level), r * 0.07)
        }
        for i in 0..<24 {
            let s = p * 2 + CGFloat(i) * (2 * .pi / 24)
            arc(ctx, c, r * 0.72, s, s + 0.15, tint.withAlphaComponent(0.55), r * 0.02)
        }
        let inner = r * (0.54 + 0.1 * level)
        ctx.setLineWidth(r * 0.03); ctx.setStrokeColor(tint.cgColor)
        ctx.strokeEllipse(in: CGRect(x: c.x - inner, y: c.y - inner, width: inner * 2, height: inner * 2))
        for k in 0..<3 {
            let d = pt(c, inner, p * 2.2 + CGFloat(k) * 2 * .pi / 3)
            ctx.setFillColor(core.cgColor)
            ctx.fillEllipse(in: CGRect(x: d.x - r * 0.045, y: d.y - r * 0.045, width: r * 0.09, height: r * 0.09))
        }
        ctx.restoreGState()
        coreGlow(ctx, c, r * (0.2 + 0.1 * level), tint, core)
    }

    private func drawGlobe(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ tint: NSColor, _ core: NSColor, _ level: CGFloat) {
        let spin = phase * 0.5, tilt = 0.38
        for (i, v) in JARVISSaverView.points.enumerated() {
            let x1 = v.0 * cos(spin) + v.2 * sin(spin), z1 = -v.0 * sin(spin) + v.2 * cos(spin)
            let y2 = v.1 * cos(tilt) - z1 * sin(tilt), z2 = v.1 * sin(tilt) + z1 * cos(tilt)
            let depth = CGFloat((z2 + 1) / 2)
            let flicker = CGFloat(0.6 + 0.4 * sin(Double(i) * 1.7 + phase * 5))
            let s = r * (0.006 + 0.014 * depth)
            let p = CGPoint(x: c.x + CGFloat(x1) * r, y: c.y + CGFloat(y2) * r)
            ctx.setFillColor((depth > 0.5 ? core : tint).withAlphaComponent((0.15 + 0.85 * depth) * flicker).cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - s, y: p.y - s, width: s * 2, height: s * 2))
        }
        for (k, angle) in [0.5, -0.9].enumerated() {
            ctx.saveGState()
            ctx.translateBy(x: c.x, y: c.y); ctx.rotate(by: CGFloat(angle))
            let rx = r * 1.42, ry = r * 0.42
            ctx.setLineWidth(max(1, r * 0.01)); ctx.setStrokeColor(tint.withAlphaComponent(0.5).cgColor)
            ctx.strokeEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
            let t = CGFloat(phase * (1.3 + Double(k) * 0.5))
            ctx.setFillColor(core.cgColor)
            ctx.fillEllipse(in: CGRect(x: cos(t) * rx - r * 0.03, y: sin(t) * ry - r * 0.03, width: r * 0.06, height: r * 0.06))
            ctx.restoreGState()
        }
        coreGlow(ctx, c, r * (0.12 + 0.08 * level), tint, core)
    }

    private func coreGlow(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ tint: NSColor, _ core: NSColor) {
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [NSColor.white.cgColor, core.withAlphaComponent(0.95).cgColor, tint.withAlphaComponent(0).cgColor] as CFArray,
                           locations: [0, 0.55, 1])!
        ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r * 1.6, options: [])
    }

    private func drawBrackets(_ ctx: CGContext, _ r: CGRect, _ len: CGFloat, _ tint: NSColor) {
        ctx.setStrokeColor(tint.withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(max(1, len * 0.04))
        for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0), (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] {
            ctx.move(to: CGPoint(x: x + CGFloat(dx) * len, y: y))
            ctx.addLine(to: CGPoint(x: x, y: y))
            ctx.addLine(to: CGPoint(x: x, y: y + CGFloat(dy) * len))
        }
        ctx.strokePath()
    }

    private func text(_ s: String, _ font: NSFont, _ color: NSColor, _ at: CGPoint, center: Bool = false, right: Bool = false, kern: CGFloat = 0) {
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern])
        let size = a.size()
        var p = at
        if center { p.x -= size.width / 2 }
        if right { p.x -= size.width }
        a.draw(at: p)
    }
}
