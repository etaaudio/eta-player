# Stands in for etad on its status socket: one song plays, no sound and no device. What was asked goes to $1.
import json, os, socket, sys, time
P = "/var/run/eta/etad.sock"; os.makedirs(os.path.dirname(P), exist_ok=True)
if os.path.exists(P): os.unlink(P)
s = socket.socket(socket.AF_UNIX); s.bind(P); os.chmod(P, 0o666); os.chmod(os.path.dirname(P), 0o755); s.listen(16)
t0 = time.time()
while True:
    c, _ = s.accept()
    try:
        cmd = c.makefile().readline().strip()
        if cmd not in ("status", "peers", "interfaces"): open(sys.argv[1], "a").write(cmd + "\n")
        r = {"ok": True, "live": True}
        if cmd == "status": r["player"] = {"state": "playing", "index": 0, "count": 4, "track": "02 Window Facing East.flac", "position_s": round(min(60 + time.time() - t0, 150), 1), "duration_s": 214.0, "format": "16-bit", "rate": 44100, "bit_perfect": True}
        c.sendall((json.dumps(r) + "\n").encode())
    except Exception as e: print(e, flush=True)
    finally: c.close()
