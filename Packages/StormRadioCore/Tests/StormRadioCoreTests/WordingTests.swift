import XCTest
@testable import StormRadioCore

/// Wording checks against real NWS text (Iowa Environmental Mesonet archive excerpts).
final class WordingTests: XCTestCase {
    let utc = TimeZone(identifier: "UTC")!

    func testTimeText() {
        XCTAssertEqual(TimeText.normalize("At 946 PM CDT, a confirmed tornado"), "At 9:46 PM, a confirmed tornado")
        XCTAssertEqual(TimeText.normalize("At 1213 AM CDT, a large tornado"), "At 12:13 AM, a large tornado")
        XCTAssertEqual(TimeText.normalize("Until 100 AM CDT."), "Until 1:00 AM.")
        XCTAssertEqual(TimeText.normalize("At 825 pm CDT, a 68 mph gust"), "At 8:25 PM, a 68 mph gust")
        XCTAssertEqual(TimeText.normalize("in 2024 AM radio"), "in 2024 AM radio") // not a time
    }

    func testSourceParsing() {
        XCTAssertEqual(SourceInfo.parse("Radar indicated rotation.")?.kind, .radar)
        XCTAssertEqual(SourceInfo.parse("Radar confirmed tornado.")?.kind, .radarConfirmed)
        XCTAssertEqual(SourceInfo.parse("Radar and automated gauges.")?.kind, .radarAndGauges)
        let pub = SourceInfo.parse("Public confirmed tornado.")!
        XCTAssertEqual(pub.kind, .reporter)
        XCTAssertEqual(pub.who, "the public")
        let tws = SourceInfo.parse("Trained weather spotters reported baseball size hail near\n           Duke.")!
        XCTAssertEqual(tws.who, "trained weather spotters")
        XCTAssertEqual(tws.verb, "reported")
        XCTAssertEqual(tws.detail, "baseball size hail near Duke")
        XCTAssertEqual(SourceInfo.parse("NWS employee.")?.who, "an N W S employee")
        XCTAssertEqual(SourceInfo.parse("Emergency management reported.")?.who, "emergency management")
        let sentence = SourceInfo.parse("At 210 AM CST, Wiley Post Airport reported a 66 mph wind gust.")!
        XCTAssertEqual(sentence.kind, .sentence)
        XCTAssertEqual(sentence.spoken, "At 2:10 AM, Wiley Post Airport reported a 66 miles per hour wind gust")
    }

    /// Real tornado emergency statement (NWS Tulsa, May 6 2024).
    static let barnsdall = """
    WWUS54 KTSA 070246
    SVSTSA

    Severe Weather Statement
    National Weather Service Tulsa OK
    946 PM CDT Mon May 6 2024

    OKC113-147-070315-
    /O.CON.KTSA.TO.W.0047.000000T0000Z-240507T0315Z/
    Osage OK-Washington OK-
    946 PM CDT Mon May 6 2024

    ...TORNADO EMERGENCY FOR RURAL FAR EASTERN OSAGE COUNTY...

    ...A TORNADO WARNING REMAINS IN EFFECT UNTIL 1015 PM CDT FOR EAST
    CENTRAL OSAGE AND NORTHERN WASHINGTON COUNTIES...

    At 946 PM CDT, a confirmed large and destructive tornado was located
    4 miles northeast of Barnsdall, moving northeast at 50 mph.

    TORNADO EMERGENCY for Rural Far Eastern Osage county. This is a
    PARTICULARLY DANGEROUS SITUATION. TAKE COVER NOW!

    HAZARD...Deadly tornado.

    SOURCE...Radar confirmed tornado.

    IMPACT...You are in a life-threatening situation. Flying debris may
             be deadly to those caught without shelter.

    Locations in or near the path include...
    Bartlesville...                   Dewey...
    Barnsdall...                      Okesa...

    PRECAUTIONARY/PREPAREDNESS ACTIONS...

    To repeat, a large, extremely dangerous, and potentially deadly
    tornado is on the ground. To protect your life, TAKE COVER NOW!

    &&

    LAT...LON 3676 9581 3673 9581 3649 9617 3655 9626
          3695 9600
    TIME...MOT...LOC 0246Z 210DEG 44KT 3662 9612

    TORNADO...OBSERVED
    TORNADO DAMAGE THREAT...CATASTROPHIC
    MAX HAIL SIZE...1.75 IN

    $$
    """

    func testTextProductParsing() throws {
        let alerts = NWSTextProduct.parse(Self.barnsdall)
        XCTAssertEqual(alerts.count, 1)
        let a = try XCTUnwrap(alerts.first)
        XCTAssertEqual(a.event, "Tornado Warning")
        XCTAssertEqual(a.primaryVTEC?.eventKey, "KTSA.TO.W.0047")
        XCTAssertEqual(a.sent, date("2024-05-07T02:46:00Z"))
        XCTAssertEqual(a.ugc, ["OKC113", "OKC147"])
        XCTAssertEqual(a.areaDesc, "Osage, OK; Washington, OK")
        XCTAssertEqual(a.tornadoDetection, .observed)
        XCTAssertEqual(a.tornadoDamage, .catastrophic)
        XCTAssertEqual(a.maxHailInches, 1.75)
        XCTAssertTrue(a.isTornadoEmergency)
        XCTAssertEqual(a.emergencyArea, "Rural Far Eastern Osage County")
        XCTAssertEqual(a.geometry?.polygons.first?.outer.count, 5)
        XCTAssertEqual(a.motion?.speedKnots, 44)
        XCTAssertEqual(a.locationsImpacted, ["Bartlesville", "Dewey", "Barnsdall", "Okesa"])
        XCTAssertTrue(a.instruction?.hasPrefix("To repeat") ?? false)
    }

    func testTornadoEmergencyWording() throws {
        let a = try XCTUnwrap(NWSTextProduct.parse(Self.barnsdall).first)
        let ph = AlertPhraser(options: PhraseOptions(), template: .standard)
        let bartlesville = GeoPoint(lat: 36.7473, lon: -95.9808)
        let ctx = AlertContext(reference: bartlesville, now: date("2024-05-07T02:47:00Z"), timeZone: TimeZone(identifier: "America/Chicago")!, verb: .inEffect)
        let text = ph.compose(a, ctx)
        XCTAssertTrue(text.hasPrefix("Tornado emergency for Rural Far Eastern Osage County! A tornado warning is in effect for your location."), text)
        XCTAssertTrue(text.contains("At 9:46 PM, a confirmed large and destructive tornado was located 4 miles northeast of Barnsdall, moving northeast at 50 miles per hour."), text)
        XCTAssertTrue(text.contains("Radar confirmed tornado with 1 and three quarter inch, golf ball size hail."), text)
        XCTAssertFalse(text.contains("P D S"), text) // the emergency is said instead
    }

    func testTraditionalThreats() {
        let now = date("2024-05-24T01:52:00Z")
        var svr = makeAlert(sent: now)
        svr.thunderstormDamage = .destructive
        svr.maxHailInches = 2.75
        svr.hailBasis = .observed
        svr.maxWindMPH = 60
        svr.windBasis = .radarIndicated
        svr.description = "At 851 PM CDT, a severe thunderstorm was located 4 miles northwest of Olustee, moving east at 25 mph.\n\nHAZARD...Baseball size hail and 60 mph wind gusts.\n\nSOURCE...Trained weather spotters reported baseball size hail near\n           Duke.\n\nIMPACT...Damage."
        let ph = AlertPhraser(options: PhraseOptions(), template: .standard)
        XCTAssertEqual(ph.threatSentences(svr), ["Trained weather spotters reported baseball size hail near Duke", "Radar indicated 60 mile per hour wind gusts"])

        var tor = makeAlert(event: "Tornado Warning", sent: now)
        tor.tornadoDetection = .radarIndicated
        tor.maxHailInches = 0.75
        XCTAssertEqual(ph.threatSentences(tor), ["Radar indicated tornado with three quarter inch, penny size hail"])

        tor.tornadoDetection = .observed
        tor.description = "SOURCE...Public confirmed tornado.\n\n"
        XCTAssertEqual(ph.threatSentences(tor), ["Confirmed tornado with three quarter inch, penny size hail, reported by the public"])

        var sps = makeAlert(event: "Special Weather Statement", sent: now)
        sps.maxWindMPH = 50
        sps.maxHailInches = 0.25
        XCTAssertEqual(ph.threatSentences(sps), ["Wind gusts up to 50 miles per hour and quarter inch, pea size hail"])

        var svr2 = makeAlert(sent: now)
        svr2.maxWindMPH = 60
        svr2.windBasis = .radarIndicated
        svr2.maxHailInches = 1.0
        svr2.hailBasis = .radarIndicated
        svr2.tornadoDetection = .possible
        XCTAssertEqual(ph.threatSentences(svr2), ["Radar indicated 60 mile per hour wind gusts and 1 inch, quarter size hail", "Tornado possible"])

        var tags = PhraseOptions()
        tags.threatStyle = .tags
        XCTAssertEqual(AlertPhraser(options: tags, template: .standard).threatSentences(svr2),
                       ["Tornado: possible", "Hail: 1 inch, quarter size, radar indicated", "Wind: 60 miles per hour, radar indicated"])
    }

    func testFlashFloodWording() {
        let now = date("2026-11-20T15:04:00Z")
        var ffw = makeAlert(event: "Flash Flood Warning", sent: now)
        ffw.flashFloodDetection = .radarIndicated
        ffw.flashFloodDamage = .considerable
        ffw.description = "* At 1004 AM EST, Doppler radar indicated thunderstorms producing\nheavy rain across the warned area. Between 3 and 5 inches of rain\nhave fallen. Additional rainfall amounts of 2 to 3 inches are\npossible.\n\nSOURCE...Radar indicated."
        let ph = AlertPhraser(options: PhraseOptions(), template: .standard)
        XCTAssertEqual(ph.threatSentences(ffw), ["Radar indicated flash flooding", "Between 3 and 5 inches of rain have fallen"])
        ffw.description = "At 256 AM PST, Doppler radar indicated heavy rain. Between 0.5 and 1 inch of rain has fallen."
        XCTAssertEqual(ffw.rainfallSentence, "Between 0.5 and 1 inch of rain has fallen")
        ffw.flashFloodDetection = .radarAndGauge
        XCTAssertEqual(ph.threatSentences(ffw).first, "Radar and gauges indicate flash flooding")
    }

    func testPDSStyles() {
        let now = date("2024-04-28T05:13:00Z")
        var tor = makeAlert(event: "Tornado Warning", sent: now)
        tor.tornadoDetection = .radarIndicated
        tor.tornadoDamage = .considerable
        let ctx = AlertContext(reference: GeoPoint(lat: 35.2, lon: -97.3), now: now, timeZone: utc)
        XCTAssertTrue(AlertPhraser(options: PhraseOptions(), template: .standard).compose(tor, ctx).hasPrefix("A P D S tornado warning was issued for your location."))
        var spelled = PhraseOptions()
        spelled.pdsStyle = .spelledOut
        XCTAssertTrue(AlertPhraser(options: spelled, template: .standard).compose(tor, ctx).hasPrefix("This is a particularly dangerous situation. A tornado warning was issued for your location."))
    }

    func testUpdateWording() {
        let now = date("2024-05-07T02:17:00Z")
        var old = makeAlert(event: "Tornado Warning", sent: now)
        old.tornadoDetection = .radarIndicated
        var new = old
        new.tornadoDetection = .observed
        new.description = "SOURCE...Law enforcement confirmed tornado.\n\n"
        let ph = AlertPhraser(options: PhraseOptions(), template: .standard)
        let ctx = AlertContext(reference: GeoPoint(lat: 35.2, lon: -97.5), now: now, timeZone: utc, verb: .updated)
        let changes = AlertTracker.diff(old, new)
        XCTAssertTrue(changes.contains { $0.isMajorEscalation })
        XCTAssertEqual(ph.updateLead(new, changes: changes, ctx), "Update on the tornado warning 6 miles east. The tornado is now confirmed, reported by law enforcement.")

        var emergency = new
        emergency.tornadoDamage = .catastrophic
        XCTAssertNil(ph.updateLead(emergency, changes: AlertTracker.diff(new, emergency), ctx)) // leads with "Tornado emergency for ..."
        var ended = emergency
        ended.tornadoDamage = .considerable
        XCTAssertEqual(ph.updateText(ended, changes: AlertTracker.diff(emergency, ended), ctx),
                       "Update on the tornado warning 6 miles east. The tornado emergency has ended. It remains a particularly dangerous situation. It expires in 50 minutes, at 3:07.")
    }

    func testPartialCancelArea() {
        let ph = AlertPhraser(options: PhraseOptions(), template: .standard)
        XCTAssertEqual(ph.cancelledArea("THE TORNADO WARNING FOR SOUTHEASTERN PAWNEE COUNTY IS CANCELLED"), "Southeastern Pawnee County")
        XCTAssertEqual(ph.cancelledArea("THE SEVERE THUNDERSTORM WARNING FOR WEST CENTRAL CAMDEN...SOUTH CENTRAL BRANTLEY AND NORTHEASTERN CHARLTON COUNTIES IS CANCELLED"),
                       "West Central Camden, South Central Brantley and Northeastern Charlton Counties")
    }

    func testSpeechRewriterKeepsPositions() {
        let text = "Winds 40 kt with MLCAPE near 2000 J/kg by 21Z."
        let r = SpeechRewriter.apply(text, rules: SpeechRewriter.jargon)
        XCTAssertEqual(r.text, "Winds 40 knots with mixed layer cape near 2000 joules per kilogram by 21 Z.")
        let ns = r.text as NSString
        // "near" in the new text maps back to "near" in the original.
        XCTAssertEqual(r.originalOffset(ns.range(of: "near").location), (text as NSString).range(of: "near").location)
        // Inside a replacement maps to the start of what it replaced.
        XCTAssertEqual(r.originalOffset(ns.range(of: "layer").location), (text as NSString).range(of: "MLCAPE").location)

        let layer = ns.range(of: "layer")
        XCTAssertEqual(r.originalRange(layer), (text as NSString).range(of: "MLCAPE"))

        let custom = SpeechRewriter.rules(for: [Pronunciation(find: "Mcalester", say: "Mac Alester")])
        XCTAssertEqual(SpeechRewriter.apply("Near McAlester and Mcalester.", rules: custom).text, "Near Mac Alester and Mac Alester.")
    }

    func testSentenceSplitting() {
        let s = SpeechRewriter.sentences("A tornado warning was issued. At 9:46 PM, a tornado was near St. Johns. Radar indicated 1.75 inch hail! It expires at 10.")
        XCTAssertEqual(s.map { $0.text }, ["A tornado warning was issued.", "At 9:46 PM, a tornado was near St. Johns.", "Radar indicated 1.75 inch hail!", "It expires at 10."])
        XCTAssertEqual(s[1].offset, 30)
    }

    func testVoiceStyles() {
        var v = VoiceSettings()
        v.apply(.calm)
        XCTAssertEqual(v.rate, 0.46)
        XCTAssertTrue(v.slowFirstSentence)
    }
}
