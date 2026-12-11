import Foundation

/// A small Markdown → HTML converter for the guides (spec 18's files): headings, paragraphs, lists (nested by
/// indent), numbered lists, block quotes, pipe tables, code, rules, images and links, bold and italics.
/// Raw HTML in the source is shown as text.
public struct MarkdownDocument: Sendable {
    public struct Heading: Hashable, Sendable, Identifiable {
        public var id: String { anchor }
        public var level: Int
        public var text: String
        public var anchor: String
    }

    /// The first `#` heading.
    public var title: String?
    public var headings: [Heading]
    /// The body HTML (no <html> wrapper).
    public var html: String
    /// The text without formatting, for search.
    public var plainText: String
}

public enum Markdown {
    /// - Parameters:
    ///   - image: rewrites an image's `src` (e.g. into a data URL); return nil to keep it.
    ///   - link: rewrites a link's `href` (e.g. links to other guides); return nil to keep it.
    public static func render(_ source: String, image: @escaping (String) -> String? = { _ in nil },
                              link: @escaping (String) -> String? = { _ in nil }) -> MarkdownDocument {
        var r = Renderer(image: image, link: link)
        r.run(source)
        return MarkdownDocument(title: r.title, headings: r.headings, html: r.out, plainText: r.plain)
    }

    /// GitHub-style anchor: lowercase, spaces to "-", punctuation dropped.
    public static func slug(_ text: String) -> String {
        var s = ""
        for ch in stripInline(text).lowercased() {
            if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" { s.append(ch) } else if ch == " " { s.append("-") }
        }
        return s
    }

    /// Inline Markdown removed ("**Bold** [link](x)" → "Bold link").
    public static func stripInline(_ s: String) -> String {
        var t = s
        t = replace(t, #"!\[([^\]]*)\]\([^)]*\)"#, "$1")
        t = replace(t, #"\[([^\]]*)\]\([^)]*\)"#, "$1")
        t = t.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
        t = replace(t, #"(?<![\w*])\*(?!\s)([^*]+?)\*(?!\w)"#, "$1")
        t = replace(t, #"(?<![\w_])_(?!\s)([^_]+?)_(?!\w)"#, "$1")
        return t
    }

    public static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func replace(_ s: String, _ pattern: String, _ template: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    /// Inline formatting of one line of text.
    static func inline(_ raw: String, image: (String) -> String?, link: (String) -> String?) -> String {
        // Code spans first (their contents stay literal).
        var codes: [String] = []
        var text = ""
        var rest = Substring(raw)
        while let open = rest.firstIndex(of: "`") {
            let after = rest.index(after: open)
            guard let close = rest[after...].firstIndex(of: "`") else { break }
            text += rest[..<open]
            codes.append("<code>\(escape(String(rest[after..<close])))</code>")
            text += "\u{1}\(codes.count - 1)\u{2}"
            rest = rest[rest.index(after: close)...]
        }
        text += rest
        var s = escape(text)
        // Images, then links. (Their URLs were escaped above; un-escape &amp; for the attribute.)
        s = regexMap(s, #"!\[([^\]]*)\]\(([^)\s]+)(?:\s+&quot;[^&]*&quot;)?\)"#) { m in
            let alt = m[1], src = m[2].replacingOccurrences(of: "&amp;", with: "&")
            let final = image(src) ?? src
            return "<img src=\"\(escape(final))\" alt=\"\(alt)\">"
        }
        s = regexMap(s, #"\[([^\]]+)\]\(([^)\s]+)\)"#) { m in
            let label = m[1], href = m[2].replacingOccurrences(of: "&amp;", with: "&")
            let final = link(href) ?? href
            return "<a href=\"\(escape(final))\">\(label)</a>"
        }
        // Bare web addresses.
        s = regexMap(s, #"(?<!["=>])\b(https?://[^\s<]+[^\s<.,;:)])"#) { m in "<a href=\"\(m[1])\">\(m[1])</a>" }
        s = replace(s, #"\*\*(?!\s)(.+?)\*\*"#, "<strong>$1</strong>")
        s = replace(s, #"__(?!\s)(.+?)__"#, "<strong>$1</strong>")
        s = replace(s, #"(?<![\w*])\*(?![\s*])([^*]+?)\*(?!\w)"#, "<em>$1</em>")
        s = replace(s, #"(?<![\w_/])_(?![\s_])([^_]+?)_(?![\w/])"#, "<em>$1</em>")
        for (i, c) in codes.enumerated() { s = s.replacingOccurrences(of: "\u{1}\(i)\u{2}", with: c) }
        return s
    }

    static func regexMap(_ s: String, _ pattern: String, _ f: ([String]) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            var groups: [String] = []
            for g in 0..<m.numberOfRanges {
                let r = m.range(at: g)
                groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
            }
            out += f(groups)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }
}

private struct Renderer {
    let image: (String) -> String?
    let link: (String) -> String?
    var out = ""
    var plain = ""
    var title: String?
    var headings: [MarkdownDocument.Heading] = []
    var usedAnchors: [String: Int] = [:]

    init(image: @escaping (String) -> String?, link: @escaping (String) -> String?) {
        self.image = image
        self.link = link
    }

    func inline(_ s: String) -> String { Markdown.inline(s, image: image, link: link) }

    mutating func run(_ source: String) {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var i = 0
        var para: [String] = []

        func indent(_ l: String) -> Int { l.prefix { $0 == " " }.count + l.prefix { $0 == "\t" }.count * 4 }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty { flush(&para); i += 1; continue }

            // Fenced code
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush(&para)
                let fence = String(trimmed.prefix(3))
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { code.append(lines[i]); i += 1 }
                i += 1
                out += "<pre><code>\(Markdown.escape(code.joined(separator: "\n")))</code></pre>\n"
                plain += code.joined(separator: "\n") + "\n"
                continue
            }

            // Heading
            if let level = headingLevel(trimmed) {
                flush(&para)
                let text = trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#")).trimmingCharacters(in: .whitespaces)
                var anchor = Markdown.slug(text)
                if let n = usedAnchors[anchor] { usedAnchors[anchor] = n + 1; anchor += "-\(n)" } else { usedAnchors[anchor] = 1 }
                if level == 1 && title == nil { title = Markdown.stripInline(text) }
                headings.append(.init(level: level, text: Markdown.stripInline(text), anchor: anchor))
                out += "<h\(level) id=\"\(anchor)\">\(inline(text))</h\(level)>\n"
                plain += Markdown.stripInline(text) + "\n"
                i += 1
                continue
            }

            // Horizontal rule
            if para.isEmpty, isRule(trimmed) { out += "<hr>\n"; i += 1; continue }

            // Table: a row with pipes followed by a separator row.
            if trimmed.hasPrefix("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                flush(&para)
                let header = cells(trimmed)
                let aligns = cells(lines[i + 1]).map(alignment)
                i += 2
                var body: [[String]] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    body.append(cells(lines[i].trimmingCharacters(in: .whitespaces)))
                    i += 1
                }
                out += "<div class=\"table\"><table>\n<thead><tr>"
                for (c, h) in header.enumerated() { out += "<th\(alignAttr(aligns, c))>\(inline(h))</th>" }
                out += "</tr></thead>\n<tbody>\n"
                for row in body {
                    out += "<tr>"
                    for c in 0..<max(header.count, row.count) {
                        let v = c < row.count ? row[c] : ""
                        let label = c < header.count ? Markdown.escape(Markdown.stripInline(header[c])) : ""
                        out += "<td data-label=\"\(label)\"\(alignAttr(aligns, c))>\(inline(v))</td>"
                    }
                    out += "</tr>\n"
                }
                out += "</tbody></table></div>\n"
                plain += ([header] + body).map { $0.map(Markdown.stripInline).joined(separator: " | ") }.joined(separator: "\n") + "\n"
                continue
            }

            // Block quote
            if trimmed.hasPrefix(">") {
                flush(&para)
                var quoted: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    quoted.append(String(t.dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                var inner = Renderer(image: image, link: link)
                inner.usedAnchors = usedAnchors
                inner.run(quoted.joined(separator: "\n"))
                out += "<blockquote>\n\(inner.out)</blockquote>\n"
                plain += inner.plain
                continue
            }

            // Lists
            if listMarker(trimmed) != nil, para.isEmpty || indent(line) == 0 {
                flush(&para)
                var items: [(indent: Int, ordered: Bool, text: String, extra: String)] = []
                while i < lines.count {
                    let l = lines[i]
                    let t = l.trimmingCharacters(in: .whitespaces)
                    if t.isEmpty {
                        // A blank line ends the list unless the next line continues it.
                        if i + 1 < lines.count, listMarker(lines[i + 1].trimmingCharacters(in: .whitespaces)) != nil || indent(lines[i + 1]) >= 2 {
                            i += 1
                            continue
                        }
                        break
                    }
                    // A table inside a list item (indented under it).
                    if !items.isEmpty, indent(l) >= 2, t.hasPrefix("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                        var chunk: [String] = []
                        while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                            chunk.append(lines[i].trimmingCharacters(in: .whitespaces))
                            i += 1
                        }
                        var inner = Renderer(image: image, link: link)
                        inner.run(chunk.joined(separator: "\n"))
                        items[items.count - 1].extra += inner.out
                        plain += inner.plain
                        continue
                    }
                    if let m = listMarker(t) {
                        items.append((indent(l), m.ordered, m.text, ""))
                    } else if !items.isEmpty, indent(l) >= 2 || !isBlockStart(t) {
                        items[items.count - 1].text += " " + t
                    } else {
                        break
                    }
                    i += 1
                }
                renderList(items)
                continue
            }

            para.append(trimmed + (line.hasSuffix("  ") ? "\u{0}" : ""))
            i += 1
        }
        flush(&para)
    }

    mutating func flush(_ para: inout [String]) {
        guard !para.isEmpty else { return }
        let joined = para.map { $0.replacingOccurrences(of: "\u{0}", with: "") + ($0.hasSuffix("\u{0}") ? "\n" : " ") }.joined()
            .trimmingCharacters(in: .whitespaces)
        let html = joined.components(separatedBy: "\n").map { inline($0.trimmingCharacters(in: .whitespaces)) }.joined(separator: "<br>")
        // A paragraph that's only an image becomes a figure.
        if para.count == 1, joined.hasPrefix("!["), joined.hasSuffix(")") {
            out += "<figure>\(html)</figure>\n"
        } else {
            out += "<p>\(html)</p>\n"
        }
        plain += Markdown.stripInline(joined) + "\n"
        para = []
    }

    mutating func renderList(_ items: [(indent: Int, ordered: Bool, text: String, extra: String)]) {
        var stack: [(indent: Int, tag: String)] = []
        for item in items {
            while let top = stack.last, item.indent < top.indent {
                out += "</li></\(top.tag)>\n"
                stack.removeLast()
            }
            let tag = item.ordered ? "ol" : "ul"
            if let top = stack.last, item.indent == top.indent, top.tag != tag {
                // Bullets then numbers at the same level: two separate lists.
                out += "</li></\(top.tag)>\n<\(tag)>\n"
                stack[stack.count - 1].tag = tag
            } else if let top = stack.last, item.indent == top.indent {
                out += "</li>\n"
            } else if stack.last.map({ item.indent > $0.indent }) ?? true {
                stack.append((item.indent, tag))
                out += "<\(tag)>\n"
            }
            out += "<li>\(inline(item.text))\(item.extra)"
            plain += "• " + Markdown.stripInline(item.text) + "\n"
        }
        while let top = stack.popLast() { out += "</li></\(top.tag)>\n" }
    }

    func headingLevel(_ t: String) -> Int? {
        let hashes = t.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), t.count > hashes, t[t.index(t.startIndex, offsetBy: hashes)] == " " else { return nil }
        return hashes
    }

    func isRule(_ t: String) -> Bool {
        let s = t.replacingOccurrences(of: " ", with: "")
        return s.count >= 3 && (Set(s) == ["-"] || Set(s) == ["*"] || Set(s) == ["_"])
    }

    func isTableSeparator(_ l: String) -> Bool {
        let t = l.trimmingCharacters(in: .whitespaces)
        guard t.contains("-"), t.contains("|") else { return false }
        return t.allSatisfy { "|-: ".contains($0) }
    }

    func cells(_ row: String) -> [String] {
        var t = row.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") && !t.hasSuffix("\\|") { t.removeLast() }
        // Split on pipes that aren't escaped or inside code.
        var out: [String] = []
        var cur = ""
        var inCode = false
        var prev: Character = " "
        for ch in t {
            if ch == "`" { inCode.toggle() }
            if ch == "|" && !inCode && prev != "\\" { out.append(cur.trimmingCharacters(in: .whitespaces)); cur = "" } else { cur.append(ch) }
            prev = ch
        }
        out.append(cur.trimmingCharacters(in: .whitespaces))
        return out.map { $0.replacingOccurrences(of: "\\|", with: "|") }
    }

    func alignment(_ sep: String) -> String? {
        let t = sep.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix(":") && t.hasSuffix(":") { return "center" }
        if t.hasSuffix(":") { return "right" }
        return nil
    }

    func alignAttr(_ aligns: [String?], _ c: Int) -> String {
        guard c < aligns.count, let a = aligns[c] else { return "" }
        return " style=\"text-align:\(a)\""
    }

    func listMarker(_ t: String) -> (ordered: Bool, text: String)? {
        if t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("+ ") { return (false, String(t.dropFirst(2))) }
        let digits = t.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 3 {
            let rest = t.dropFirst(digits.count)
            if rest.hasPrefix(". ") || rest.hasPrefix(") ") { return (true, String(rest.dropFirst(2))) }
        }
        return nil
    }

    func isBlockStart(_ t: String) -> Bool {
        headingLevel(t) != nil || t.hasPrefix("|") || t.hasPrefix(">") || t.hasPrefix("```") || isRule(t)
    }
}
