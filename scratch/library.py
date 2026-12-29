# The library's index (version 2) for the made-up songs in folder $1, to $2.
import json, os, sys
d, out = sys.argv[1:3]; s = json.load(open(os.path.join(d, "songs.json"))); n = len(s)
c = lambda k: [x[k] for x in s]
os.makedirs(os.path.dirname(out), exist_ok=True)
json.dump(dict(version=2, whole=True, folders=[d], path=[os.path.join(d, x["file"]) for x in s], title=c("title"), artist=c("artist"), album=c("album"), albumArtist=c("artist"), genre=c("genre"), composer=[""] * n,
  changed=[os.path.getmtime(os.path.join(d, x["file"])) - 978307200 for x in s], seconds=[214.0] * n, year=[2024] * n, track=c("track"), bpm=[float(x["bpm"]) for x in s], heard=[False] * n,
  formats=[dict(kind="FLAC", rate=44100, bits=16)], format=[0] * n, key=[-1] * n, day=[0] * n, kbps=[None] * n, lookID=[], hue=[], light=[], things=[], small=[], dated=[], date=[]), open(out, "w"))
