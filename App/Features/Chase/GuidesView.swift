import SwiftUI
import WebKit
import ChaseKit
import ChaseLogCore

/// Chase › Guides: the field guides in docs/guides, bundled with the app so they work offline.
struct GuidesView: View {
    @State private var query = ""

    static var guidesRoot: URL? { Bundle.main.url(forResource: "guides", withExtension: nil) }
    static let library: GuideLibrary? = guidesRoot.map { GuideLibrary(root: $0) }

    var body: some View {
        NavigationStack {
            Group {
                if let lib = Self.library, !lib.guides.isEmpty {
                    list(lib)
                } else {
                    ContentUnavailableView("No guides in this build", systemImage: "book.closed",
                                           description: Text("The guides folder wasn't bundled with the app."))
                }
            }
            .navigationTitle("Guides")
        }
    }

    private func list(_ lib: GuideLibrary) -> some View {
        List {
            let q = query.trimmingCharacters(in: .whitespaces)
            if q.count >= 2 {
                let hits = lib.search(q)
                if hits.isEmpty { Text("Nothing found for “\(q)”.").foregroundStyle(.secondary) }
                ForEach(hits) { h in
                    NavigationLink { GuideReaderView(path: h.path, anchor: h.anchor) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.guideTitle + (h.section.map { " › \($0)" } ?? "")).font(.caption).foregroundStyle(.secondary)
                            Text(h.line).lineLimit(3)
                        }
                    }
                }
            } else {
                let groups = lib.guides.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
                ForEach(groups, id: \.self) { g in
                    Section(g) {
                        ForEach(lib.guides.filter { $0.group == g }) { guide in
                            NavigationLink { GuideReaderView(path: guide.path) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(guide.title).font(.headline)
                                    if let w = guide.useWhen { Text(w).font(.callout).foregroundStyle(.secondary) }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Search the guides")
    }
}

/// One guide, rendered to HTML in a web view. Links between guides stay in the app; web links open in Safari.
struct GuideReaderView: View {
    @EnvironmentObject var services: ChaseServices
    @State private var history: [(path: String, anchor: String?)] = []
    @State private var path: String
    @State private var anchor: String?
    @State private var doc: MarkdownDocument?
    @State private var jump: String?
    @AppStorage("chaselog.guideScale") private var userScale = 1.0

    init(path: String, anchor: String? = nil) {
        _path = State(initialValue: path)
        _anchor = State(initialValue: anchor)
    }

    private var scale: Double { userScale * (services.chase.display.glanceMode ? 1.35 : 1) }

    var body: some View {
        Group {
            if let doc {
                GuideWebView(html: GuideLibrary.page(doc, scale: scale, anchor: anchor), jump: $jump) { target in
                    let parts = target.split(separator: "#", maxSplits: 1).map(String.init)
                    let p = parts.first ?? ""
                    let a = parts.count > 1 ? parts[1] : nil
                    if p.isEmpty || p == path {
                        jump = a
                    } else {
                        history.append((path, anchor))
                        open(p, anchor: a)
                    }
                }
            } else {
                ContentUnavailableView("Guide not found", systemImage: "doc.questionmark", description: Text(path))
            }
        }
        .navigationTitle(doc?.title ?? GuidesView.library?.guide(path)?.title ?? "Guide")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !history.isEmpty {
                    Button("Back", systemImage: "chevron.backward.circle") {
                        let last = history.removeLast()
                        open(last.path, anchor: last.anchor)
                    }
                }
                if let doc, !doc.headings.isEmpty {
                    Menu {
                        ForEach(doc.headings.filter { $0.level <= 3 }) { h in
                            Button(String(repeating: "   ", count: max(0, h.level - 2)) + h.text) { jump = h.anchor }
                        }
                    } label: {
                        Label("Contents", systemImage: "list.bullet")
                    }
                }
                Menu {
                    Button("Bigger text", systemImage: "textformat.size.larger") { userScale = min(2.2, userScale + 0.15) }
                    Button("Smaller text", systemImage: "textformat.size.smaller") { userScale = max(0.7, userScale - 0.15) }
                    Button("Normal size") { userScale = 1 }
                } label: {
                    Label("Text size", systemImage: "textformat.size")
                }
            }
        }
        .onAppear { if doc == nil { open(path, anchor: anchor) } }
    }

    private func open(_ p: String, anchor a: String?) {
        path = p
        anchor = a
        doc = GuidesView.library?.render(p)
    }
}

struct GuideWebView: UIViewRepresentable {
    let html: String
    @Binding var jump: String?
    let onGuideLink: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onGuideLink: onGuideLink) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.dataDetectorTypes = [.phoneNumber]
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .systemBackground
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.onGuideLink = onGuideLink
        if context.coordinator.loaded != html {
            context.coordinator.loaded = html
            web.loadHTMLString(html, baseURL: nil)
        }
        if let j = jump {
            let safe = j.replacingOccurrences(of: "'", with: "")
            web.evaluateJavaScript("var e=document.getElementById('\(safe)'); if(e) e.scrollIntoView({behavior:'smooth'});")
            DispatchQueue.main.async { jump = nil }
        }
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        var onGuideLink: (String) -> Void
        var loaded: String?

        init(onGuideLink: @escaping (String) -> Void) { self.onGuideLink = onGuideLink }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { decisionHandler(.allow); return }
            switch url.scheme?.lowercased() {
            case "guide":
                decisionHandler(.cancel)
                let raw = String(url.absoluteString.dropFirst("guide:".count))
                onGuideLink(raw.removingPercentEncoding ?? raw)
            case "http", "https", "tel", "mailto":
                decisionHandler(.cancel)
                if action.navigationType == .linkActivated { UIApplication.shared.open(url) }
            default:
                decisionHandler(.allow)
            }
        }
    }
}
