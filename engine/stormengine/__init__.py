"""Storm chase background engine (spec 05).

Watches local report sources (X, Facebook pages, Bluesky, email alerts, RSS, NWS), publishes a JSON feed for the
app, and sends phone pings through ntfy. See README.md for setup and FEED_FORMAT.md for the feed.
"""

__version__ = "1.0.0"
