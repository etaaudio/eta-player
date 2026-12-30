# Stands in for etad on its status socket: no sound and no device. What plays is in the file $1 (a name; empty: nothing).
import json, os, socket, sys, time
P = "/var/run/eta/etad.sock"; os.makedirs(os.path.dirname(P), exist_ok=True)
if os.path.exists(P): os.unlink(P)
s = socket.socket(socket.AF_UNIX); s.bind(P); os.chmod(P, 0o666); os.chmod(os.path.dirname(P), 0o755); s.listen(16)
t0 = time.time()
while True:
    c, _ = s.accept()
    try:
        cmd = c.makefile().readline().strip()
        r = {"ok": True, "live": True, "paired": True, "receiver": "Living Room", "state": "STREAMING", "crossfeed": "off", "dither": "auto", "dsd": "auto"}
        name = open(sys.argv[1]).read().strip()
        if cmd == "status" and name: r["player"] = {"state": "playing", "index": 0, "count": 1, "track": name, "position_s": round(min(60 + (time.time() - t0) / 20, 150), 1), "duration_s": 214.0, "format": "16-bit", "rate": 44100, "bit_perfect": True}
        c.sendall((json.dumps(r) + "\n").encode())
    except Exception as e: print(e, flush=True)
    finally: c.close()
