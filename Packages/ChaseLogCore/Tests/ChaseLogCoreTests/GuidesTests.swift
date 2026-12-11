import Foundation
import XCTest
@testable import ChaseLogCore

final class GuidesTests: XCTestCase {
    func testMarkdownBlocks() throws {
        let src = String(decoding: try fixture("sample-guide.md"), as: UTF8.self)
        let doc = Markdown.render(src, image: { "data:" + $0 }, link: { href in href.hasSuffix(".md") || href.contains(".md#") ? "guide:" + href : nil })
        XCTAssertEqual(doc.title, "Sample guide")
        XCTAssertEqual(doc.headings.map(\.anchor), ["sample-guide", "part-one", "part-one-1"])
        let h = doc.html
        XCTAssertTrue(h.contains("<strong>bold</strong>"), h)
        XCTAssertTrue(h.contains("<em>italic</em>"), h)
        XCTAssertTrue(h.contains("<code>code | pipe</code>"), h)
        XCTAssertTrue(h.contains("<a href=\"guide:other.md#part-two\">link</a>"), h)
        XCTAssertTrue(h.contains("<a href=\"https://www.weather.gov/fgf\">https://www.weather.gov/fgf</a>"), h)
        XCTAssertTrue(h.contains("<ul>\n<li>item one</li>\n<li>item two<ul>\n<li>nested <strong>item</strong></li></ul>\n</li>\n<li>item three</li></ul>"), h)
        XCTAssertTrue(h.contains("<ol>\n<li>first</li>\n<li>second</li></ol>"), h)
        XCTAssertTrue(h.contains("<blockquote>"), h)
        XCTAssertTrue(h.contains("<th>YES</th>"), h)
        XCTAssertTrue(h.contains("<td data-label=\"Vehicle\"><strong>Titan</strong></td>"), h)
        XCTAssertTrue(h.contains("<figure><img src=\"data:img/x.svg\" alt=\"A diagram\"></figure>"), h)
        XCTAssertTrue(doc.plainText.contains("stay back 35 ft"))
    }

    func testEscapesHTML() {
        let doc = Markdown.render("Wind <script>alert(1)</script> & \"hail\"")
        XCTAssertTrue(doc.html.contains("&lt;script&gt;"))
        XCTAssertFalse(doc.html.contains("<script>"))
    }

    func testResolveLinks() {
        XCTAssertEqual(GuideLibrary.resolve("tow-eye-lookup.md", from: "recovery/recovery-quick-card.md")?.path, "recovery/tow-eye-lookup.md")
        let r = GuideLibrary.resolve("../damage/ef-scale-field-guide.md#roofs", from: "recovery/x.md")
        XCTAssertEqual(r?.path, "damage/ef-scale-field-guide.md")
        XCTAssertEqual(r?.anchor, "roofs")
        XCTAssertEqual(GuideLibrary.resolve("#part", from: "a/b.md")?.path, "a/b.md")
        XCTAssertNil(GuideLibrary.resolve("https://weather.gov", from: "a/b.md"))
    }

    /// Reads the real docs/guides folder (spec 18's content, bundled into the app).
    func testRealGuides() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: guidesRoot.path), "docs/guides not found")
        let lib = GuideLibrary(root: guidesRoot)
        XCTAssertGreaterThanOrEqual(lib.guides.count, 5)
        XCTAssertEqual(lib.guides.first?.path, "recovery/recovery-hookup-guide.md")
        XCTAssertFalse(lib.guides.contains { $0.path.lowercased().hasSuffix("readme.md") })
        XCTAssertNotNil(lib.guide("recovery/recovery-quick-card.md")?.useWhen)
        for g in lib.guides {
            let doc = try XCTUnwrap(lib.render(g.path), g.path)
            XCTAssertNotNil(doc.title, g.path)
            XCTAssertFalse(doc.html.contains("](") && doc.html.contains("<a href=\"guide:"), "unconverted link in \(g.path)")
            XCTAssertFalse(doc.html.contains("|---"), "table not converted in \(g.path)")
        }
        let hookup = try XCTUnwrap(lib.render("recovery/recovery-hookup-guide.md"))
        XCTAssertTrue(hookup.html.contains("src=\"data:image/svg+xml;base64,"))
        let hits = lib.search("tow eye")
        XCTAssertFalse(hits.isEmpty)
        let page = GuideLibrary.page(hookup, scale: 1.5, anchor: "3-where-to-attach")
        XCTAssertTrue(page.contains("font-size: 25px"))
        XCTAssertTrue(page.contains("getElementById('3-where-to-attach')"))
    }

    func testTowEyeLookup() throws {
        let csv = """
        make,model,years,front_tow_eye,stored,front_cover,thread,notes,confidence,source
        Ford,F-150,2017-2021 manuals,"fixed hooks, no screw-in eye",-,-,-,Use the frame hooks.,manual,https://example.com
        Honda,Civic,2016-2021,"front bumper, right side",tool kit under cargo floor,small square cover,right-hand,"Says ""by hand"".",secondary,https://example.com
        Ford,Escape,2019-2020 manuals,none in manual,-,-,-,Tow truck.,manual,https://example.com
        Ford,Fusion,2013-2020,front right,spare tire well,round cover,left-hand,,manual,x
        """
        let all = TowEyeLookup.parse(csv)
        XCTAssertEqual(all.count, 4)
        let civic = TowEyeLookup.search("honda civic", in: all)
        XCTAssertEqual(civic.map(\.model), ["Civic"])
        XCTAssertEqual(civic[0].notes, "Says \"by hand\".")
        XCTAssertEqual(civic[0].frontCover, "small square cover")
        XCTAssertEqual(TowEyeLookup.search("f150", in: all).map(\.model), ["F-150"])
        XCTAssertEqual(all.first { $0.model == "F-150" }?.stored, "")
        XCTAssertTrue(all.first { $0.model == "Escape" }!.noAttachPoint)
        XCTAssertFalse(all.first { $0.model == "Civic" }!.noAttachPoint)
        XCTAssertTrue(all.first { $0.model == "Fusion" }!.leftHandThread)
        XCTAssertEqual(TowEyeLookup.search("", in: all).count, 4)
        XCTAssertEqual(TowEyeLookup.makes(all), ["Ford", "Honda"])
    }

    func testRealTowEyeCSV() throws {
        let url = guidesRoot.appendingPathComponent("recovery/tow-eye-lookup.csv")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path))
        let all = TowEyeLookup.parse(try String(contentsOf: url, encoding: .utf8))
        XCTAssertGreaterThan(all.count, 40)
        XCTAssertFalse(TowEyeLookup.search("chevy equinox", in: all).isEmpty)
        XCTAssertTrue(all.allSatisfy { !$0.make.isEmpty && !$0.frontTowEye.isEmpty })
    }

    func testCSVReader() {
        let rows = CSVReader.rows("a,b\r\n\"x,y\",\"line\nbreak\"\r\n")
        XCTAssertEqual(rows, [["a", "b"], ["x,y", "line\nbreak"]])
    }
}
