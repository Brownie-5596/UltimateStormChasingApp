import AVFoundation

/// The installed speech voices, ranked so Storm Radio can pick the most natural one automatically.
enum VoiceCatalog {
    private static var cachedBest: AVSpeechSynthesisVoice??

    /// Voices that sound most natural, in order of preference when several Premium/Enhanced voices are installed.
    static let preferredNames = ["Ava", "Zoe", "Evan", "Nathan", "Joelle", "Noelle", "Tom", "Allison", "Susan", "Samantha"]

    static func isNovelty(_ v: AVSpeechSynthesisVoice) -> Bool {
        if v.voiceTraits.contains(.isNoveltyVoice) { return true }
        return v.identifier.contains("speech.synthesis.voice") || v.identifier.contains("eloquence")
    }

    static func isPersonal(_ v: AVSpeechSynthesisVoice) -> Bool { v.voiceTraits.contains(.isPersonalVoice) }

    /// English voices without the novelty ones (Bells, Bubbles, Zarvox...).
    static func englishVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") && !isNovelty($0) }
    }

    static func score(_ v: AVSpeechSynthesisVoice) -> Int {
        var s = 0
        switch v.quality {
        case .premium: s += 300
        case .enhanced: s += 200
        default: s += 100
        }
        if v.language == "en-US" { s += 20 } else if v.language.hasPrefix("en") { s += 10 }
        if let i = preferredNames.firstIndex(where: { v.name.hasPrefix($0) }) { s += preferredNames.count - i }
        if isPersonal(v) { s -= 500 } // only when chosen on purpose
        return s
    }

    /// The best installed voice (Premium > Enhanced > default; U.S. English first).
    static func best() -> AVSpeechSynthesisVoice? {
        if let c = cachedBest { return c }
        let v = englishVoices().max { score($0) < score($1) } ?? AVSpeechSynthesisVoice(language: "en-US")
        cachedBest = .some(v)
        return v
    }

    static func resetCache() { cachedBest = nil }

    static func voice(identifier: String) -> AVSpeechSynthesisVoice? {
        identifier.isEmpty ? best() : (AVSpeechSynthesisVoice(identifier: identifier) ?? best())
    }

    static func qualityLabel(_ v: AVSpeechSynthesisVoice) -> String {
        if isPersonal(v) { return "Personal Voice" }
        switch v.quality {
        case .premium: return "Premium"
        case .enhanced: return "Enhanced"
        default: return "Default"
        }
    }

    static func accent(_ language: String) -> String {
        switch language {
        case "en-US": return "U.S."
        case "en-GB": return "U.K."
        case "en-AU": return "Australia"
        case "en-IE": return "Ireland"
        case "en-ZA": return "South Africa"
        case "en-IN": return "India"
        case "en-CA": return "Canada"
        case "en-NZ": return "New Zealand"
        case "en-SC": return "Scotland"
        default: return language
        }
    }

    static func displayName(_ identifier: String, automatic: String = "Automatic") -> String {
        if identifier.isEmpty {
            return "\(automatic)" + (best().map { " (\($0.name), \(qualityLabel($0)))" } ?? "")
        }
        guard let v = AVSpeechSynthesisVoice(identifier: identifier) else { return "Not installed on this device" }
        return "\(v.name) (\(qualityLabel(v)), \(accent(v.language)))"
    }
}
