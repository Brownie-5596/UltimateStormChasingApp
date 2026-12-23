import Foundation

/// Road numbers and names in the same form everywhere, so a state's "US-2" is the map's "Gateway Drive (US 2)".
public enum RoadKeys {
    /// The highway numbers in a road's name on the map: "I 29;US 81" → I29, US81; "Highway 133 (N-133)" in Nebraska →
    /// NE133. Business, alternate and bypass routes get their own key ("US61 BUSINESS"), so closing US 61 doesn't close
    /// Business 61. The keys are the ones the hazards module makes (`RoadText.routeKey`).
    public static func highways(in name: String, state: String) -> [String] {
        var out: [String] = []
        for part in name.utf8.split(whereSeparator: { $0 == 59 || $0 == 40 || $0 == 41 || $0 == 47 }) {
            if let k = highway(part, state: state), !out.contains(k) { out.append(k) }
        }
        return out
    }

    /// One piece ("US 61 Business"). Works on bytes: a state has up to 80,000 road names.
    private static func highway(_ s: Substring.UTF8View, state: String) -> String? {
        guard s.contains(where: { $0 >= 48 && $0 <= 57 }) else { return nil }
        let words = s.split(whereSeparator: { $0 == 32 || $0 == 45 || $0 == 46 }).map { String(Substring($0)).uppercased() }
        guard var first = words.first else { return nil }
        var i = 1
        // "U.S. 2"
        if first == "U", words.count > 2, words[1] == "S" { first = "US"; i = 2 }
        if ["NORTH", "SOUTH"].contains(first), words.count > 2, words[1] == "DAKOTA" { i = 2 }
        let system: String
        switch first {
        case "I", "INTERSTATE": system = "I"
        case "US": system = "US"
        case "ND", "SD", "NE", "MN", "IA", "KS": system = first
        case "NEBRASKA", "MINNESOTA", "IOWA", "KANSAS", "STATE", "NORTH", "SOUTH":
            if first == "NORTH" || first == "SOUTH", i != 2 { return nil }
            system = state
        case "N", "L", "S": guard state == "NE" else { return nil }; system = state
        case "K": guard state == "KS" else { return nil }; system = state
        default: return nil
        }
        while i < words.count, ["STATE", "HIGHWAY", "HWY", "ROUTE"].contains(words[i]) { i += 1 }
        guard i < words.count else { return nil }
        // "27", "85A", "31D"; not "4TH".
        let digits = words[i].prefix { $0.isASCII && $0.isNumber }, rest = words[i].dropFirst(digits.count)
        guard !digits.isEmpty, rest.count <= 1, rest.allSatisfy(\.isLetter) else { return nil }
        let special = words[(i + 1)...].lazy.compactMap { Self.special[$0] }.first
        // "State Street 4" and "N 27 Road" aren't highways.
        if special == nil, words.count > i + 1, !words[(i + 1)...].allSatisfy({ ["N", "S", "E", "W", "NORTH", "SOUTH", "EAST", "WEST"].contains($0) }) { return nil }
        return system + digits + rest + (special.map { " \($0)" } ?? "")
    }

    private static let special = ["BUSINESS": "BUSINESS", "BUS": "BUSINESS", "ALT": "ALTERNATE", "ALTERNATE": "ALTERNATE", "BYPASS": "BYPASS",
                                  "BYP": "BYPASS", "SPUR": "SPUR", "LOOP": "LOOP", "TRUCK": "TRUCK"]

    private static let long = ["ST": "STREET", "AVE": "AVENUE", "AV": "AVENUE", "RD": "ROAD", "DR": "DRIVE", "BLVD": "BOULEVARD", "LN": "LANE",
                               "HWY": "HIGHWAY", "PKWY": "PARKWAY", "CT": "COURT", "PL": "PLACE", "N": "NORTH", "S": "SOUTH", "E": "EAST",
                               "W": "WEST", "NE": "NORTHEAST", "NW": "NORTHWEST", "SE": "SOUTHEAST", "SW": "SOUTHWEST"]

    /// A street's or county road's name for comparing: "W Dodge Rd" and "West Dodge Road" are the same; so are
    /// "County Road 12", "CR 12" and "Co Rd 12".
    static func plain(_ name: String) -> String {
        var w = name.uppercased().split { !$0.isLetter && !$0.isNumber }.map { long[String($0)] ?? String($0) }
        if let n = w.last, n.contains(where: \.isNumber), w.count > 1,
           ["CR", "CH", "CSAH", "COUNTY ROAD", "COUNTY HIGHWAY", "CO ROAD", "CO HIGHWAY", "COUNTY STATE AID HIGHWAY"].contains(w.dropLast().joined(separator: " ")) {
            w = ["CR", n]
        }
        return w.joined(separator: " ")
    }

    /// Every name of a road on the map, each on its own: "Gateway Drive (US 2 / CR 5)".
    static func plainNames(_ name: String) -> [String] {
        name.split { ";()/".contains($0) }.map { plain(String($0)) }.filter { !$0.isEmpty }
    }
}
