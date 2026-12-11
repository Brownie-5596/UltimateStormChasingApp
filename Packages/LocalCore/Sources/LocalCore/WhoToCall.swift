import Foundation
import StormRadioCore

// MARK: - Bundled data (whotocall_<ST>.json, built by tools/build_whotocall.py)

public struct WhoToCallContact: Codable, Hashable, Sendable {
    public var name: String
    public var phone: String?
    /// Checked against an official list.
    public var verified: Bool?
    public var source: String?
    public var note: String?

    public init(name: String, phone: String?, verified: Bool? = nil, source: String? = nil, note: String? = nil) {
        self.name = name
        self.phone = phone
        self.verified = verified
        self.source = source
        self.note = note
    }
}

public struct WhoToCallUtility: Codable, Hashable, Sendable {
    public var name: String
    public var eiaID: Int?
    public var outagePhone: String?
    public var verified: Bool?
}

public struct WhoToCallRoadLine: Codable, Hashable, Sendable {
    public var name: String
    public var phone: String
    /// The number to use from outside the state (511 only works inside).
    public var alt: String?
}

public struct WhoToCallHospital: Codable, Hashable, Sendable {
    public var name: String
    public var phone: String?
    public var city: String?
    public var countyFIPS: String?
    public var lat: Double
    public var lon: Double
    /// Placed at its county's center (the address didn't geocode).
    public var approximate: Bool?

    public var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }
}

public struct WhoToCallCounty: Codable, Hashable, Sendable {
    public var name: String
    public var offices: [String]
    public var sheriff: WhoToCallContact?
    public var utilities: [WhoToCallUtility]
}

/// One state's file.
public struct WhoToCallState: Codable, Hashable, Sendable {
    public var state: String
    public var roads: WhoToCallRoadLine?
    public var patrol: WhoToCallContact?
    public var counties: [String: WhoToCallCounty]
    public var hospitals: [WhoToCallHospital]
}

/// NWS offices that serve our states: main numbers from each office's page footer (checked 2026-12-11). Spotter lines
/// aren't published; the owner types them in from his spotter training card.
public enum NWSOfficePhones {
    public static let main: [String: String] = [
        "BIS": "701-250-4224", "FGF": "701-772-0720", "ABR": "605-225-0519", "FSD": "605-330-4247", "UNR": "605-341-9271",
        "OAX": "402-359-5166", "GID": "402-462-4287", "LBF": "308-532-4936", "CYS": "307-772-2468", "GLD": "785-899-7119",
        "DDC": "620-225-6514", "ICT": "316-942-3102", "TOP": "785-234-2592", "EAX": "816-540-6132", "SGF": "417-863-8028",
        "DMX": "515-270-2614", "DVN": "563-386-3976", "ARX": "608-784-7294", "MPX": "952-361-6670", "DLH": "218-729-6697",
    ]
}

/// The bundled who-to-call files, loaded per state on first use.
public final class WhoToCallDirectory: @unchecked Sendable {
    public static let shared = WhoToCallDirectory()
    public static let bundledStates = ["ND", "SD", "NE", "MN", "IA", "KS"]

    private let lock = NSLock()
    private var cache: [String: WhoToCallState] = [:]
    private let loader: @Sendable (String) -> WhoToCallState?

    public init(loader: @escaping @Sendable (String) -> WhoToCallState? = { WhoToCallDirectory.bundled($0) }) {
        self.loader = loader
    }

    public static func bundled(_ state: String) -> WhoToCallState? {
        guard let url = Bundle.module.url(forResource: "whotocall_\(state.uppercased())", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WhoToCallState.self, from: data)
    }

    public func state(_ st: String) -> WhoToCallState? {
        let key = st.uppercased()
        lock.lock()
        defer { lock.unlock() }
        if let s = cache[key] { return s }
        let s = loader(key)
        if let s { cache[key] = s }
        return s
    }
}

// MARK: - the owner's edits

/// A number the owner added or changed by hand.
public struct WhoToCallCustom: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var phone: String
    /// County FIPS, a two-letter state, or "" for everywhere.
    public var area: String

    public init(id: String = UUID().uuidString, name: String, phone: String, area: String = "") {
        self.id = id
        self.name = name
        self.phone = phone
        self.area = area
    }
}

public struct WhoToCallOverrides: Codable, Hashable, Sendable {
    /// Spotter phone lines by office id ("FGF": "…"), from the spotter training card.
    public var spotterLines: [String: String]
    /// Sheriff / dispatch non-emergency numbers by county FIPS (replaces the bundled one).
    public var sheriffs: [String: String]
    /// The electric utility the owner picked for a county (by name), shown first.
    public var starredUtility: [String: String]
    /// Outage numbers for utilities the bundled file has none for, by utility name.
    public var utilityPhones: [String: String]
    public var custom: [WhoToCallCustom]

    public init(spotterLines: [String: String] = [:], sheriffs: [String: String] = [:], starredUtility: [String: String] = [:],
                utilityPhones: [String: String] = [:], custom: [WhoToCallCustom] = []) {
        self.spotterLines = spotterLines
        self.sheriffs = sheriffs
        self.starredUtility = starredUtility
        self.utilityPhones = utilityPhones
        self.custom = custom
    }
}

// MARK: - The card

public enum WhoToCallKind: String, Codable, CaseIterable, Hashable, Sendable {
    case nwsSpotter, nwsOffice, sheriff, utility, roads, patrol, hospital, custom

    public var title: String {
        switch self {
        case .nwsSpotter: return "NWS spotter line"
        case .nwsOffice: return "NWS office"
        case .sheriff: return "Sheriff / dispatch (non-emergency)"
        case .utility: return "Power lines down / outage"
        case .roads: return "Road conditions"
        case .patrol: return "Highway patrol"
        case .hospital: return "Nearest emergency room"
        case .custom: return "Your numbers"
        }
    }

    public var systemImage: String {
        switch self {
        case .nwsSpotter, .nwsOffice: return "cloud.bolt"
        case .sheriff: return "shield"
        case .utility: return "bolt.trianglebadge.exclamationmark"
        case .roads: return "road.lanes"
        case .patrol: return "car"
        case .hospital: return "cross.case"
        case .custom: return "star"
        }
    }
}

public struct WhoToCallEntry: Identifiable, Hashable, Sendable {
    public var id: String
    public var kind: WhoToCallKind
    public var name: String
    /// As shown ("701-772-0720", "*55", "511").
    public var phone: String?
    /// Extra line ("Main number: enter your spotter line in settings", "12 mi NE, Grand Forks").
    public var detail: String?
    /// From an official list or the owner's own edit; false = "check this number".
    public var verified: Bool
    /// Some entry can be starred or edited (sheriff, utility, spotter).
    public var editKey: String?

    public init(id: String, kind: WhoToCallKind, name: String, phone: String?, detail: String? = nil, verified: Bool = true,
                editKey: String? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.phone = phone
        self.detail = detail
        self.verified = verified
        self.editKey = editKey
    }

    /// A `tel:` link, or nil for numbers a link can't dial (star codes like *55 must be dialed by hand).
    public var dialURL: URL? { phone.flatMap(WhoToCall.dialURL) }
}

public struct WhoToCallCard: Hashable, Sendable {
    public var countyFIPS: String?
    public var countyName: String?
    public var state: String?
    public var entries: [WhoToCallEntry]
    /// Plain-language notes ("No bundled numbers for WY yet: add your own").
    public var notes: [String]

    public func entries(_ kind: WhoToCallKind) -> [WhoToCallEntry] { entries.filter { $0.kind == kind } }
}

public enum WhoToCall {
    /// Builds the card for a county (and your position, for the nearest ER).
    public static func card(countyFIPS: String?, at point: GeoPoint?, overrides: WhoToCallOverrides = WhoToCallOverrides(),
                            directory: WhoToCallDirectory = .shared, hospitalCount: Int = 2) -> WhoToCallCard {
        let county = countyFIPS.flatMap(CountyDirectory.county(fips:)) ?? point.flatMap(CountyDirectory.nearest(to:))
        let st = county?.state
        let data = st.flatMap(directory.state)
        let entryCounty = county.flatMap { data?.counties[$0.fips] }
        var entries: [WhoToCallEntry] = []
        var notes: [String] = []

        // NWS: the spotter line (if typed in) and the main number for each office serving the county.
        let offices = entryCounty?.offices ?? county?.offices ?? []
        for o in offices {
            let office = NWSOffices.office(o)
            let name = "NWS \(office?.city ?? o)"
            if let spotter = overrides.spotterLines[o], !spotter.trimmingCharacters(in: .whitespaces).isEmpty {
                entries.append(WhoToCallEntry(id: "spotter-\(o)", kind: .nwsSpotter, name: "\(name) spotter line", phone: spotter,
                                              detail: "From your spotter card", editKey: o))
            }
            let main = NWSOfficePhones.main[o]
            entries.append(WhoToCallEntry(
                id: "nws-\(o)", kind: .nwsOffice, name: name, phone: main,
                detail: overrides.spotterLines[o] == nil ? "Main number. Add the spotter line from your training card in settings."
                    : "Main number", verified: main != nil, editKey: o))
        }

        // Sheriff / dispatch non-emergency.
        if let c = county {
            if let mine = overrides.sheriffs[c.fips], !mine.isEmpty {
                entries.append(WhoToCallEntry(id: "sheriff-\(c.fips)", kind: .sheriff, name: "\(CountyDirectory.shortName(c.name)) County sheriff",
                                              phone: mine, detail: "Your number", editKey: c.fips))
            } else if let s = entryCounty?.sheriff {
                entries.append(WhoToCallEntry(id: "sheriff-\(c.fips)", kind: .sheriff, name: s.name, phone: s.phone,
                                              detail: s.source.map { "From the \($0)" }, verified: s.verified ?? false, editKey: c.fips))
            } else {
                entries.append(WhoToCallEntry(id: "sheriff-\(c.fips)", kind: .sheriff, name: "\(CountyDirectory.shortName(c.name)) County sheriff",
                                              phone: nil, detail: "No number bundled. Call 911 for emergencies, or add the number in settings.",
                                              verified: false, editKey: c.fips))
            }
        }

        // Electric utilities: starred one first, then those with an outage number, then the rest.
        if let c = county {
            let starred = overrides.starredUtility[c.fips]
            let utils = (entryCounty?.utilities ?? []).sorted { a, b in
                let ka = (a.name == starred ? 0 : 1, (a.outagePhone ?? overrides.utilityPhones[a.name]) == nil ? 1 : 0, a.name)
                let kb = (b.name == starred ? 0 : 1, (b.outagePhone ?? overrides.utilityPhones[b.name]) == nil ? 1 : 0, b.name)
                return ka < kb
            }
            for u in utils {
                let phone = overrides.utilityPhones[u.name] ?? u.outagePhone
                var detail = u.name == starred ? "Your utility here" : nil
                if phone == nil { detail = "Outage number not bundled: add it in settings" }
                entries.append(WhoToCallEntry(id: "utility-\(c.fips)-\(u.name)", kind: .utility, name: u.name, phone: phone,
                                              detail: detail, verified: overrides.utilityPhones[u.name] != nil || (u.verified ?? false),
                                              editKey: u.name))
            }
            if utils.count > 1, starred == nil {
                notes.append("Several power companies serve \(CountyDirectory.shortName(c.name)) County. Star yours so it shows first.")
            }
        }

        if let r = data?.roads {
            entries.append(WhoToCallEntry(id: "roads-\(st ?? "")", kind: .roads, name: r.name, phone: r.phone,
                                          detail: r.alt.map { "From out of state: \($0)" }))
        }
        if let p = data?.patrol {
            entries.append(WhoToCallEntry(id: "patrol-\(st ?? "")", kind: .patrol, name: p.name, phone: p.phone,
                                          detail: p.phone?.hasPrefix("*") == true ? "Dial it on your phone (a link can't dial star codes)" : nil))
        }

        // Nearest ERs (this state and the neighbors we bundle, so a border county still finds the closest one).
        if let p = point ?? county?.point {
            var all: [WhoToCallHospital] = []
            for s in WhoToCallDirectory.bundledStates { all += directory.state(s)?.hospitals ?? [] }
            let near = all.map { ($0, Geo.distanceMiles(p, $0.point)) }.sorted { $0.1 < $1.1 }.prefix(hospitalCount)
            for (h, d) in near {
                let dir = Compass.abbreviation(for: Geo.bearing(from: p, to: h.point))
                let city = h.city.map { ", \($0)" } ?? ""
                entries.append(WhoToCallEntry(id: "er-\(h.name)-\(h.lat)", kind: .hospital, name: h.name, phone: h.phone,
                                              detail: "\(Int(d.rounded())) mi \(dir)\(city)\(h.approximate == true ? " (approximate)" : "")"))
            }
        }

        for c in overrides.custom where c.area.isEmpty || c.area == county?.fips || c.area.uppercased() == st {
            entries.append(WhoToCallEntry(id: "custom-\(c.id)", kind: .custom, name: c.name, phone: c.phone, editKey: c.id))
        }

        if let st, data == nil { notes.append("No bundled numbers for \(st) yet. Add your own in settings.") }
        if county == nil { notes.append("Waiting for your location.") }
        return WhoToCallCard(countyFIPS: county?.fips, countyName: county.map { CountyDirectory.shortName($0.name) },
                             state: st, entries: entries, notes: notes)
    }

    /// `tel:` link for a phone number; nil for star codes and anything without digits.
    public static func dialURL(_ phone: String) -> URL? {
        let p = phone.trimmingCharacters(in: .whitespaces)
        guard !p.hasPrefix("*"), !p.hasPrefix("#") else { return nil }
        let digits = p.filter { $0.isNumber || $0 == "+" }
        guard digits.count >= 3 else { return nil }
        return URL(string: "tel:\(digits)")
    }

    /// A phone number read aloud digit by digit ("7 0 1, 7 7 2, 0 7 2 0").
    public static func spokenNumber(_ phone: String) -> String {
        phone.split(whereSeparator: { $0 == "-" || $0 == " " || $0 == "." })
            .map { group in group.map { $0 == "*" ? "star" : String($0) }.joined(separator: " ") }
            .joined(separator: ", ")
    }
}
