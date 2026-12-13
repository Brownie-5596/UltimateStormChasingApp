import Foundation

/// Finds the App Group the sideloader really registered. SideStore appends the team id to group names
/// (`group.com.ultimatestormchasing.app.ABCDE12345`), so the name is never hard-coded: it's read from the app's
/// embedded provisioning profile (a signed plist). See docs/research/00-foundation.md §3.
public enum SharedGroup {
    /// The group name we ask for in the entitlements file; sideloaders may append a suffix.
    public static let base = "group.com.ultimatestormchasing.app"

    /// App Group ids listed in an `embedded.mobileprovision` file (CMS-wrapped plist).
    public static func groups(inProvisioningProfile data: Data) -> [String] {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return [] }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
              let ent = plist["Entitlements"] as? [String: Any],
              let groups = ent["com.apple.security.application-groups"] as? [String] else { return [] }
        return groups
    }

    /// Candidates to try in order: what the profile lists (ours first), then the plain base name.
    public static func candidates(fromProfile data: Data?) -> [String] {
        var out = data.map(groups(inProvisioningProfile:)) ?? []
        out.sort { ($0.hasPrefix(base) ? 0 : 1) < ($1.hasPrefix(base) ? 0 : 1) }
        if !out.contains(base) { out.append(base) }
        return out
    }
}
