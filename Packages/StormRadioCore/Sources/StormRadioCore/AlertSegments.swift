import Foundation

/// Sorts out which messages (and which counties of each) still count when several messages describe one event.
///
/// Winter products are issued in segments: one Winter Storm Warning has a message per group of counties, each with its
/// own times and text, and each update replaces only the counties it lists. `/alerts/active` can keep listing the older
/// message, and lists "upgraded" and "cancelled" messages next to the live ones until the event's old end time. Read
/// as they are, that shows a Winter Storm Warning over counties that are now under a Blizzard Warning.
public enum AlertSegments {
    /// The same messages, minus the ones a newer message replaced; what's left lists only the counties it still speaks
    /// for. Messages that end an event (cancelled, upgraded, expired) are kept, so callers can announce them.
    public static func resolve(_ alerts: [WeatherAlert], now: Date) -> [WeatherAlert] {
        struct Entry { var id: String; var office: String; var sent: Date; var ending: Bool; var hasPolygon: Bool; var ugc: Set<String> }
        var byKey: [String: [Entry]] = [:]
        var referenced: Set<String> = []
        for a in alerts {
            referenced.formUnion(a.references)
            for v in a.vtec {
                byKey[AlertTracker.eventKey(for: v), default: []].append(
                    Entry(id: a.id, office: v.office, sent: a.sent ?? .distantPast, ending: v.action.isEnding || a.messageType == "Cancel",
                          hasPolygon: a.geometry != nil && !a.geometryFromZones, ugc: Set(a.ugc)))
            }
        }
        return alerts.compactMap { a in
            guard let v = a.primaryVTEC else { return referenced.contains(a.id) ? nil : a }
            if isEnding(a) { return a }
            let sent = a.sent ?? .distantPast
            let others = (byKey[AlertTracker.eventKey(for: v)] ?? []).filter { $0.id != a.id && $0.office == v.office }
            let newer = others.filter { $0.sent > sent }
            // An update covers the whole event, so a message past its own "good until" time that has a newer one is
            // history. A newer message that only cancels some counties says nothing about the others.
            if let e = a.expires, e < now, newer.contains(where: { !$0.ending }) { return nil }
            // Storm-based warnings: the newest polygon is the warning.
            if a.geometry != nil, !a.geometryFromZones, newer.contains(where: { !$0.ending && $0.hasPolygon }) { return nil }
            let replaced = others.filter { $0.sent > sent || ($0.sent == sent && $0.ending) }.reduce(into: Set<String>()) { $0.formUnion($1.ugc) }
            guard !replaced.isEmpty, !a.ugc.isEmpty else { return a }
            let keep = a.ugc.filter { !replaced.contains($0) }
            if keep.isEmpty { return nil }
            return keep.count == a.ugc.count ? a : limited(a, to: Set(keep))
        }
    }

    /// What's in effect right now, for the map: resolved, without cancelled, upgraded or run-out alerts.
    public static func inEffect(_ alerts: [WeatherAlert], now: Date) -> [WeatherAlert] {
        resolve(alerts, now: now).filter { a in
            let action = a.primaryVTEC?.action
            // "EXP" is sent a little before the end; the alert still counts until then.
            return a.status.lowercased() == "actual" && a.messageType != "Cancel" && action != .can && action != .upg
                && (a.endTime.map { $0 > now } ?? true)
        }
    }

    static func isEnding(_ a: WeatherAlert) -> Bool { (a.primaryVTEC?.action.isEnding ?? false) || a.messageType == "Cancel" }

    /// The alert for only some of its counties/zones.
    static func limited(_ a: WeatherAlert, to keep: Set<String>) -> WeatherAlert {
        var out = a
        let index = a.ugc.indices.filter { keep.contains(a.ugc[$0]) }
        out.ugc = index.map { a.ugc[$0] }
        // Names and SAME codes are listed in the same order as the codes; leave them alone when they don't line up.
        let names = a.areaDesc.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        if names.count == a.ugc.count { out.areaDesc = index.map { names[$0] }.joined(separator: "; ") }
        if a.sameCodes.count == a.ugc.count { out.sameCodes = index.map { a.sameCodes[$0] } }
        out.affectedZones = a.affectedZones.filter { z in keep.contains(where: { z.hasSuffix($0) }) }
        if a.geometryFromZones {
            out.geometry = nil
            out.geometryFromZones = false
        }
        return out
    }
}
