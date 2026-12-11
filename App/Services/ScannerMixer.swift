import AVFoundation
import MediaToolbox
import StormRadioCore

/// Loudness of one feed. The audio tap writes it on the audio thread; the mixer timer reads it on the main thread.
/// (A single aligned Float, so no lock is needed for a meter.)
final class LevelMeter {
    let level = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    let callbacks = UnsafeMutablePointer<Int>.allocate(capacity: 1)

    init() {
        level.initialize(to: 0)
        callbacks.initialize(to: 0)
    }

    deinit {
        level.deallocate()
        callbacks.deallocate()
    }
}

// Audio tap callbacks (plain C functions: they only use their parameters).
private let meterTapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, tapStorageOut in
    tapStorageOut.pointee = clientInfo
}

private let meterTapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    Unmanaged<LevelMeter>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private let meterTapProcess: MTAudioProcessingTapProcessCallback = { tap, numberFrames, _, bufferList, numberFramesOut, flagsOut in
    guard MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferList, flagsOut, nil, numberFramesOut) == noErr else { return }
    let meter = Unmanaged<LevelMeter>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    var loudest: Float = 0
    for buffer in UnsafeMutableAudioBufferListPointer(bufferList) {
        guard let data = buffer.mData else { continue }
        let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
        guard count > 0 else { continue }
        let samples = data.assumingMemoryBound(to: Float.self)
        var sum: Float = 0
        for i in 0..<count { sum += samples[i] * samples[i] }
        loudest = max(loudest, (sum / Float(count)).squareRoot())
    }
    meter.level.pointee = loudest
    meter.callbacks.pointee &+= 1
}

enum MeterTap {
    /// An audio mix that measures a feed's loudness into `meter`, or nil if this stream can't be measured.
    static func audioMix(for track: AVAssetTrack, meter: LevelMeter) -> AVAudioMix? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(meter).toOpaque(),
            init: meterTapInit,
            finalize: meterTapFinalize,
            prepare: nil,
            unprepare: nil,
            process: meterTapProcess)
        // The SDK hands the new tap back as an Unmanaged reference (create rule: we own it).
        var created: Unmanaged<MTAudioProcessingTap>?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &created)
        guard status == noErr, let tap = created?.takeRetainedValue() else {
            Unmanaged.passUnretained(meter).release()
            return nil
        }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        return mix
    }
}

/// One feed playing in the scanner mixer.
@MainActor
final class MixerChannel: Identifiable {
    /// The feed's link (also its identity).
    let id: String
    let name: String
    let categories: Set<FeedCategory>
    let player: AVPlayer
    let meter = LevelMeter()
    /// Stop listening at this time (nil = until you remove it).
    var until: Date?
    var muted = false
    /// Last time it had traffic.
    var lastTalk: Date = .distantPast
    /// Smoothed level for the meter bar (0–1).
    var level: Float = 0
    var failed: String?
    var observation: NSKeyValueObservation?
    /// Who's on the air per the stream's own "now playing" text (talkgroup / unit), when the feed sends it.
    var detail: String?
    /// The raw text last received (to ignore repeats).
    var rawLabel: String?
    var metadataListener: StreamMetadataListener?
    var metadataObservation: NSKeyValueObservation?

    init(id: String, name: String, player: AVPlayer, until: Date?) {
        self.id = id
        self.name = name
        self.categories = FeedCategory.of(name)
        self.player = player
        self.until = until
    }

    /// The tap is delivering audio, so talk-over can work for this feed.
    var metered: Bool { meter.callbacks.pointee > 0 }
    var talking: Bool { Date().timeIntervalSince(lastTalk) < 1.5 }
}

/// Receives a stream's timed metadata (Icecast "StreamTitle": the talkgroup / unit many scanner feeds send).
final class StreamMetadataListener: NSObject, AVPlayerItemMetadataOutputPushDelegate {
    private let onText: @MainActor (String) -> Void

    init(_ onText: @escaping @MainActor (String) -> Void) {
        self.onText = onText
    }

    func metadataOutput(_ output: AVPlayerItemMetadataOutput, didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                        from track: AVPlayerItemTrack?) {
        deliver(groups.flatMap { $0.items })
    }

    /// Passes on the first title-like item.
    func deliver(_ items: [AVMetadataItem]) {
        let titles = items.filter(Self.isTitle)
        guard !titles.isEmpty else { return }
        let handler = onText
        Task { @MainActor in
            for item in titles {
                if let text = try? await item.load(.stringValue), !text.isEmpty {
                    handler(text)
                    return
                }
            }
        }
    }

    static func isTitle(_ item: AVMetadataItem) -> Bool {
        if item.identifier == .icyMetadataStreamTitle || item.commonKey == .commonKeyTitle { return true }
        return (item.key as? String)?.lowercased() == "streamtitle"
    }
}

/// The scanner's "recent traffic": who talked, when, and on what talkgroup. Kept apart from `ScannerService` so a new
/// transmission only refreshes the views showing traffic, not the whole app.
@MainActor
final class ScannerActivity: ObservableObject {
    @Published private(set) var log: [TalkEntry] = []
    private var tracker = TalkTracker()

    /// Called on every mixer tick with the feeds' talking state.
    func tick(_ channels: [MixerChannel], now: Date) {
        var changed = false
        for ch in channels where ch.metered {
            if tracker.talking(ch.talking && !ch.muted, feedID: ch.id, feedName: ch.name, at: now, lastTalk: ch.lastTalk) { changed = true }
        }
        if changed { log = tracker.entries }
    }

    func label(_ text: String?, for ch: MixerChannel, now: Date) {
        if tracker.label(text, feedID: ch.id, feedName: ch.name, at: now) { log = tracker.entries }
    }

    /// The mixer paused: nothing is on the air any more.
    func paused(_ channels: [MixerChannel], now: Date) {
        var changed = false
        for ch in channels where tracker.talking(false, feedID: ch.id, feedName: ch.name, at: now, lastTalk: ch.lastTalk) { changed = true }
        if changed { log = tracker.entries }
    }

    func ended(_ ch: MixerChannel, now: Date) {
        if tracker.ended(feedID: ch.id, at: now) { log = tracker.entries }
    }

    func clear() {
        tracker = TalkTracker()
        log = []
    }
}
