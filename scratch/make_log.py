# A made-up listening log: 3 plays of the song that the panel shows, and one of another, all today (or 48 h ago for the first).
import json, datetime as d
a, b = "Bright Cartography", "Atlas of Small Rooms"
now = d.datetime.now(d.timezone.utc)
for title, ago, sec in [("Window Facing East", 48 * 3600, 214), ("Window Facing East", 40, 214), ("Lamp by the Stairs", 30, 190), ("Window Facing East", 20, 1300)]:
    print(json.dumps({"key": "\x1f".join([a, b, title]).lower(), "title": title, "artist": a, "album": b, "start": (now - d.timedelta(seconds=ago)).strftime("%Y-%m-%dT%H:%M:%SZ"), "seconds": sec}))
