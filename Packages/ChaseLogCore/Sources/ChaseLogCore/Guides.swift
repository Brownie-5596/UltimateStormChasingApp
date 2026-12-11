import Foundation

/// One guide file from `docs/guides/` (bundled into the app as the "guides" folder).
public struct GuideInfo: Hashable, Identifiable, Sendable {
    /// Path inside the guides folder, e.g. "recovery/recovery-quick-card.md".
    public var path: String
    public var title: String
    /// "Recovery", "Damage"… (from the folder name).
    public var group: String
    /// From the README table's "Use it when" column, if listed there.
    public var useWhen: String?

    public var id: String { path }
}

/// Finds the guides, renders them, and searches them.
public struct GuideLibrary: Sendable {
    public let root: URL
    public private(set) var guides: [GuideInfo] = []

    public init(root: URL) {
        self.root = root
        guides = Self.scan(root)
    }

    static func scan(_ root: URL) -> [GuideInfo] {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        let rootPath = root.standardizedFileURL.path
        var found: [GuideInfo] = []
        for case let url as URL in e where url.pathExtension.lowercased() == "md" {
            let full = url.standardizedFileURL.path
            var rel = full.hasPrefix(rootPath) ? String(full.dropFirst(rootPath.count)) : url.lastPathComponent
            while rel.hasPrefix("/") { rel.removeFirst() }
            if rel.lowercased() == "readme.md" { continue }
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let title = text.components(separatedBy: "\n").first { $0.hasPrefix("# ") }.map { Markdown.stripInline(String($0.dropFirst(2))) }
                ?? url.deletingPathExtension().lastPathComponent
            let folder = rel.contains("/") ? String(rel.split(separator: "/").first!) : "Guides"
            found.append(GuideInfo(path: rel, title: title, group: folder.prefix(1).uppercased() + folder.dropFirst()))
        }
        // Order and "use it when" from the README's table, when there is one.
        let readme = (try? String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8)) ?? ""
        let order = readmeOrder(readme)
        for i in found.indices { found[i].useWhen = order.first { $0.path == found[i].path }?.useWhen }
        return found.sorted { a, b in
            let ia = order.firstIndex { $0.path == a.path } ?? Int.max
            let ib = order.firstIndex { $0.path == b.path } ?? Int.max
            return ia != ib ? ia < ib : (a.group, a.title) < (b.group, b.title)
        }
    }

    /// Links in the README's table rows, in order, with the row's last cell ("Use it when").
    static func readmeOrder(_ readme: String) -> [(path: String, useWhen: String?)] {
        var out: [(String, String?)] = []
        guard let re = try? NSRegularExpression(pattern: #"\]\(([^)]+\.md)\)"#) else { return [] }
        for line in readme.components(separatedBy: "\n") where line.hasPrefix("|") {
            let ns = line as NSString
            guard let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            let path = ns.substring(with: m.range(at: 1))
            let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            let use = cells.last.flatMap { $0.contains(".md") ? nil : Markdown.stripInline($0) }
            if !out.contains(where: { $0.0 == path }) { out.append((path, use)) }
        }
        return out
    }

    public func guide(_ path: String) -> GuideInfo? { guides.first { $0.path == path } }

    public func text(_ path: String) -> String? {
        try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// Resolves a link inside guide `from` ("../recovery/x.md#y") to a guide path and anchor, or nil for web links.
    public static func resolve(_ href: String, from: String) -> (path: String, anchor: String?)? {
        if href.contains("://") || href.hasPrefix("mailto:") { return nil }
        if href.hasPrefix("#") { return (from, String(href.dropFirst())) }
        let parts = href.split(separator: "#", maxSplits: 1).map(String.init)
        guard let target = parts.first, target.lowercased().hasSuffix(".md") else { return nil }
        var comps = from.split(separator: "/").map(String.init)
        comps.removeLast()
        for c in target.split(separator: "/").map(String.init) {
            if c == ".." { if !comps.isEmpty { comps.removeLast() } } else if c != "." { comps.append(c) }
        }
        return (comps.joined(separator: "/"), parts.count > 1 ? parts[1] : nil)
    }

    /// Resolves an image path relative to a guide, inside the guides folder.
    public func imageURL(_ src: String, from: String) -> URL? {
        if src.contains("://") || src.hasPrefix("data:") { return nil }
        var comps = from.split(separator: "/").map(String.init)
        comps.removeLast()
        for c in src.split(separator: "/").map(String.init) {
            if c == ".." { if !comps.isEmpty { comps.removeLast() } } else if c != "." { comps.append(c) }
        }
        return root.appendingPathComponent(comps.joined(separator: "/"))
    }

    /// Renders a guide. Images become data URLs (so the page needs no file access); links to other guides become
    /// `guide:<path>#anchor`.
    public func render(_ path: String) -> MarkdownDocument? {
        guard let text = text(path) else { return nil }
        return Markdown.render(text, image: { src in
            guard let url = imageURL(src, from: path), let data = try? Data(contentsOf: url) else { return nil }
            let mime: String
            switch url.pathExtension.lowercased() {
            case "svg": mime = "image/svg+xml"
            case "png": mime = "image/png"
            case "jpg", "jpeg": mime = "image/jpeg"
            case "gif": mime = "image/gif"
            default: mime = "application/octet-stream"
            }
            return "data:\(mime);base64,\(data.base64EncodedString())"
        }, link: { href in
            guard let r = Self.resolve(href, from: path) else { return nil }
            return "guide:\(r.path)" + (r.anchor.map { "#\($0)" } ?? "")
        })
    }

    public struct SearchHit: Hashable, Identifiable, Sendable {
        public var id: String { "\(path)#\(anchor ?? "")#\(line)" }
        public var path: String
        public var guideTitle: String
        /// The section the hit is in.
        public var section: String?
        public var anchor: String?
        public var line: String
    }

    /// Lines containing every word of the query, with the section they're in.
    public func search(_ query: String, limit: Int = 60) -> [SearchHit] {
        let words = query.lowercased().split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }
        var hits: [SearchHit] = []
        for g in guides {
            guard let text = text(g.path) else { continue }
            var section: String?
            var anchors: [String: Int] = [:]
            var anchor: String?
            for raw in text.components(separatedBy: "\n") {
                let t = raw.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("#") {
                    let h = Markdown.stripInline(t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))
                    section = h
                    var a = Markdown.slug(h)
                    if let n = anchors[a] { anchors[a] = n + 1; a += "-\(n)" } else { anchors[a] = 1 }
                    anchor = a
                }
                let plain = Markdown.stripInline(t.trimmingCharacters(in: CharacterSet(charactersIn: "|-*>#")).replacingOccurrences(of: "|", with: " · "))
                    .trimmingCharacters(in: .whitespaces)
                let low = plain.lowercased()
                if !plain.isEmpty, words.allSatisfy({ low.contains($0) }) {
                    hits.append(SearchHit(path: g.path, guideTitle: g.title, section: section, anchor: anchor, line: plain))
                    if hits.count >= limit { return hits }
                }
            }
        }
        return hits
    }

    /// A full HTML page for the reader, with styles that follow light/dark mode and the text size.
    public static func page(_ doc: MarkdownDocument, scale: Double = 1, anchor: String? = nil) -> String {
        let jump = anchor.map { "<script>window.addEventListener('load',function(){var e=document.getElementById('\(Markdown.escape($0))');if(e)e.scrollIntoView();});</script>" } ?? ""
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="color-scheme" content="light dark">
        <style>
        :root { color-scheme: light dark; }
        body { font: -apple-system-body; font-size: \(Int(17 * scale))px; line-height: 1.45; margin: 0 18px 40px; max-width: 980px; }
        h1 { font-size: 1.6em; margin-top: 0.8em; } h2 { font-size: 1.3em; margin-top: 1.4em; border-bottom: 1px solid rgba(128,128,128,.35); padding-bottom: 4px; }
        h3 { font-size: 1.1em; }
        a { color: #0a84ff; }
        code { font: 0.9em ui-monospace, Menlo, monospace; background: rgba(128,128,128,.15); padding: 1px 4px; border-radius: 4px; }
        pre { background: rgba(128,128,128,.12); padding: 10px; border-radius: 8px; overflow-x: auto; }
        blockquote { margin: 0.8em 0; padding: 4px 14px; border-left: 4px solid #ff9f0a; background: rgba(255,159,10,.10); border-radius: 4px; }
        figure { margin: 1em 0; } img { max-width: 100%; height: auto; background: #fff; border-radius: 8px; }
        .table { overflow-x: auto; }
        table { border-collapse: collapse; width: 100%; font-size: 0.95em; }
        th, td { border: 1px solid rgba(128,128,128,.35); padding: 6px 8px; vertical-align: top; text-align: left; }
        th { background: rgba(128,128,128,.15); }
        li { margin: 0.25em 0; }
        strong { font-weight: 700; }
        @media (max-width: 600px) {
          table, thead, tbody, tr, td { display: block; width: 100%; box-sizing: border-box; }
          thead { display: none; }
          tr { border: 1px solid rgba(128,128,128,.35); border-radius: 8px; margin-bottom: 10px; padding: 4px 0; }
          td { border: none; padding: 3px 10px; }
          td[data-label]:not([data-label=""])::before { content: attr(data-label) ": "; font-weight: 600; }
        }
        </style>\(jump)</head><body>
        \(doc.html)
        </body></html>
        """
    }
}
