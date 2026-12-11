import email.message
import json
from datetime import timedelta

import feedparser
import pytest

from conftest import FIXTURES
from stormengine.sources import SiteWarning
from stormengine.sources.bluesky import media_flags, post_to_item, post_url
from stormengine.sources.email_imap import message_to_item, vendor_name
from stormengine.sources.facebook_web import check_page as fb_check, parse_articles
from stormengine.sources.rss import entries_to_items
from stormengine.sources.x_web import check_page as x_check, parse_dom, parse_timeline
from stormengine.util import utcnow


def test_x_timeline_json():
    posts = parse_timeline([json.loads((FIXTURES / "x_list_timeline.json").read_text())])
    assert [p["id"] for p in posts] == ["1866000000000000001", "1866000000000000002"]  # repost folded in
    first = posts[0]
    assert first["handle"] == "OmahaScanner" and first["name"] == "Omaha Scanner"
    assert first["photo"] and not first["video"]
    assert "https://example.com/story" in first["text"] and "t.co/pic" not in first["text"]
    assert first["posted"].isoformat().startswith("2026-12-11T20:05")
    second = posts[1]
    assert second["text"].startswith("A long post about flooding") and "280 character" in second["text"]
    assert second["video"]


def test_x_dom_fallback():
    rows = [{"text": "Hail in Fremont", "datetime": "2026-12-11T20:00:00.000Z",
             "href": "https://x.com/WOWT6News/status/123", "user": "WOWT 6 News\n@WOWT6News", "photos": 1,
             "video": False}, {"text": "ad", "href": "https://x.com/i/promoted"}]
    posts = parse_dom(rows)
    assert len(posts) == 1 and posts[0]["id"] == "123" and posts[0]["name"] == "WOWT 6 News" and posts[0]["photo"]


def test_x_warning_pages():
    with pytest.raises(SiteWarning) as e:
        x_check("https://x.com/i/flow/login?redirect", "", [])
    assert e.value.logged_out
    with pytest.raises(SiteWarning):
        x_check("https://x.com/i/lists/1", "Rate limit exceeded", [])
    with pytest.raises(SiteWarning):
        x_check("https://x.com/i/lists/1", "", [429])
    with pytest.raises(SiteWarning):
        x_check("https://x.com/i/lists/1", "Something went wrong. Try reloading.", [], posts_found=0)
    x_check("https://x.com/i/lists/1", "Something went wrong. Try reloading.", [], posts_found=5)  # side panel only


def test_facebook_articles():
    now = utcnow()
    rows = [{"text": "Douglas County Sheriff\n2h\n·\nDeputies are on scene of a rollover with injuries on Highway 6."
                     "\nLike\nComment\nShare\n12\nAll reactions:\n3 comments",
             "links": ["https://www.facebook.com/DouglasCountySheriff/posts/pfbid0abc?__cft__=x&__tn__=y"],
             "photos": 1, "video": False},
            {"text": "Short", "links": []}]
    posts = parse_articles(rows, "Douglas County Sheriff", "https://www.facebook.com/DouglasCountySheriff", now)
    assert len(posts) == 1
    p = posts[0]
    assert p["text"] == "Deputies are on scene of a rollover with injuries on Highway 6."
    assert p["id"] == "pfbid0abc" and p["url"] == "https://www.facebook.com/DouglasCountySheriff/posts/pfbid0abc"
    assert abs((now - p["posted"]) - timedelta(hours=2)) < timedelta(seconds=1)
    assert p["photo"]


def test_facebook_warning_pages():
    with pytest.raises(SiteWarning):
        fb_check("https://www.facebook.com/checkpoint/123", "", 0)
    with pytest.raises(SiteWarning) as e:
        fb_check("https://www.facebook.com/login/?next=x", "", 0)
    assert e.value.logged_out
    with pytest.raises(SiteWarning):
        fb_check("https://www.facebook.com/page", "You’re Temporarily Blocked", 0)
    fb_check("https://www.facebook.com/page", "Posts", 3)


def test_bluesky_post():
    post = {"uri": "at://did:plc:abc/app.bsky.feed.post/3kxyz", "author": {"handle": "scanner.bsky.social",
            "displayName": "Scanner"}, "record": {"text": "Trees down in Fargo", "createdAt": "2026-12-11T20:00:00Z"},
            "indexedAt": "2026-12-11T20:00:01Z",
            "embed": {"$type": "app.bsky.embed.recordWithMedia#view", "media": {"$type": "app.bsky.embed.images#view"}}}
    assert post_url(post) == "https://bsky.app/profile/scanner.bsky.social/post/3kxyz"
    assert media_flags(post) == (True, False)
    it = post_to_item(post, "bsky")
    assert it.id == "bluesky:at://did:plc:abc/app.bsky.feed.post/3kxyz" and it.author == "@scanner.bsky.social"
    assert it.source == "Scanner" and it.has_photo


def test_rss_entries():
    parsed = feedparser.parse((FIXTURES / "iembot.xml").read_bytes())
    items = entries_to_items(parsed, "oax", "NWS Omaha")
    assert len(items) == 2
    lsr = items[0]
    assert lsr.source == "NWS Omaha" and lsr.url.endswith("LSROAX")
    assert "HAIL" in lsr.text and "(LSR)" in lsr.text and "<pre>" not in lsr.text
    assert lsr.posted_at.isoformat().startswith("2026-12-11T20:06")


def test_email_alert():
    msg = email.message.EmailMessage()
    msg["From"] = "Grand Forks County <noreply@onsolve.com>"
    msg["Subject"] = "Road closure: Highway 2 west of Larimore"
    msg["Date"] = "Fri, 11 Dec 2026 14:00:00 -0600"
    msg["Message-ID"] = "<abc@onsolve.com>"
    msg.set_content("Highway 2 is closed west of Larimore due to a ground blizzard.\n\n--\n"
                    "To unsubscribe from these alerts click here.")
    it = message_to_item(msg.as_bytes(), "mail")
    assert it.source == "Grand Forks County (CodeRED alert)"
    assert it.text.startswith("Road closure: Highway 2 west of Larimore\nHighway 2 is closed")
    assert "unsubscribe" not in it.text
    assert it.posted_at.isoformat().startswith("2026-12-11T20:00")
    assert vendor_name("alerts@everbridge.net") == "Everbridge alert"
