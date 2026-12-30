# A list in the middle of an evening, and a listening log, for the made-up songs in folder $1. The list goes to stdout as hex, the log to $2.
import json, os, sys, datetime
d, log = sys.argv[1:3]; s = json.load(open(sys.argv[3])); now = datetime.datetime.now(datetime.timezone.utc)
at = lambda **k: (now - datetime.timedelta(**k)).strftime("%Y-%m-%dT%H:%M:%SZ")
key = lambda x: "\x1f".join([x["artist"], x["album"], x["title"]]).lower()
L = [214, 187, 243, 201, 256, 174, 232, 219, 265, 198, 241, 227, 183, 209, 238, 251, 194]
row = lambda i, mood: dict(path=os.path.join(d, s[i]["file"]), title=s[i]["title"], artist=s[i]["artist"], album=s[i]["album"], format="FLAC 16/44.1", seconds=L[i], **({"mood": mood} if mood else {}))
order = [8, 13, 1, 10, 5, 15, 7, 12, 3, 14, 11, 0, 9]
rows = [row(6, "shuffle"), row(4, None)] + [row(i, "shuffle") for i in order]
print(json.dumps(dict(rows=rows, at=2)).encode().hex())
os.makedirs(os.path.dirname(log), exist_ok=True)
play = lambda i, sec, **k: dict(key=key(s[i]), title=s[i]["title"], artist=s[i]["artist"], album=s[i]["album"], start=at(**k), seconds=float(sec))
end = lambda i, what, **k: dict(choice=what, path=os.path.join(d, s[i]["file"]), title=s[i]["title"], artist=s[i]["artist"], album=s[i]["album"], mood="shuffle", time=at(**k), **({"seconds": 4.0} if what == "skipped" else {}))
out = [play(8, 265, days=400), play(1, 187, days=40), play(1, 187, days=12), play(10, 241, days=9), play(13, 209, days=1, minutes=5), play(5, 174, days=1), play(8, 265, days=1)]
out += [play(6, 232, minutes=16), end(6, "heard", minutes=12), play(0, 214, minutes=11), end(0, "heard", minutes=8), end(3, "skipped", minutes=7), play(4, 256, minutes=6), play(8, 60, minutes=1)]
open(log, "w").write("".join("\n" + json.dumps(x) for x in out))
