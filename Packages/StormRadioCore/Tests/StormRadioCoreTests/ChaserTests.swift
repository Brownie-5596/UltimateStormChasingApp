import XCTest
@testable import StormRadioCore

final class ChaserTests: XCTestCase {
    func testDefaultChasers() {
        let list = ChaserCatalog.defaults
        XCTAssertTrue(list.allSatisfy { $0.youtubeChannelID.hasPrefix("UC") && $0.youtubeChannelID.count == 24 })
        XCTAssertEqual(Set(list.map(\.id)).count, list.count)
        let reed = list.first { $0.id == "reed-timmer" }!
        XCTAssertEqual(reed.channelURL?.absoluteString, "https://www.youtube.com/@ReedTimmerWx")
        XCTAssertEqual(reed.liveURL?.absoluteString, "https://www.youtube.com/@ReedTimmerWx/live")
        XCTAssertEqual(reed.xURL?.absoluteString, "https://x.com/ReedTimmerAccu")
        XCTAssertEqual(list.first { $0.id == "brandon-copic" }?.channelIDs.count, 2)
        XCTAssertNil(list.first { $0.id == "max-velocity" }?.spotterName)
    }

    func testChannelInput() {
        XCTAssertEqual(YouTubeFeed.channelID(fromInput: "UCV6hWxB0-u_IX7e-h4fEBAw"), "UCV6hWxB0-u_IX7e-h4fEBAw")
        XCTAssertEqual(YouTubeFeed.channelID(fromInput: "https://www.youtube.com/channel/UCV6hWxB0-u_IX7e-h4fEBAw/streams"), "UCV6hWxB0-u_IX7e-h4fEBAw")
        XCTAssertNil(YouTubeFeed.channelID(fromInput: "@ReedTimmerWx"))
        XCTAssertEqual(YouTubeFeed.handle(fromInput: "https://www.youtube.com/@ReedTimmerWx/streams"), "ReedTimmerWx")
        XCTAssertEqual(YouTubeFeed.handle(fromInput: "@johnmckinneywx"), "johnmckinneywx")
        XCTAssertEqual(YouTubeFeed.handle(fromInput: "FreddyMcKinney"), "FreddyMcKinney")
        let page = #"<html><head><link rel="canonical" href="https://www.youtube.com/channel/UCWMRFAo3Cvd7W8yQpQwsOQA"></head>"#
        XCTAssertEqual(YouTubeFeed.channelID(fromPage: page), "UCWMRFAo3Cvd7W8yQpQwsOQA")
        XCTAssertEqual(YouTubeFeed.channelID(fromPage: #"..."externalId":"UCZSDkxJS7PRw9V0_Sm6U7jg",..."#), "UCZSDkxJS7PRw9V0_Sm6U7jg")
    }

    func testRSS() throws {
        let videos = YouTubeFeed.parseRSS(try Fixture.data("yt_freddy.xml"))
        XCTAssertEqual(videos.count, 3)
        XCTAssertEqual(videos.first?.title, "🔴 LIVE Storm Chasers - STRONG TORNADO THREAT - Kansas")
        XCTAssertEqual(videos[1].title, "🔴 LIVE Storm Chasers - STRONG TORNADO THREAT - Minnesota & Wisconsin")
        XCTAssertEqual(videos.first?.channelID, "UCZSDkxJS7PRw9V0_Sm6U7jg")
        XCTAssertEqual(videos.first?.id.count, 11)
        XCTAssertTrue(videos.allSatisfy(\.titleSaysLive))
        XCTAssertEqual(videos.first?.liveFrameURL(refresh: 7).absoluteString, "https://i.ytimg.com/vi/\(videos[0].id)/hqdefault_live.jpg?r=7")
    }

    func testLiveGuessAndAPI() {
        let now = Date()
        var v = YouTubeVideo(id: "abc", channelID: "UC1", title: "🔴 LIVE Storm Chasers - Kansas", published: now.addingTimeInterval(-3600))
        XCTAssertEqual(YouTubeFeed.guess(v, now: now), .live)
        v.published = now.addingTimeInterval(-20 * 3600)
        XCTAssertEqual(YouTubeFeed.guess(v, now: now), .ended)
        let archive = YouTubeVideo(id: "x", channelID: "UC1", title: "Chasing Supercells - Live As It Happened - 7/3/24", published: now)
        XCTAssertEqual(YouTubeFeed.guess(archive, now: now), .none)

        let json = """
        {"items":[{"id":"abc","snippet":{"liveBroadcastContent":"live"},"liveStreamingDetails":{"actualStartTime":"2026-11-29T22:00:00Z","concurrentViewers":"1234"}},
                  {"id":"def","snippet":{"liveBroadcastContent":"upcoming"},"liveStreamingDetails":{"scheduledStartTime":"2026-11-30T20:00:00Z"}},
                  {"id":"ghi","snippet":{"liveBroadcastContent":"none"},"liveStreamingDetails":{"actualStartTime":"2026-11-28T20:00:00Z","actualEndTime":"2026-11-28T23:00:00Z"}}]}
        """
        var list = [
            YouTubeVideo(id: "abc", channelID: "UC1", title: "STORM CHASE MODE ACTIVATED", published: now),
            YouTubeVideo(id: "def", channelID: "UC1", title: "Chase day tomorrow", published: now),
            YouTubeVideo(id: "ghi", channelID: "UC1", title: "🔴 LIVE yesterday", published: now),
        ]
        YouTubeFeed.applyAPI(Data(json.utf8), to: &list)
        XCTAssertEqual(list.map(\.status), [.live, .upcoming, .ended])
        XCTAssertEqual(list[0].viewers, 1234)
        XCTAssertEqual(list[1].scheduledStart, WxDate.iso("2026-11-30T20:00:00Z"))
        XCTAssertTrue(list.allSatisfy(\.statusConfirmed))
        let url = YouTubeFeed.apiURL(ids: ["abc", "def"], key: "KEY").absoluteString
        XCTAssertTrue(url.hasPrefix("https://www.googleapis.com/youtube/v3/videos?part=snippet,liveStreamingDetails&id=abc,def"), url)
    }

    static let placefile = """
    Refresh: 1
    Title: Spotter Network Positions (96dpi) - All
    Object: 35.2200000,-97.4400000
    Icon: 0,0,000,6,2,"Test Chaser One\\n2026-11-30 00:39:27 UTC\\nSTATIONARY\\nPhone: 5550100\\nEmail: one@example.com\\nWeb: https://www.youtube.com/@TestChaserOne"
    Text: 15, 10, 1, "Test Chaser One"
    End:
    Object: 36.0000000,-98.0000000
    Icon: 0,0,270,2,15,"Freddy McKinney (FM)\\n2026-11-30 00:41:54 UTC\\nHeading: W (270)\\nNote: Chasing in Kansas"
    Text: 15, 10, 1, "Freddy McKinney"
    End:
    """

    func testSpotterPositions() {
        let p = SpotterNetworkFeed.parsePositions(Self.placefile)
        XCTAssertEqual(p.count, 2)
        XCTAssertEqual(p[0].name, "Test Chaser One")
        XCTAssertEqual(p[0].point, GeoPoint(lat: 35.22, lon: -97.44))
        XCTAssertNil(p[0].heading)
        XCTAssertTrue(p[0].hasStream)
        XCTAssertEqual(p[0].webURL?.absoluteString, "https://www.youtube.com/@TestChaserOne")
        XCTAssertEqual(p[1].heading, 270)
        XCTAssertEqual(p[1].note, "Chasing in Kansas")
        XCTAssertEqual(p[1].time, WxDate.iso("2026-11-30T00:41:54Z"))
        // Contact details aren't kept anywhere.
        XCTAssertFalse("\(p)".contains("5550100"))
        XCTAssertFalse("\(p)".contains("example.com"))
        let freddy = ChaserCatalog.defaults.first { $0.id == "freddy-mckinney" }!
        XCTAssertEqual(SpotterNetworkFeed.position(for: freddy, in: p)?.point, GeoPoint(lat: 36, lon: -98))
    }

    func testMonitorGoLive() async throws {
        let stub = StubFetcher()
        let now = Date()
        let iso = ISO8601DateFormatter()
        func feed(_ title: String, id: String, minutesAgo: Double) -> String {
            """
            <feed><title>Freddy McKinney</title><entry><id>yt:video:\(id)</id><yt:videoId>\(id)</yt:videoId><yt:channelId>UCZSDkxJS7PRw9V0_Sm6U7jg</yt:channelId>
            <title>\(title)</title><link rel="alternate" href="https://www.youtube.com/watch?v=\(id)"/>
            <published>\(iso.string(from: now.addingTimeInterval(-minutesAgo * 60)))</published></entry></feed>
            """
        }
        stub.set("/feeds/videos.xml", feed("Chasing recap", id: "old00000001", minutesAgo: 3000))
        stub.set("/feeds/gr.txt", Self.placefile)
        var settings = ChaserSettings(list: ChaserCatalog.defaults.filter { $0.id == "freddy-mckinney" }, liveAlerts: .speak)
        settings.showSpotters = true
        let monitor = ChaserMonitor(settings: settings, client: WeatherClient(fetcher: stub))
        let first = await monitor.refresh(now: now, from: GeoPoint(lat: 35.22, lon: -97.44))
        XCTAssertTrue(first.isEmpty)
        var state = await monitor.states["freddy-mckinney"]
        XCTAssertNil(state?.live)
        XCTAssertEqual(state?.position?.heading, 270)

        stub.set("/feeds/videos.xml", feed("🔴 LIVE Storm Chasers - STRONG TORNADO THREAT - Kansas", id: "live0000001", minutesAgo: 5))
        let second = await monitor.refresh(now: now, from: GeoPoint(lat: 35.22, lon: -97.44))
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(second.first?.spokenText, "Freddy McKinney is live: LIVE Storm Chasers - STRONG TORNADO THREAT - Kansas. 62 miles to your northwest.")
        state = await monitor.states["freddy-mckinney"]
        XCTAssertEqual(state?.live?.id, "live0000001")
        // Not repeated.
        let third = await monitor.refresh(now: now, from: nil)
        XCTAssertTrue(third.isEmpty)
        let ordered = await monitor.ordered
        XCTAssertEqual(ordered.first?.chaser.id, "freddy-mckinney")
    }
}
