import AppKit
import CoreImage
import ScreenSaver

// MARK: - "Your Image" HUD style

/// The user's own picture for the "Your Image" style. Its brightest parts
/// (eyes, lights, glowing cores) are extracted once so they can glow with the voice.
final class HUDImage {
    static let shared = HUDImage()
    static let file = Paths.support.appendingPathComponent("hud-image.png")

    private(set) var art: CGImage?
    private(set) var glow: CGImage?
    private(set) var bloom: CGImage?
    var clipCircle: Bool { Settings.shared.bool("hudImageCircle") }
    var exists: Bool { FileManager.default.fileExists(atPath: Self.file.path) }

    private init() { load() }

    func load() {
        art = nil; glow = nil; bloom = nil
        guard let source = CGImageSourceCreateWithURL(Self.file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        art = image
        let lights = Self.highlights(of: image)
        glow = lights.0
        bloom = lights.1
    }

    /// Copies the picture into JARVIS's folder as a PNG no larger than 1024 px.
    func choose(from url: URL) -> Bool {
        guard let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let scale = min(1, 1024 / Double(max(cg.width, cg.height)))
        let w = max(1, Int(Double(cg.width) * scale)), h = max(1, Int(Double(cg.height) * scale))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage(),
              let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) else { return false }
        Paths.prepare()
        do { try png.write(to: Self.file, options: .atomic) } catch { return false }
        load()
        NotificationCenter.default.post(name: Settings.changed, object: nil)
        return true
    }

    func remove() {
        try? FileManager.default.removeItem(at: Self.file)
        load()
        NotificationCenter.default.post(name: Settings.changed, object: nil)
    }

    /// Keeps only the bright pixels, plus a blurred copy for the bloom.
    private static func highlights(of image: CGImage) -> (CGImage?, CGImage?) {
        let w = image.width, h = image.height
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let made: CGImage? = pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: info) else { return nil }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let p = buffer.bindMemory(to: UInt8.self)
            var i = 0
            while i < w * h * 4 {
                let a = Double(p[i + 3])
                if a > 0 {
                    let r = Double(p[i]) / a, g = Double(p[i + 1]) / a, b = Double(p[i + 2]) / a
                    let lum = 0.299 * r + 0.587 * g + 0.114 * b
                    let t = max(0, min(1, (lum - 0.72) / 0.22))
                    let k = t * t * (3 - 2 * t)
                    p[i] = UInt8(Double(p[i]) * k); p[i + 1] = UInt8(Double(p[i + 1]) * k)
                    p[i + 2] = UInt8(Double(p[i + 2]) * k); p[i + 3] = UInt8(a * k)
                }
                i += 4
            }
            return ctx.makeImage()
        }
        guard let glow = made else { return (nil, nil) }
        let input = CIImage(cgImage: glow)
        let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: Double(max(w, h)) / 45).cropped(to: input.extent)
        let bloom = CIContext(options: nil).createCGImage(blurred, from: input.extent)
        return (glow, bloom)
    }
}

// MARK: - Shared HUD decoration

enum HoloDecor {
    /// Big rotating tick rings and arcs, drawn around a centre point.
    static func rings(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ tint: NSColor, _ phase: CGFloat) {
        func pt(_ radius: CGFloat, _ a: CGFloat) -> CGPoint { CGPoint(x: c.x + cos(a) * radius, y: c.y + sin(a) * radius) }
        ctx.setLineWidth(1)
        for i in 0..<240 {
            let a = CGFloat(i) * (2 * .pi / 240) + phase * 0.03
            ctx.setStrokeColor(tint.withAlphaComponent(i % 10 == 0 ? 0.5 : 0.16).cgColor)
            ctx.move(to: pt(r, a)); ctx.addLine(to: pt(r - (i % 10 == 0 ? 14 : 6), a)); ctx.strokePath()
        }
        for (k, radius) in [r * 1.12, r * 0.86].enumerated() {
            for j in 0..<3 {
                let s = (k == 0 ? -phase : phase) * 0.12 + CGFloat(j) * 2 * .pi / 3
                ctx.setLineWidth(k == 0 ? 2.5 : 1.5)
                ctx.setStrokeColor(tint.withAlphaComponent(k == 0 ? 0.35 : 0.22).cgColor)
                ctx.addArc(center: c, radius: radius, startAngle: s, endAngle: s + 1.2, clockwise: false)
                ctx.strokePath()
            }
        }
        ctx.setStrokeColor(tint.withAlphaComponent(0.08).cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: CGRect(x: c.x - r * 1.25, y: c.y - r * 1.25, width: r * 2.5, height: r * 2.5))
    }

    static func brackets(_ ctx: CGContext, _ rect: CGRect, _ len: CGFloat, _ tint: NSColor) {
        ctx.setStrokeColor(tint.withAlphaComponent(0.55).cgColor)
        ctx.setLineWidth(2)
        for (x, y, dx, dy) in [(rect.minX, rect.minY, 1.0, 1.0), (rect.maxX, rect.minY, -1.0, 1.0),
                               (rect.minX, rect.maxY, 1.0, -1.0), (rect.maxX, rect.maxY, -1.0, -1.0)] {
            ctx.move(to: CGPoint(x: x + CGFloat(dx) * len, y: y))
            ctx.addLine(to: CGPoint(x: x, y: y))
            ctx.addLine(to: CGPoint(x: x, y: y + CGFloat(dy) * len))
        }
        ctx.strokePath()
    }
}

/// Animated layer behind the dashboard: rings around the centre, corner brackets, edge scales.
final class HoloDecorView: NSView {
    var ringRadius: CGFloat = 300
    var ringCenterOffset: CGFloat = 0
    private var phase: CGFloat = 0
    private var timer: Timer?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate(); timer = nil
        guard window != nil else { return }
        let t = Timer(timeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            self?.phase += 0.05
            self?.needsDisplay = true
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let tint = Theme.tint
        let c = CGPoint(x: bounds.midX, y: bounds.midY + ringCenterOffset)
        HoloDecor.rings(ctx, c, ringRadius, tint, phase)
        HoloDecor.brackets(ctx, bounds.insetBy(dx: 22, dy: 22), 46, tint)
        // Edge scales.
        ctx.setStrokeColor(tint.withAlphaComponent(0.25).cgColor)
        ctx.setLineWidth(1)
        var y: CGFloat = bounds.midY - 160
        var i = 0
        while y <= bounds.midY + 160 {
            let len: CGFloat = i % 5 == 0 ? 14 : 6
            ctx.move(to: CGPoint(x: 30, y: y)); ctx.addLine(to: CGPoint(x: 30 + len, y: y))
            ctx.move(to: CGPoint(x: bounds.maxX - 30, y: y)); ctx.addLine(to: CGPoint(x: bounds.maxX - 30 - len, y: y))
            y += 8; i += 1
        }
        ctx.strokePath()
        // Scanning sweep line across the top bar.
        let sweep = (sin(phase * 0.4) + 1) / 2 * (bounds.width - 120) + 60
        ctx.setStrokeColor(tint.withAlphaComponent(0.45).cgColor)
        ctx.setLineWidth(2)
        ctx.move(to: CGPoint(x: sweep - 40, y: bounds.maxY - 60)); ctx.addLine(to: CGPoint(x: sweep + 40, y: bounds.maxY - 60))
        ctx.strokePath()
        ctx.setStrokeColor(tint.withAlphaComponent(0.12).cgColor)
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: 60, y: bounds.maxY - 60)); ctx.addLine(to: CGPoint(x: bounds.maxX - 60, y: bounds.maxY - 60))
        ctx.strokePath()
    }
}

/// Circular gauge used on the extra-monitor dashboard.
final class RingGauge: NSView {
    var title = ""
    var value: CGFloat = 0 { didSet { needsDisplay = true } }
    var text = "…" { didSet { needsDisplay = true } }
    var warnAbove: CGFloat = 2

    override var intrinsicContentSize: NSSize { NSSize(width: 150, height: 170) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let c = CGPoint(x: bounds.midX, y: bounds.maxY - 75)
        let r: CGFloat = 60
        let color = value > warnAbove ? NSColor.systemOrange : Theme.tint
        ctx.setLineWidth(9)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.08).cgColor)
        ctx.addArc(center: c, radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: false); ctx.strokePath()
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 12, color: color.cgColor)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineCap(.round)
        let v = max(0.01, min(1, value))
        ctx.addArc(center: c, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - v * 2 * .pi, clockwise: true); ctx.strokePath()
        ctx.restoreGState()
        ctx.setLineWidth(1)
        for i in 0..<36 {
            let a = CGFloat(i) * (2 * .pi / 36)
            ctx.setStrokeColor(color.withAlphaComponent(0.3).cgColor)
            ctx.move(to: CGPoint(x: c.x + cos(a) * (r - 14), y: c.y + sin(a) * (r - 14)))
            ctx.addLine(to: CGPoint(x: c.x + cos(a) * (r - 18), y: c.y + sin(a) * (r - 18)))
        }
        ctx.strokePath()
        let big = NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .light),
                                                                .foregroundColor: NSColor.white])
        let bs = big.size()
        big.draw(at: NSPoint(x: c.x - bs.width / 2, y: c.y - bs.height / 2))
        let label = NSAttributedString(string: title.uppercased(), attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .bold),
                                                                               .kern: 1.5, .foregroundColor: Theme.tint])
        let ls = label.size()
        label.draw(at: NSPoint(x: bounds.midX - ls.width / 2, y: 2))
    }
}

// MARK: - Lock-screen wallpaper

/// Renders a JARVIS wallpaper for each display. macOS shows the desktop picture
/// behind the login box, so it also becomes the lock screen.
enum JarvisWallpaper {
    static let folder = Paths.support.appendingPathComponent("wallpaper", isDirectory: true)
    private static var timer: Timer?

    static func start() {
        let refresh: (Notification) -> Void = { _ in if Settings.shared.bool("jarvisWallpaper") { apply() } }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: refresh)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: refresh)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            guard Settings.shared.bool("jarvisWallpaper") else { return }
            // New Spaces start with their own picture; reuse the last render.
            for screen in NSScreen.screens {
                if let url = latest(for: screen), NSWorkspace.shared.desktopImageURL(for: screen) != url { setPicture(url, screen) }
            }
        }
        let t = Timer(timeInterval: 30 * 60, repeats: true) { _ in if Settings.shared.bool("jarvisWallpaper") { apply() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if Settings.shared.bool("jarvisWallpaper") { apply() }
    }

    static func displayID(_ screen: NSScreen) -> String {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? "main"
    }

    /// Weather and the next meeting, for the corner text.
    static func infoLines(completion: @escaping ([String]) -> Void) {
        var lines: [String] = []
        if CalendarWatcher.shared.isAuthorized {
            let now = Date()
            if let next = CalendarWatcher.shared.events(from: now, to: now.addingTimeInterval(24 * 3600)).first {
                lines.append("NEXT  \(Phrases.time(next.startDate))  \(next.title ?? "Meeting")")
            }
        }
        Weather.fetch { w in
            if let w { lines.insert("\(w.place)  \(w.temperature)°  \(w.condition)", at: 0) }
            completion(lines)
        }
    }

    static func apply() {
        infoLines { lines in
            Paths.prepare()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var keep: Set<String> = []
            var previous = previousPictures()
            for screen in NSScreen.screens {
                guard let url = render(for: screen, lines: lines) else { continue }
                keep.insert(url.lastPathComponent)
                let id = displayID(screen)
                if let current = NSWorkspace.shared.desktopImageURL(for: screen),
                   !current.path.hasPrefix(folder.path), previous[id] == nil {
                    previous[id] = current.path
                }
                setPicture(url, screen)
            }
            savePrevious(previous)
            // Remove older renders (macOS caches pictures by file name, so each render gets a new one).
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(file) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
            }
        }
    }

    static func restore() {
        let previous = previousPictures()
        for screen in NSScreen.screens {
            if let path = previous[displayID(screen)], FileManager.default.fileExists(atPath: path) {
                setPicture(URL(fileURLWithPath: path), screen)
            }
        }
        savePrevious([:])
    }

    private static func setPicture(_ url: URL, _ screen: NSScreen) {
        try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [
            .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
            .allowClipping: true,
            .fillColor: NSColor.black,
        ])
    }

    private static func latest(for screen: NSScreen) -> URL? {
        let prefix = "jarvis-\(displayID(screen))-"
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix(prefix) }.sorted()
        return files.last.map { folder.appendingPathComponent($0) }
    }

    private static func previousPictures() -> [String: String] {
        guard let data = Settings.shared.string("previousWallpapers").data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return [:] }
        return dict
    }

    private static func savePrevious(_ dict: [String: String]) {
        let data = (try? JSONSerialization.data(withJSONObject: dict)) ?? Data("{}".utf8)
        let text = String(data: data, encoding: .utf8) ?? "{}"
        if text != Settings.shared.string("previousWallpapers") { Settings.shared.set("previousWallpapers", text) }
    }

    /// Draws the picture at the display's full resolution.
    static func render(for screen: NSScreen, lines: [String]) -> URL? {
        let size = screen.frame.size
        let scale = screen.backingScaleFactor
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let gc = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        draw(gc.cgContext, size: size, lines: lines)
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let url = folder.appendingPathComponent("jarvis-\(displayID(screen))-\(Int(Date().timeIntervalSince1970)).png")
        do { try png.write(to: url, options: .atomic) } catch { return nil }
        return url
    }

    static func draw(_ ctx: CGContext, size: CGSize, lines: [String]) {
        let tint = HUDTint.current
        let bounds = CGRect(origin: .zero, size: size)
        let unit = min(size.width, size.height)
        let space = CGColorSpaceCreateDeviceRGB()
        let bg = CGGradient(colorsSpace: space, colors: [NSColor(calibratedRed: 0.035, green: 0.07, blue: 0.13, alpha: 1).cgColor,
                                                         NSColor(calibratedRed: 0.005, green: 0.012, blue: 0.025, alpha: 1).cgColor] as CFArray,
                            locations: [0, 1])!
        ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: size.height), end: .zero, options: [])
        ctx.setStrokeColor(tint.color.withAlphaComponent(0.04).cgColor)
        ctx.setLineWidth(1)
        let step = unit / 30
        var x: CGFloat = 0
        while x < size.width { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: size.height)); x += step }
        var y: CGFloat = 0
        while y < size.height { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: size.width, y: y)); y += step }
        ctx.strokePath()

        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let glow = CGGradient(colorsSpace: space, colors: [tint.color.withAlphaComponent(0.18).cgColor, tint.color.withAlphaComponent(0).cgColor] as CFArray,
                              locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: unit * 0.6, options: [])
        HoloDecor.rings(ctx, center, unit * 0.24, tint.color, 0)
        HoloDecor.brackets(ctx, bounds.insetBy(dx: unit * 0.03, dy: unit * 0.03), unit * 0.05, tint.color)

        let side = unit * 0.38
        let reactor = ReactorView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        reactor.style = HUDStyle.current
        reactor.tint = tint
        reactor.clearsBackground = false
        for _ in 0..<20 { reactor.step(level: 0.3) }
        ctx.saveGState()
        ctx.translateBy(x: center.x - side / 2, y: center.y - side / 2)
        reactor.draw(reactor.bounds)
        ctx.restoreGState()

        func text(_ s: String, _ font: NSFont, _ color: NSColor, _ p: CGPoint, right: Bool = false, kern: CGFloat = 0) {
            let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern])
            var at = p
            if right { at.x -= a.size().width }
            a.draw(at: at)
        }
        // The lock screen zooms the picture and crops the sides, so text stays inside a safe area.
        let small = max(11, unit * 0.014)
        let mx = size.width * 0.14, my = size.height * 0.1
        text("J.A.R.V.I.S.", .systemFont(ofSize: small * 1.8, weight: .heavy), tint.core, CGPoint(x: mx, y: my + small * 2.2 * CGFloat(lines.count) + small * 1.4), kern: small * 0.3)
        text("SYSTEM SECURED", .monospacedSystemFont(ofSize: small, weight: .medium), tint.color, CGPoint(x: mx, y: my + small * 2.2 * CGFloat(lines.count)))
        for (i, line) in lines.enumerated() {
            text(line.uppercased(), .monospacedSystemFont(ofSize: small, weight: .regular), NSColor.white.withAlphaComponent(0.6),
                 CGPoint(x: mx, y: my + small * 2.2 * CGFloat(lines.count - 1 - i)))
        }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "EEE d MMM · HH:mm"
        text("UPDATED \(f.string(from: Date()).uppercased())", .monospacedSystemFont(ofSize: small * 0.85, weight: .regular),
             NSColor.white.withAlphaComponent(0.35), CGPoint(x: size.width - mx, y: my), right: true)
        text("\(JARVIS.credit.uppercased())  ·  FAN PROJECT", .monospacedSystemFont(ofSize: small * 0.85, weight: .medium),
             tint.color.withAlphaComponent(0.7), CGPoint(x: size.width - mx, y: my + small * 1.6), right: true)
    }
}

// MARK: - Screen saver

enum JarvisScreenSaver {
    static let folder = Paths.home.appendingPathComponent("Library/Screen Savers", isDirectory: true)
    static var installedURL: URL { folder.appendingPathComponent("JARVIS.saver") }
    static var bundledURL: URL? { Bundle.main.url(forResource: "JARVIS", withExtension: "saver") }
    static var configURL: URL { folder.appendingPathComponent("JARVIS-saver.json") }
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: installedURL.path) }
    private static var timer: Timer?

    static func start() {
        // Keep an installed copy current after JARVIS updates.
        if isInstalled, let bundled = bundledURL,
           Bundle(url: bundled)?.infoDictionary?["CFBundleVersion"] as? String != Bundle(url: installedURL)?.infoDictionary?["CFBundleVersion"] as? String {
            _ = install()
        }
        writeConfig()
        NotificationCenter.default.addObserver(forName: Settings.changed, object: nil, queue: .main) { _ in writeConfig() }
        let t = Timer(timeInterval: 15 * 60, repeats: true) { _ in writeConfig() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    @discardableResult
    static func install() -> Bool {
        guard let bundled = bundledURL else { return false }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fm.removeItem(at: installedURL)
        do { try fm.copyItem(at: bundled, to: installedURL) } catch { return false }
        writeConfig()
        return true
    }

    static func uninstall() {
        try? FileManager.default.removeItem(at: installedURL)
        try? FileManager.default.removeItem(at: configURL)
    }

    /// Style, colour and a few status lines for the screen saver to show.
    static func writeConfig() {
        guard isInstalled else { return }
        JarvisWallpaper.infoLines { lines in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            HUDTint.current.color.usingColorSpace(.deviceRGB)?.getRed(&r, green: &g, blue: &b, alpha: &a)
            let first = NSFullUserName().components(separatedBy: " ").first ?? ""
            let json: [String: Any] = ["tint": [Double(r), Double(g), Double(b)], "style": HUDStyle.current.rawValue,
                                       "lines": lines, "name": first, "credit": JARVIS.credit]
            if let data = try? JSONSerialization.data(withJSONObject: json) { try? data.write(to: configURL, options: .atomic) }
        }
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    /// True when macOS has JARVIS chosen as the screen saver (macOS 14+ keeps the choice in the wallpaper store).
    static var isSelected: Bool {
        let store = Paths.home.appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
        guard let data = try? Data(contentsOf: store) else { return false }
        return data.range(of: Data("JARVIS.saver".utf8)) != nil
    }

    private static var previewPanels: [KeyPanel] = []
    private static var previewMonitor: Any?

    /// Plays the JARVIS screen saver itself, full screen on every display, until a key or click.
    static func preview() {
        closePreview()
        guard let url = isInstalled ? installedURL : bundledURL, let bundle = Bundle(url: url),
              bundle.isLoaded || bundle.load(), let saverClass = bundle.principalClass as? ScreenSaverView.Type else { return }
        for screen in NSScreen.screens {
            let panel = KeyPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.setFrame(screen.frame, display: false)
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            panel.onCancel = { closePreview() }
            guard let view = saverClass.init(frame: NSRect(origin: .zero, size: screen.frame.size), isPreview: false) else { continue }
            panel.contentView = view
            panel.orderFrontRegardless()
            view.startAnimation()
            previewPanels.append(panel)
        }
        previewPanels.first?.makeKey()
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.setHiddenUntilMouseMoves(true)
        // Like the real thing: any key or click ends it (after a short grace period).
        let started = Date()
        previewMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { event in
            guard Date().timeIntervalSince(started) > 0.8 else { return event }
            closePreview()
            return nil
        }
    }

    static func closePreview() {
        if let previewMonitor { NSEvent.removeMonitor(previewMonitor) }
        previewMonitor = nil
        for panel in previewPanels {
            (panel.contentView as? ScreenSaverView)?.stopAnimation()
            panel.orderOut(nil)
        }
        previewPanels = []
    }
}
