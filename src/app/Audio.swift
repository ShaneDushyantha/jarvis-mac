import AVFoundation
import AppKit
import Foundation

extension Notification.Name {
    /// Posted on the main thread whenever JARVIS starts making sound.
    /// userInfo["caption"] holds the spoken text when there is one.
    static let jarvisActivity = Notification.Name("JARVISActivity")
}

// MARK: - Assistant lifecycle events → prerecorded clips

final class EventEngine {
    static let shared = EventEngine()
    private var last: [String: Date] = [:]
    private var lastClip: [String: URL] = [:]

    /// `force` is used by previews: it skips every rule and the random gate.
    /// `summary` is the assistant's final reply, spoken after "complete".
    func handle(provider: String, event rawEvent: String, force: Bool = false, summary: String? = nil) {
        guard JARVIS.events.contains(rawEvent) else { Log.write("unknown event \(rawEvent)"); return }
        if !force && provider != "system" {
            switch rawEvent {
            case "complete": Stats.shared.record("\(provider)-complete")
            case "error", "api-error": Stats.shared.record("\(provider)-error")
            case "acknowledge": Stats.shared.record("\(provider)-prompt")
            default: break
            }
        }
        var event = rawEvent
        let s = Settings.shared
        if !force {
            if provider == "claude" && !s.bool("claudeEnabled") { return }
            if provider == "openai" && !s.bool("openAIEnabled") { return }
            if let why = QuietRules.reason() { Log.write("\(provider) \(event) skipped: \(why)"); return }
        }
        let now = Date()
        func since(_ key: String) -> TimeInterval { now.timeIntervalSince(last["\(provider)-\(key)"] ?? .distantPast) }
        func mark(_ key: String) { last["\(provider)-\(key)"] = now }

        if !force {
            switch event {
            case "acknowledge":
                let gap = since("prompt"); mark("prompt")
                if s.bool("spamDetection") && gap < s.double("spamThresholdSeconds") {
                    guard since("spam") >= s.double("spamCooldownSeconds") else { return }
                    mark("spam"); event = "spam"
                } else if Double.random(in: 0..<1) >= s.double("acknowledgementFrequency") {
                    return
                }
            case "error":
                guard since("error") >= s.double("errorCooldownSeconds") else { return }
                mark("error")
            case "subagent":
                guard since("subagent") >= s.double("subagentCooldownSeconds") else { return }
                mark("subagent")
            default: break
            }
        }
        guard let clip = pickClip(event) else { Log.write("no clips for \(event)"); return }

        // Spoken summary for tasks that took a while.
        if event == "complete", s.bool("speakSummaries"), let summary, let line = Summary.spoken(summary),
           force || since("prompt") >= s.double("summaryMinSeconds") {
            Speaker.shared.greet(clip: clip, then: line)
            return
        }
        Speaker.shared.playClip(clip, interrupt: s.bool("smartInterruptions"))
    }

    func pickClip(_ event: String) -> URL? {
        var clips: [URL] = []
        let packRoot = VoicePack.isActive ? Paths.voicePack : Paths.sounds
        for dir in [packRoot.appendingPathComponent(event, isDirectory: true),
                    Paths.customSounds.appendingPathComponent(event, isDirectory: true)] {
            clips += ((try? Paths.fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension.lowercased() == "wav" }
        }
        guard !clips.isEmpty else { return nil }
        let choices = clips.count > 1 ? clips.filter { $0 != lastClip[event] } : clips
        let pick = choices.randomElement()!
        lastClip[event] = pick
        return pick
    }

    static func clipCount() -> Int {
        JARVIS.events.reduce(0) { total, event in
            let dir = Paths.sounds.appendingPathComponent(event)
            let n = ((try? Paths.fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".wav") }.count
            return total + n
        }
    }
}

// MARK: - Turning an assistant reply into one speakable line

enum Summary {
    static func spoken(_ raw: String) -> String? {
        guard let line = speakable(raw, maxWords: 34, softLimit: 18) else { return nil }
        return "Done, \(Phrases.title). " + line
    }

    /// Plain spoken text from markdown-ish output, trimmed to a few sentences.
    static func speakable(_ raw: String, maxWords: Int = 60, softLimit: Int = 45) -> String? {
        var text = raw
        func replace(_ pattern: String, _ with: String, options: NSRegularExpression.Options = []) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            text = re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: with)
        }
        replace("```[\\s\\S]*?```", " ")                        // code blocks
        replace("`([^`]*)`", "$1")                               // inline code
        replace("!?\\[([^\\]]*)\\]\\([^)]*\\)", "$1")            // links and images
        replace("https?://\\S+", "")                             // bare URLs
        replace("^\\s*[#>|\\-*+]+\\s*", "", options: .anchorsMatchLines)   // headings, quotes, bullets, tables
        replace("[*_~#|]", "")                                   // emphasis
        replace("\\s*\\n+\\s*", ". ")
        replace("\\.\\s*\\.", ".")
        replace("\\s{2,}", " ")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        var words = 0
        var kept: [String] = []
        let sentences = text.components(separatedBy: CharacterSet(charactersIn: ".!?")).map { $0.trimmingCharacters(in: .whitespaces) }
        for sentence in sentences where !sentence.isEmpty {
            let count = sentence.split(separator: " ").count
            if words > 0 && words + count > maxWords - 4 { break }
            kept.append(sentence)
            words += count
            if words >= softLimit { break }
        }
        guard words >= 2 else { return nil }
        var line = kept.joined(separator: ". ")
        let tokens = line.split(separator: " ")
        if tokens.count > maxWords { line = tokens.prefix(maxWords).joined(separator: " ") }
        line = line.trimmingCharacters(in: .whitespaces)
        if let last = line.last, ".!?\"'”’".contains(last) { return line }
        return line + "."
    }
}

// MARK: - Playback of clips and dynamic speech

final class Speaker: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()

    static let greetingClips = ["session-start/02_session_start_2.wav",   // "Safety briefing prepared."
                                "session-start/05_session_start_5.wav",   // ready, not commenting on the hour
                                "api-error/02_input_16.wav"]              // "Standing by. The clock, however, is not."
    static func greetingClip() -> URL? {
        if VoicePack.isActive { return EventEngine.shared.pickClip("session-start") }
        let existing = greetingClips.map { Paths.sounds.appendingPathComponent($0) }.filter { Paths.fm.fileExists(atPath: $0.path) }
        return existing.randomElement() ?? EventEngine.shared.pickClip("session-start")
    }

    private var clipPlayers: [AVAudioPlayer] = []
    private var clipCompletions: [ObjectIdentifier: () -> Void] = [:]
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let pitch = AVAudioUnitTimePitch()
    private let eq = AVAudioUnitEQ(numberOfBands: 2)
    private var connectedFormat: AVAudioFormat?
    private let synthesizer = AVSpeechSynthesizer()
    private var generation = 0
    private var renderedPlaying = false
    private var tapLevel: Float = 0
    private(set) var lastVoiceResult = "Not tested yet"

    override init() {
        super.init()
        synthesizer.delegate = self
        engine.attach(node); engine.attach(pitch); engine.attach(eq)
        // Same character as the 2.x SoX chain: pitch -20 cents, bass +2 dB, treble +2 dB.
        pitch.pitch = -20
        eq.bands[0].filterType = .lowShelf;  eq.bands[0].frequency = 100;  eq.bands[0].gain = 2; eq.bands[0].bypass = false
        eq.bands[1].filterType = .highShelf; eq.bands[1].frequency = 3000; eq.bands[1].gain = 2; eq.bands[1].bypass = false
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.resetEngine("output device changed")   // reconnect on next use
        }
        // Sleep/wake: the audio hardware disappears while the Mac sleeps (and during
        // closed-lid "dark wakes"). Playing then made AVAudioPlayerNode throw an
        // Objective-C exception that Swift can't catch, and JARVIS vanished (3.5.0).
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.systemAsleep = true
            self?.resetEngine("system sleeping")
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.systemAsleep = false
            self?.audioSettleUntil = Date().addingTimeInterval(4)
            self?.resetEngine("system woke")
        }
    }

    /// True between willSleep and a full (user) wake. Dark wakes keep it true.
    private var systemAsleep = false
    /// Hold speech briefly after wake while CoreAudio brings the output device back.
    private var audioSettleUntil = Date.distantPast

    private func resetEngine(_ reason: String) {
        if engine.isRunning { node.stop() }
        engine.stop()
        renderedPlaying = false
        tapLevel = 0
        connectedFormat = nil
        Log.write("audio engine reset: \(reason)")
    }

    // MARK: State for the on-screen display

    var isActive: Bool {
        clipPlayers.contains { $0.isPlaying } || renderedPlaying || synthesizer.isSpeaking
    }

    /// 0…1 loudness of whatever is playing right now.
    var level: Float {
        var value: Float = 0
        for player in clipPlayers where player.isPlaying {
            player.updateMeters()
            let db = player.averagePower(forChannel: 0)
            value = max(value, pow(10, db / 20))
        }
        if renderedPlaying { value = max(value, tapLevel) }
        if synthesizer.isSpeaking { value = max(value, 0.25 + 0.2 * Float.random(in: 0...1)) }
        return min(1, value * 2.2)
    }

    private func announce(_ caption: String?) {
        var info: [String: Any] = [:]
        if let caption { info["caption"] = caption }
        NotificationCenter.default.post(name: .jarvisActivity, object: nil, userInfo: info)
    }

    // MARK: Clips (originals are only ever read, never modified)

    func playClip(_ url: URL, interrupt: Bool, completion: (() -> Void)? = nil) {
        if interrupt { stopClips() }
        // Phrases the user recorded with the JARVIS voice get the live voice treatment.
        if url.path.hasPrefix(Paths.customSounds.path) || url.path.hasPrefix(Paths.voicePack.path) {
            if playRendered(url, completion: { completion?() }) { announce(nil); return }
        }
        guard let player = try? AVAudioPlayer(contentsOf: url) else { completion?(); return }
        player.volume = Float(max(0, min(1, Settings.shared.double("soundtrackVolume"))))
        player.isMeteringEnabled = true
        player.delegate = self
        clipPlayers.append(player)
        if let completion { clipCompletions[ObjectIdentifier(player)] = completion }
        if player.play() { announce(nil) } else { finishClip(player) }
    }

    func stopClips() {
        let players = clipPlayers
        for player in players { player.stop(); finishClip(player) }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { self.finishClip(player) }
    }

    private func finishClip(_ player: AVAudioPlayer) {
        clipPlayers.removeAll { $0 === player }
        if let done = clipCompletions.removeValue(forKey: ObjectIdentifier(player)) { done() }
    }

    // MARK: Dynamic speech

    /// Speak live text with the Kokoro voice, falling back to the built-in Mac voice.
    func say(_ text: String) {
        generation += 1
        let token = generation
        stopSpeech()
        let out = Paths.tempWAV()
        KokoroRenderer.shared.render(text, to: out) { [weak self] ok in
            guard let self else { return }
            guard token == self.generation else { try? Paths.fm.removeItem(at: out); return }
            self.speakRendered(ok: ok, file: out, text: text)
        }
    }

    /// Play a prerecorded greeting while the live line renders, then speak it.
    func greet(clip: URL?, then text: String) {
        generation += 1
        let token = generation
        stopSpeech()
        guard let clip else { say(text); return }
        let out = Paths.tempWAV()
        var clipDone = false
        var renderResult: Bool?
        let proceed = { [weak self] in
            guard let self, clipDone, let ok = renderResult else { return }
            guard token == self.generation else { try? Paths.fm.removeItem(at: out); return }
            self.speakRendered(ok: ok, file: out, text: text)
        }
        playClip(clip, interrupt: true) { clipDone = true; proceed() }
        KokoroRenderer.shared.render(text, to: out) { ok in renderResult = ok; proceed() }
    }

    /// Render a line to a permanent file (for custom phrases).
    func render(_ text: String, to url: URL, voice: String? = nil, completion: @escaping (Bool) -> Void) {
        KokoroRenderer.shared.render(text, to: url, voice: voice, completion: completion)
    }

    func stopSpeech() {
        if engine.isRunning { node.stop() }
        renderedPlaying = false
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }

    func stopAll() { generation += 1; stopSpeech(); stopClips() }

    private func speakRendered(ok: Bool, file: URL, text: String) {
        if systemAsleep {   // lid closed / dark wake: nobody is listening, and no audio device
            try? Paths.fm.removeItem(at: file)
            Log.write("speech skipped: system asleep")
            return
        }
        let wait = audioSettleUntil.timeIntervalSinceNow
        if wait > 0 {
            let token = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self, token == self.generation else { try? Paths.fm.removeItem(at: file); return }
                self.speakRendered(ok: ok, file: file, text: text)
            }
            return
        }
        if ok && playRendered(file, completion: { try? Paths.fm.removeItem(at: file) }) {
            lastVoiceResult = "JARVIS voice working"
            announce(text)
            return
        }
        try? Paths.fm.removeItem(at: file)
        lastVoiceResult = "Using the built-in Mac voice (\(KokoroRenderer.shared.lastError ?? "JARVIS voice unavailable"))"
        systemSay(text)
        announce(text)
    }

    @discardableResult
    private func playRendered(_ url: URL, completion: @escaping () -> Void) -> Bool {
        guard let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil,
              let channels = buffer.floatChannelData else { return false }

        // Peak-normalise to -1 dBFS, then apply the user's voice level.
        let frames = Int(buffer.frameLength), count = Int(buffer.format.channelCount)
        var peak: Float = 0
        for c in 0..<count { for i in 0..<frames { peak = max(peak, abs(channels[c][i])) } }
        if peak > 0 {
            let targetDB = -1.0 + Settings.shared.double("dynamicVolumeDB")
            let gain = Float(pow(10.0, targetDB / 20.0)) / peak
            for c in 0..<count { for i in 0..<frames { channels[c][i] *= gain } }
        }

        let format = buffer.format
        if connectedFormat == nil || connectedFormat! != format || !engine.isRunning {
            engine.stop()
            eq.removeTap(onBus: 0)
            engine.connect(node, to: pitch, format: format)
            engine.connect(pitch, to: eq, format: format)
            engine.connect(eq, to: engine.mainMixerNode, format: format)
            eq.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] tapBuffer, _ in
                guard let data = tapBuffer.floatChannelData else { return }
                let n = Int(tapBuffer.frameLength)
                guard n > 0 else { return }
                var sum: Float = 0
                for i in 0..<n { sum += data[0][i] * data[0][i] }
                self?.tapLevel = sqrt(sum / Float(n))
            }
            connectedFormat = format
        }
        if !engine.isRunning {
            // No usable output device (asleep, mid device switch): don't even try.
            let out = engine.outputNode.outputFormat(forBus: 0)
            guard out.sampleRate > 0, out.channelCount > 0 else {
                Log.write("audio engine skipped: no output device"); connectedFormat = nil; return false
            }
            engine.prepare()
            do { try engine.start() } catch { Log.write("audio engine failed: \(error)"); connectedFormat = nil; return false }
        }
        // play() raises an uncatchable exception if the engine stopped or the node
        // lost its connection, so check both right before calling it.
        guard engine.isRunning, !engine.outputConnectionPoints(for: node, outputBus: 0).isEmpty else {
            Log.write("audio engine not ready; falling back")
            connectedFormat = nil
            return false
        }
        renderedPlaying = true
        let token = generation
        node.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                if self?.generation == token { self?.renderedPlaying = false; self?.tapLevel = 0 }
                completion()
            }
        }
        node.play()
        return true
    }

    private func systemSay(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(identifier: "com.apple.voice.enhanced.en-GB.Daniel")
            ?? AVSpeechSynthesisVoice(identifier: "com.apple.voice.compact.en-GB.Daniel")
            ?? AVSpeechSynthesisVoice(language: "en-GB")
        let level = pow(10.0, (Settings.shared.double("dynamicVolumeDB") + 4) / 20.0)
        utterance.volume = Float(max(0.1, min(1.0, level)))
        synthesizer.speak(utterance)
    }
}

// MARK: - Kokoro neural voice (bundled Python, kept warm, stopped when idle)

final class KokoroRenderer {
    static let shared = KokoroRenderer()

    private var process: Process?
    private var input: FileHandle?
    private var outputBuffer = Data()
    private var pending: [Int: (Bool) -> Void] = [:]
    private var queued: [Data] = []
    private var ready = false
    private var nextID = 1
    private var idleWork: DispatchWorkItem?
    private(set) var lastError: String?

    var isInstalled: Bool {
        Paths.fm.isExecutableFile(atPath: Paths.python.path)
            && Paths.fm.fileExists(atPath: Paths.kokoroModel.path)
            && Paths.fm.fileExists(atPath: Paths.kokoroServer.path)
    }

    /// Start the voice engine ahead of time so the first line is quick.
    func warmUp() { if isInstalled { startIfNeeded(); scheduleIdleStop() } }

    func render(_ text: String, to url: URL, voice: String? = nil, completion: @escaping (Bool) -> Void) {
        guard isInstalled else { lastError = "voice files missing"; completion(false); return }
        Paths.prepare()
        startIfNeeded()
        guard process != nil else { completion(false); return }
        let id = nextID; nextID += 1
        pending[id] = completion
        let request: [String: Any] = ["id": id, "text": text, "out": url.path, "lang": "en-gb",
                                      "voice": voice ?? Settings.shared.string("voice"),
                                      "speed": Settings.shared.double("dynamicSpeed")]
        guard var line = try? JSONSerialization.data(withJSONObject: request) else { pending[id] = nil; completion(false); return }
        line.append(0x0A)
        if ready { send(line) } else { queued.append(line) }
        // First start loads a 300 MB model, so allow a generous timeout.
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self] in
            if let done = self?.pending.removeValue(forKey: id) { self?.lastError = "voice timed out"; done(false) }
        }
        scheduleIdleStop()
    }

    func stop() {
        process?.terminate()
    }

    private func send(_ line: Data) {
        do { try input?.write(contentsOf: line) } catch { lastError = "voice engine stopped"; Log.write("kokoro write failed: \(error)") }
    }

    private func startIfNeeded() {
        if let p = process, p.isRunning { return }
        let p = Process()
        p.executableURL = Paths.python
        p.arguments = ["-I", "-B", Paths.kokoroServer.path, Paths.kokoroModel.path, Paths.kokoroVoices.path]
        p.environment = ["PYTHONDONTWRITEBYTECODE": "1", "PYTHONUNBUFFERED": "1", "HOME": Paths.home.path,
                         "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "TMPDIR": Paths.cache.path]
        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = errPipe
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            DispatchQueue.main.async { self?.consume(data) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty, let text = String(data: data, encoding: .utf8) {
                Log.write("voice: " + text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        p.terminationHandler = { [weak self] proc in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async { self?.didTerminate(proc) }
        }
        do {
            try p.run()
            process = p; input = inPipe.fileHandleForWriting; ready = false; outputBuffer = Data()
            Log.write("voice engine starting")
        } catch {
            lastError = "could not start voice engine"
            Log.write("voice engine failed to start: \(error)")
        }
    }

    private func consume(_ data: Data) {
        guard !data.isEmpty else { return }
        outputBuffer.append(data)
        while let newline = outputBuffer.firstIndex(of: 0x0A) {
            let line = outputBuffer.subdata(in: outputBuffer.startIndex..<newline)
            outputBuffer.removeSubrange(outputBuffer.startIndex...newline)
            guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if message["ready"] != nil {
                ready = true
                lastError = nil
                let lines = queued; queued.removeAll()
                lines.forEach(send)
            } else if let id = (message["id"] as? NSNumber)?.intValue, let done = pending.removeValue(forKey: id) {
                let ok = (message["ok"] as? NSNumber)?.boolValue ?? false
                if !ok { lastError = (message["error"] as? String) ?? "voice error" }
                done(ok)
            }
        }
    }

    private func didTerminate(_ proc: Process) {
        guard proc === process else { return }
        if proc.terminationStatus != 0 && proc.terminationReason != .uncaughtSignal { lastError = "voice engine exited (\(proc.terminationStatus))" }
        process = nil; input = nil; ready = false; queued.removeAll()
        let waiting = pending; pending.removeAll()
        waiting.values.forEach { $0(false) }
    }

    private func scheduleIdleStop() {
        idleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pending.isEmpty else { return }
            Log.write("voice engine idle; stopping")
            self.stop()
        }
        idleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 300, execute: work)
    }
}
