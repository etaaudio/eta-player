# A list in the middle of an evening, and a listening log, for the made-up songs in folder $1. The list goes to stdout as hex, the log to $2.
import json, os, sys, datetime
d, log = sys.argv[1:3]; s = json.load(open(sys.argv[3])); now = datetime.datetime.now(datetime.timezone.utc); few = len(sys.argv) > 4
at = lambda **k: (now - datetime.timedelta(**k)).strftime("%Y-%m-%dT%H:%M:%SZ")
key = lambda x: "\x1f".join([x["artist"], x["album"], x["title"]]).lower()
L = [214, 187, 243, 201, 256, 174, 232, 219, 265, 198, 241, 227, 183, 209, 238, 251, 194]
row = lambda i, mood: dict(path=os.path.join(d, s[i]["file"]), title=s[i]["title"], artist=s[i]["artist"], album=s[i]["album"], format="FLAC 16/44.1", seconds=L[i], **({"mood": mood} if mood else {}))
order = [8, 13, 1, 10, 5, 15, 7, 12, 3, 14, 11, 0, 9]
rows = [row(6, "calm"), dict(row(4, None), whole=True)] + [dict(row(i, "balanced"), why=[["same_genre"], ["same_genre", "near_tempo"], [], ["near_tempo"]][n % 4]) for n, i in enumerate(order)]
print(json.dumps(dict(rows=rows, at=2)).encode().hex())
os.makedirs(os.path.dirname(log), exist_ok=True)
play = lambda i, sec, **k: dict(key=key(s[i]), title=s[i]["title"], artist=s[i]["artist"], album=s[i]["album"], start=at(**k), seconds=float(sec))
end = lambda i, what, **k: dict(choice=what, path=os.path.join(d, s[i]["file"]), title=s[i]["title"], artist=s[i]["artist"], album=s[i]["album"], mood="balanced", time=at(**k), **({"seconds": 4.0} if what == "skipped" else {}))
import random; random.seed(5)
out = []
if few: out = [play(6, 232, minutes=16), end(6, "heard", minutes=12), play(0, 214, minutes=11), end(0, "heard", minutes=8), end(3, "skipped", minutes=7)]
else:
    for ago in [n for n in range(75, 0, -1) if n in range(1, 6) or n in range(20, 29) or random.random() < 0.55]:
        for k in range(random.randint(2, 9)):
            n = random.choices(range(len(s)), weights=[9 if x["artist"].startswith("Copper") else 5 if x["artist"].startswith("Velvet") else 3 for x in s])[0]; m = 20 + k * 5
            out += [play(n, L[n], days=ago, minutes=m)] + ([end(n, "heard" if random.random() < 0.8 else "skipped", days=ago, minutes=m - 4)] if random.random() < 0.6 else [])
    out += [play(6, 232, minutes=16), end(6, "heard", minutes=12), play(0, 214, minutes=11), end(0, "heard", minutes=8), end(3, "skipped", minutes=7), play(4, 256, minutes=6), play(8, 60, minutes=1)]
open(log, "w").write("".join("\n" + json.dumps(x) for x in out))
