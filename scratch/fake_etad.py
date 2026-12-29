# Stands in for etad on its status socket: a made-up player, no sound and no device. State in $1, a log of what was asked in $2.
import json, os, socket, sys, time
state, log = sys.argv[1:3]
P = "/var/run/eta/etad.sock"
os.makedirs(os.path.dirname(P), exist_ok=True)
if os.path.exists(P): os.unlink(P)
s = socket.socket(socket.AF_UNIX); s.bind(P); os.chmod(P, 0o666); os.chmod(os.path.dirname(P), 0o755); s.listen(16)
while True:
    c, _ = s.accept()
    try:
        cmd = c.makefile().readline().strip()
        with open(log, "a") as f: f.write(f"{time.time():.2f} {cmd}\n")
        try: st = json.load(open(state))
        except Exception: st = {}
        r = {"ok": True}
        if cmd == "status":
            if st: r["player"] = {"state": st["state"], "index": 0, "track": st["track"], "position_s": 71.0, "duration_s": 214.0, "format": "16-bit", "rate": 44100, "bit_perfect": True}
        elif cmd == "play toggle" and st:
            st["state"] = "paused" if st["state"] == "playing" else "playing"; json.dump(st, open(state, "w"))
        elif cmd == "play stop": open(state, "w").write("{}")
        c.sendall((json.dumps(r) + "\n").encode())
    except Exception as e: print(e, flush=True)
    finally: c.close()
