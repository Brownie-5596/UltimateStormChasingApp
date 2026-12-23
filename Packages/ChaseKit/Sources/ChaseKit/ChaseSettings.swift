import Foundation
import StormRadioCore

/// A module's own settings, stored inside `ChaseSettings.modules[moduleID]`.
///
/// Read with `chaseSettings.module(MySettings.self)` and write with `chaseSettings.setModule(value)`. Reading merges
/// the stored JSON onto `defaults`, so settings added later get their default value and old files keep working.
public protocol ModuleSettings: Codable, Equatable, Sendable {
    /// The module's id (same as its `ModuleManifest.id`).
    static var moduleID: String { get }
    static var defaults: Self { get }
}

/// The shared GPS track.
public struct TrackSettings: Codable, Hashable, Sendable {
    /// Save GPS points while the app gets location (it does while monitoring is on).
    public var recording: Bool
    /// Keep at most one point every this many seconds…
    public var minSeconds: Double
    /// …unless you moved at least this far (meters). While parked, one point a minute is kept.
    public var minMeters: Double
    /// Ignore fixes worse than this (meters).
    public var maxAccuracyMeters: Double
    /// Delete track days older than this (0 = keep forever).
    public var keepDays: Int

    public init(recording: Bool = true, minSeconds: Double = 5, minMeters: Double = 30, maxAccuracyMeters: Double = 100, keepDays: Int = 0) {
        self.recording = recording
        self.minSeconds = minSeconds
        self.minMeters = minMeters
        self.maxAccuracyMeters = maxAccuracyMeters
        self.keepDays = keepDays
    }
}

/// Where the background engine (spec 05) publishes its feeds.
public struct RemoteFeedSettings: Codable, Hashable, Sendable {
    /// Base address of the feeds (empty = not set up). Not committed anywhere: typed in on the device.
    public var baseURL: String
    public var pollSeconds: Int
    /// While chasing, tell the engine roughly where you are (rounded to about half a mile), so it watches the sources
    /// around you and ahead of you. Only ever sent to your own engine, with its app key.
    public var sharePosition: Bool
    /// ntfy server for the backup topic, used when the PC can't be reached. The app key and the topic name aren't
    /// settings: they stay in the Keychain so they're never in an exported file.
    public var ntfyServer: String

    public init(baseURL: String = "", pollSeconds: Int = 120, sharePosition: Bool = true, ntfyServer: String = "https://ntfy.sh") {
        self.baseURL = baseURL
        self.pollSeconds = pollSeconds
        self.sharePosition = sharePosition
        self.ntfyServer = ntfyServer
    }
}

/// Shared display options for every module.
public struct ChaseDisplaySettings: Codable, Hashable, Sendable {
    /// Big-text, glanceable layout for use while driving. The app raises Dynamic Type to accessibility sizes;
    /// modules should also show fewer, bigger things when it's on.
    public var glanceMode: Bool

    public init(glanceMode: Bool = false) {
        self.glanceMode = glanceMode
    }
}

/// Downloads for offline use.
public struct OfflineSettings: Codable, Hashable, Sendable {
    /// Big downloads (map files) only on Wi-Fi. Note: the iPad on the phone's hotspot counts as Wi-Fi but iOS marks
    /// it "expensive", which the app treats as cellular.
    public var wifiOnly: Bool

    public init(wifiOnly: Bool = true) {
        self.wifiOnly = wifiOnly
    }
}

/// Settings for everything that isn't the radio. Stored next to the radio's settings (`chase-settings.json` beside
/// `settings.json`), always decoded through `ChaseSettingsIO.decode` (merge onto defaults).
public struct ChaseSettings: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var track: TrackSettings
    public var remoteFeeds: RemoteFeedSettings
    public var display: ChaseDisplaySettings
    public var offline: OfflineSettings
    /// Each module's settings by module id (see `ModuleSettings`).
    public var modules: [String: JSONValue]

    public init(schemaVersion: Int = ChaseSettings.currentSchemaVersion, track: TrackSettings = TrackSettings(),
                remoteFeeds: RemoteFeedSettings = RemoteFeedSettings(), display: ChaseDisplaySettings = ChaseDisplaySettings(),
                offline: OfflineSettings = OfflineSettings(), modules: [String: JSONValue] = [:]) {
        self.schemaVersion = schemaVersion
        self.track = track
        self.remoteFeeds = remoteFeeds
        self.display = display
        self.offline = offline
        self.modules = modules
    }

    public static var defaults: ChaseSettings { ChaseSettings() }

    /// A module's settings: what's stored, merged onto the module's defaults. Never fails (falls back to defaults).
    public func module<T: ModuleSettings>(_ type: T.Type) -> T {
        guard let stored = modules[T.moduleID], let base = try? JSONValue.from(T.defaults) else { return T.defaults }
        return (try? base.merged(with: stored).decode(T.self)) ?? T.defaults
    }

    public mutating func setModule<T: ModuleSettings>(_ value: T) {
        modules[T.moduleID] = try? JSONValue.from(value)
    }
}

/// What an imported file turned out to be.
public enum SettingsFileKind: String, Sendable {
    /// A Storm Radio export (or one profile): radio settings only.
    case stormRadio
    /// An Ultimate Chase export: radio + chase settings.
    case bundle
    /// Only `chase-settings.json`.
    case chaseOnly
}

public struct ImportedSettings: Sendable {
    public var kind: SettingsFileKind
    /// Radio settings (Storm Radio's `AppSettings`). `nil` for a chase-only file.
    public var radio: AppSettings?
    /// Chase settings. `nil` for a Storm Radio file (keep the current ones).
    public var chase: ChaseSettings?

    public init(kind: SettingsFileKind, radio: AppSettings?, chase: ChaseSettings?) {
        self.kind = kind
        self.radio = radio
        self.chase = chase
    }
}

/// Reading and writing chase settings, and the combined export file.
public enum ChaseSettingsIO {
    public static let bundleFormat = "ultimate-chase-settings"
    public static let bundleVersion = 1

    public enum ImportError: LocalizedError, Equatable {
        case notJSON
        case unknown
        case invalid(String)

        public var errorDescription: String? {
            switch self {
            case .notJSON: return "The file is not a settings file (not valid JSON)."
            case .unknown: return "The file isn't an Ultimate Chase or Storm Radio settings file."
            case .invalid(let why): return "The settings file could not be read: \(why)"
            }
        }
    }

    public static func encode(_ settings: ChaseSettings) throws -> Data {
        try JSONEncoder.chaseKit.encode(settings)
    }

    /// Lenient decode: anything missing is filled in from the defaults.
    public static func decode(_ data: Data) throws -> ChaseSettings {
        guard let value = try? JSONDecoder.chaseKit.decode(JSONValue.self, from: data), value.objectValue != nil else {
            throw ImportError.notJSON
        }
        return try decode(value)
    }

    static func decode(_ value: JSONValue) throws -> ChaseSettings {
        let base = try JSONValue.from(ChaseSettings.defaults)
        do {
            var s = try base.merged(with: value).decode(ChaseSettings.self)
            s.schemaVersion = ChaseSettings.currentSchemaVersion
            return s
        } catch {
            throw ImportError.invalid(String(describing: error))
        }
    }

    /// The combined export: `{"format": "ultimate-chase-settings", "version": 1, "radio": {…}, "chase": {…}}`.
    /// `radio` is exactly a Storm Radio settings file, so the Storm Radio web editor can still edit that part.
    public static func encodeBundle(radio: AppSettings, chase: ChaseSettings) throws -> Data {
        let radioValue = try JSONDecoder.chaseKit.decode(JSONValue.self, from: SettingsIO.encode(radio))
        let chaseValue = try JSONValue.from(chase)
        let bundle: JSONValue = .object([
            "format": .string(bundleFormat),
            "version": .int(bundleVersion),
            "radio": radioValue,
            "chase": chaseValue,
        ])
        return try JSONEncoder.chaseKit.encode(bundle)
    }

    /// Reads any settings file: an Ultimate Chase export, a Storm Radio export (all settings or one profile), or a
    /// chase-only file. Storm Radio files go through Storm Radio's own lenient `SettingsIO.decode`, so profiles and
    /// rules come across exactly as Storm Radio would import them.
    public static func importAny(_ data: Data) throws -> ImportedSettings {
        guard let value = try? JSONDecoder.chaseKit.decode(JSONValue.self, from: data), let obj = value.objectValue else {
            throw ImportError.notJSON
        }
        if case .string(bundleFormat)? = obj["format"] {
            var radio: AppSettings?
            if let r = obj["radio"], r.objectValue != nil {
                radio = try decodeRadio(JSONEncoder.chaseKitCompact.encode(r))
            }
            let chase = try obj["chase"].map { try decode($0) } ?? ChaseSettings.defaults
            return ImportedSettings(kind: .bundle, radio: radio, chase: chase)
        }
        if obj["profiles"] != nil || obj["alertRules"] != nil || obj["general"] != nil || obj["activeProfileID"] != nil {
            return ImportedSettings(kind: .stormRadio, radio: try decodeRadio(data), chase: nil)
        }
        if obj["track"] != nil || obj["modules"] != nil || obj["remoteFeeds"] != nil {
            return ImportedSettings(kind: .chaseOnly, radio: nil, chase: try decode(value))
        }
        throw ImportError.unknown
    }

    private static func decodeRadio(_ data: Data) throws -> AppSettings {
        do {
            return try SettingsIO.decode(data)
        } catch {
            throw ImportError.invalid(error.localizedDescription)
        }
    }
}
