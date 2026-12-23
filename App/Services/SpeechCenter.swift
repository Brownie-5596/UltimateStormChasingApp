import AVFoundation
import Combine
import StormRadioCore

/// The "radio": a priority queue of announcements that plays tones and speaks text,
/// lets urgent messages interrupt less important ones, and remembers the last thing it said.
@MainActor
final class SpeechCenter: NSObject, ObservableObject {
    @Published private(set) var current: Announcement?
    @Published private(set) var queue: [Announcement] = []
    @Published private(set) var lastSpoken: Announcement?
    @Published private(set) var history: [Announcement] = []

    var voice = VoiceSettings() { didSet { tones.customMaxSeconds = voice.customSoundMaxSeconds } }

    /// While reading a product with "tap a word to start", which text is being read and which word (offsets in that text).
    @Published private(set) var readingSourceID: String?
    @Published private(set) var readingHighlight: NSRange?

    private struct ReadingContext {
        var sourceID: String
        var baseOffset: Int
    }
    private var contexts: [String: ReadingContext] = [:]
    private var spokenLocation = 0
    var interrupts = InterruptSettings()
    var keepAlive = false { didSet { updateIdleAudio() } }

    /// Words to say differently (Settings › Voice › Pronunciations).
    var pronunciations: [Pronunciation] = []

    /// Set while scanner audio plays inside the app: the audio session then stays active and is never
    /// reconfigured (doing so would stop the scanner).
    var holdSession = false {
        didSet {
            guard holdSession != oldValue else { return }
            if holdSession { holdActiveSession() } else if current == nil && queue.isEmpty { updateIdleAudio() }
        }
    }

    /// Called with true when the radio starts talking and false once it's done (the scanner pauses meanwhile).
    var onActivityChanged: ((Bool) -> Void)?
    private var reportedActivity = false

    private func setActivity(_ on: Bool) {
        guard on != reportedActivity else { return }
        reportedActivity = on
        onActivityChanged?(on)
    }

    private let synth = AVSpeechSynthesizer()
    private let tones = TonePlayer()
    /// The current announcement is spoken one sentence per utterance; these are their start offsets in the rewritten text.
    private var utteranceBases: [ObjectIdentifier: Int] = [:]
    private var lastUtterance: AVSpeechUtterance?
    private var currentRewrite: SpeechRewrite?
    /// Voice to use for a specific announcement (voice previews).
    private var voiceOverrides: [String: String] = [:]
    private var gapTask: Task<Void, Never>?
    private var deactivateTask: Task<Void, Never>?
    private var sessionDucking = false

    override init() {
        super.init()
        synth.delegate = self
        synth.usesApplicationAudioSession = true
        NotificationCenter.default.addObserver(self, selector: #selector(handleInterruption(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil, queue: .main) { _ in
            VoiceCatalog.resetCache()
        }
    }

    /// Speaks a sample with a specific voice ("" = the automatic best voice).
    func preview(voiceIdentifier: String, text: String) {
        let a = Announcement(date: Date(), category: .system, title: "Voice preview", spokenText: text, notify: false)
        voiceOverrides[a.id] = voiceIdentifier
        speakNow(a)
    }

    var isBusy: Bool { current != nil }

    // MARK: Queue

    /// Adds an announcement. Silent / off modes are ignored here (they only go to the feed).
    /// Spec 12 hook: Radio additions sees every queued announcement first (gives driving alerts, fatigue checks and
    /// local reports their own type and settings, and applies quiet hours). Return nil to drop it. Not used for
    /// `speakNow` (things you asked for).
    var willEnqueue: (@MainActor (Announcement) -> Announcement?)?
    /// Spec 27 hook: a message that gives way asks here right before it starts, so it never says old numbers. Nil = not now.
    var willStart: (@MainActor (Announcement) -> Announcement?)?
    /// Goes up with every Stop, and with a Skip that wasn't for another message: whoever is still working out something to
    /// say checks it right before speaking (spec 27).
    private(set) var stops = 0
    /// Something other than a message that gives way is playing or waiting.
    var othersBusy: Bool { current.map { !$0.givesWay } ?? false || queue.contains { !$0.givesWay } }

    func enqueue(_ a: Announcement) {
        var a = a
        if let hook = willEnqueue {
            guard let routed = hook(a) else { return }
            a = routed
        }
        guard a.mode != .off, a.mode != .notifyOnly else { return }
        // Spec 27: anything stops the core check, which starts over after it.
        if let cur = current, cur.givesWay ? !a.givesWay : shouldInterrupt(cur, with: a) {
            interruptCurrent(requeue: cur.givesWay || interrupts.resumeInterrupted)
        }
        insert(a)
        // One that gives way doesn't cut short the pause before the next one either.
        if current == nil, !(a.givesWay && othersBusy) { playNext() }
    }

    /// Plays something right now because the user asked for it (buttons, "speak" in the feed).
    func speakNow(_ a: Announcement) {
        var item = a
        if item.mode == .off || item.mode == .notifyOnly || item.mode == .tone { item.mode = .speak }
        // Spec 27: said again because you asked, as it was. Warnings may still cut in.
        if item.givesWay { item.kind = nil; item.priority = 1 }
        if current != nil { interruptCurrent(requeue: true) }
        queue.insert(item, at: 0)
        playNext()
    }

    /// Reads `text` starting at a UTF-16 offset (from tapping a word), highlighting words as they're spoken.
    func read(text: String, from offset: Int, sourceID: String, title: String) {
        let ns = text as NSString
        let start = max(0, min(offset, ns.length))
        let spoken = Self.speakable(ns.substring(from: start))
        guard !spoken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // Tapping a new spot in the same text replaces that reading instead of queueing it.
        queue.removeAll { contexts[$0.id]?.sourceID == sourceID }
        if let cur = current, contexts[cur.id]?.sourceID == sourceID { interruptCurrent(requeue: false) }
        let a = Announcement(date: Date(), category: .system, title: title, spokenText: spoken, mode: .speak, priority: 5, notify: false)
        contexts[a.id] = ReadingContext(sourceID: sourceID, baseOffset: start)
        speakNow(a)
    }

    /// Makes product text read smoothly without changing its length (so highlights line up).
    static func speakable(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "...", with: ",  ")
            .replacingOccurrences(of: "&&", with: "  ")
            .replacingOccurrences(of: "$$", with: "  ")
    }

    func isReading(_ sourceID: String) -> Bool { readingSourceID == sourceID && current != nil }

    func repeatLast() {
        guard let last = lastSpoken else {
            speakNow(Announcement(date: Date(), category: .system, title: "Nothing to repeat", spokenText: "Nothing has been read yet.", notify: false))
            return
        }
        var again = last
        again.id = UUID().uuidString
        again.mode = .speak
        speakNow(again)
    }

    /// Stops talking and clears the queue.
    func stopAll() {
        stops += 1
        for a in queue { contexts[a.id] = nil }
        queue.removeAll()
        interruptCurrent(requeue: false)
        scheduleDeactivate()
    }

    /// Stops the current message and moves to the next one.
    func skip() {
        if current.map(\.givesWay) ?? true { stops += 1 }
        interruptCurrent(requeue: false)
        playNext()
    }

    /// Spec 27: the core check's voice was turned off.
    func stopGivingWay() {
        queue.removeAll(where: \.givesWay)
        if current?.givesWay == true { skip() }
    }

    func preview(tone: ToneID) {
        activateSession(duck: false)
        tones.play(tone, volume: voice.toneVolume) { [weak self] in self?.scheduleDeactivate() }
    }

    private func insert(_ a: Announcement) {
        queue.insert(a, at: Announcement.place(of: a, in: queue))
    }

    private func shouldInterrupt(_ cur: Announcement, with new: Announcement) -> Bool {
        guard interrupts.enabled, new.canInterrupt else { return false }
        return new.priority >= interrupts.minimumPriority && new.priority >= cur.priority + interrupts.minimumGap
    }

    private func interruptCurrent(requeue: Bool) {
        gapTask?.cancel()
        tones.stop()
        if var cur = current {
            let wasSpeaking = lastUtterance != nil
            current = nil
            lastUtterance = nil
            utteranceBases.removeAll()
            synth.stopSpeaking(at: .immediate)
            if requeue, cur.givesWay {
                insert(cur)
            } else if requeue {
                // Long readings resume where they were cut off; short alerts start over.
                let ns = cur.spokenText as NSString
                if wasSpeaking, spokenLocation > 0, spokenLocation < ns.length, contexts[cur.id] != nil || ns.length > 400 {
                    cur.spokenText = ns.substring(from: spokenLocation)
                    cur.mode = .speak
                    contexts[cur.id]?.baseOffset += spokenLocation
                }
                queue.insert(cur, at: 0)
            } else {
                contexts[cur.id] = nil
                voiceOverrides[cur.id] = nil
            }
            clearReading()
        }
        spokenLocation = 0
    }

    private func clearReading() {
        readingSourceID = nil
        readingHighlight = nil
    }

    private func playNext() {
        guard current == nil else { return }
        guard !queue.isEmpty else { scheduleDeactivate(); return }
        var a = queue.removeFirst()
        if a.givesWay, let willStart {
            guard let fresh = willStart(a) else { playNext(); return }
            a = fresh
        }
        current = a
        deactivateTask?.cancel()
        setActivity(true)
        activateSession(duck: true)
        if a.mode.playsTone && a.tone != .none {
            let id = a.id
            tones.play(a.tone, volume: voice.toneVolume) { [weak self] in
                guard let self, self.current?.id == id else { return }
                if a.mode.speaks { self.speak(a) } else { self.finishCurrent(spoken: false) }
            }
        } else if a.mode.speaks || a.mode == .tone {
            if a.mode.speaks { speak(a) } else { finishCurrent(spoken: false) }
        } else {
            finishCurrent(spoken: false)
        }
    }

    private static let productCategories: Set<AnnouncementCategory> = [.report, .md, .watch, .outlook, .afd]

    private func resolvedVoice(for a: Announcement) -> AVSpeechSynthesisVoice? {
        if let id = voiceOverrides[a.id] { return VoiceCatalog.voice(identifier: id) }
        let product = Self.productCategories.contains(a.category) || contexts[a.id] != nil
        let id = product && !voice.secondaryVoiceIdentifier.isEmpty ? voice.secondaryVoiceIdentifier : voice.voiceIdentifier
        return VoiceCatalog.voice(identifier: id)
    }

    /// Speaks one sentence at a time with a short pause between them, which sounds much less robotic.
    private func speak(_ a: Announcement) {
        spokenLocation = 0
        let reading = contexts[a.id]
        if let ctx = reading { readingSourceID = ctx.sourceID } else { clearReading() }
        var rules = SpeechRewriter.rules(for: pronunciations)
        if reading != nil && voice.expandJargon { rules += SpeechRewriter.jargon }
        let rewrite = SpeechRewriter.apply(a.spokenText, rules: rules)
        currentRewrite = rewrite
        let parts = SpeechRewriter.sentences(rewrite.text)
        guard !parts.isEmpty else { finishCurrent(spoken: false); return }
        let v = resolvedVoice(for: a)
        let override = voiceOverrides[a.id] != nil
        utteranceBases.removeAll()
        for (i, p) in parts.enumerated() {
            let u = AVSpeechUtterance(string: p.text)
            if voice.useSystemSpokenContent && !override {
                u.prefersAssistiveTechnologySettings = true
            } else {
                var rate = Float(voice.rate)
                if i == 0 && parts.count > 1 && voice.slowFirstSentence && reading == nil { rate *= 0.92 }
                u.rate = max(AVSpeechUtteranceMinimumSpeechRate, min(AVSpeechUtteranceMaximumSpeechRate, rate))
                u.pitchMultiplier = Float(max(0.5, min(2.0, voice.pitch)))
                u.volume = Float(max(0, min(1, voice.volume)))
                u.voice = v
            }
            u.postUtteranceDelay = i < parts.count - 1 ? max(0, voice.sentencePauseSeconds) : 0
            utteranceBases[ObjectIdentifier(u)] = p.offset
            lastUtterance = u
            synth.speak(u)
        }
    }

    fileprivate func utteranceFinished(_ u: AVSpeechUtterance) {
        guard u === lastUtterance else { return }
        finishCurrent(spoken: true)
    }

    fileprivate func willSpeak(_ range: NSRange, of u: AVSpeechUtterance) {
        guard let base = utteranceBases[ObjectIdentifier(u)], let cur = current else { return }
        let spoken = NSRange(location: base + range.location, length: range.length)
        let original = currentRewrite?.originalRange(spoken) ?? spoken
        spokenLocation = original.location
        if let ctx = contexts[cur.id] {
            readingHighlight = NSRange(location: ctx.baseOffset + original.location, length: original.length)
        }
    }

    private func finishCurrent(spoken: Bool) {
        if let cur = current { contexts[cur.id] = nil; voiceOverrides[cur.id] = nil }
        utteranceBases.removeAll()
        lastUtterance = nil
        currentRewrite = nil
        clearReading()
        spokenLocation = 0
        if let cur = current {
            if spoken {
                lastSpoken = cur
                history.insert(cur, at: 0)
                if history.count > 50 { history.removeLast() }
            }
        }
        current = nil
        gapTask?.cancel()
        let gap = voice.gapSeconds
        gapTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, gap) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.playNext()
        }
    }

    // MARK: Audio session

    private func holdActiveSession() {
        let s = AVAudioSession.sharedInstance()
        if s.category != .playback || !s.categoryOptions.contains(.mixWithOthers) {
            try? s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        }
        try? s.setActive(true)
        sessionDucking = false
    }

    private func activateSession(duck: Bool) {
        if holdSession {
            holdActiveSession()
            tones.restartIfNeeded()
            return
        }
        let s = AVAudioSession.sharedInstance()
        var opts: AVAudioSession.CategoryOptions = []
        if duck {
            if voice.duckOtherAudio { opts.insert(.duckOthers) }
            if voice.interruptSpokenAudio { opts.insert(.interruptSpokenAudioAndMixWithOthers) }
            if opts.isEmpty { opts.insert(.mixWithOthers) }
        } else {
            opts.insert(.mixWithOthers)
        }
        if sessionDucking != duck || s.category != .playback || s.categoryOptions != opts {
            // Ducking only takes effect when the session (re)activates, and deactivating requires audio I/O to be stopped.
            tones.pauseEngine()
            try? s.setActive(false, options: .notifyOthersOnDeactivation)
            do {
                try s.setCategory(.playback, mode: .voicePrompt, options: opts)
            } catch {
                print("Audio session category error: \(error)")
            }
            sessionDucking = duck
        }
        do {
            try s.setActive(true)
        } catch {
            print("Audio session activation error: \(error)")
        }
        tones.restartIfNeeded()
    }

    /// After speaking, release the ducking so music comes back up (but keep silent audio alive if enabled).
    private func scheduleDeactivate() {
        deactivateTask?.cancel()
        deactivateTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, !Task.isCancelled, self.current == nil, self.queue.isEmpty else { return }
            self.setActivity(false)
            self.updateIdleAudio()
        }
    }

    func updateIdleAudio() {
        guard current == nil else { return }
        if holdSession {
            holdActiveSession()
            return
        }
        let s = AVAudioSession.sharedInstance()
        tones.pauseEngine()
        try? s.setActive(false, options: .notifyOthersOnDeactivation)
        sessionDucking = false
        if keepAlive {
            try? s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? s.setActive(true)
            tones.startSilence()
        } else {
            tones.stopSilence()
        }
    }

    @objc private func handleInterruption(_ n: Notification) {
        guard let info = n.userInfo, let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        Task { @MainActor in
            if type == .ended {
                self.tones.restartIfNeeded()
                if self.keepAlive || self.holdSession { self.updateIdleAudio() }
                if self.current == nil { self.playNext() }
            }
        }
    }
}

extension SpeechCenter: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.utteranceFinished(utterance) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        Task { @MainActor in self.willSpeak(characterRange, of: utterance) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        // Cancellation only happens through interruptCurrent/stopAll, which already moved on.
    }
}
