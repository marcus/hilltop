#!/usr/bin/env python3
"""Tiny Kart, for trying the screens: a server on this computer, made-up people, and one of them for you to be.

  sample.py FOLDER [PORT] [LONG]   LONG more messages go in one chat, to try a long one
  sample.py FOLDER stop

Everything is in FOLDER. Then run the app with HILLTOP_HOME=FOLDER/sam.
"""
import json, math, os, pathlib, signal, struct, subprocess, sys, time, zlib

here = pathlib.Path(__file__).resolve().parents[2]
hilltop = os.environ.get("HILLTOP_BIN", str(here / "bin/hilltop"))
folder = pathlib.Path(sys.argv[1]).resolve()
pid = folder / "server.pid"
if sys.argv[2:] == ["stop"]:
    os.kill(int(pid.read_text()), signal.SIGTERM); pid.unlink(); sys.exit()
port = sys.argv[2] if len(sys.argv) > 2 else "7497"
long = int(sys.argv[3]) if len(sys.argv) > 3 else 0
if folder.exists() and any(folder.iterdir()): sys.exit("Choose a new folder")
folder.mkdir(parents=True, exist_ok=True)
server = subprocess.Popen([hilltop, "server", "run", "--data", folder / "server", "--listen", f"127.0.0.1:{port}"], stdout=open(folder / "server.log", "w"), stderr=subprocess.STDOUT, start_new_session=True)
pid.write_text(str(server.pid)); time.sleep(0.6)
# Otherwise everyone would land on whatever server has the port already.
if server.poll() is not None: sys.exit((folder / "server.log").read_text())

def run(who, *args, text=None):
    # Never the profile of whoever runs this.
    env = {**os.environ, "HILLTOP_HOME": str(folder / who)}
    at = args.index("--") if "--" in args else len(args)
    done = subprocess.run([hilltop, *args[:at], "--json", *args[at:]], input=text, capture_output=True, text=True, env=env)
    if done.returncode: sys.exit(f"{who} {args}: {done.stdout}{done.stderr}")
    return json.loads(done.stdout)

people = ["robin", "sam", "lee", "noor", "mika", "alex", "iris", "tove"]
icons = dict(robin="bird-50", sam="bird-9", lee="bird-7", noor="bird-13", mika="bird-6", alex="bird-83", iris="bird-3", tove="bird-18")
for p in people:
    run(p, "server", "use", f"http://127.0.0.1:{port}")
agents = {"Finch": ("robin", "sky-9"), "Wren": ("sam", "sky-19"), "Juniper": ("lee", "sky-18"), "Sorrel": ("noor", "sky-40"), "Atlas": ("alex", "sky-39"), "Pixel": ("sam", "sky-5"), "Comet": ("tove", "sky-10")}

def chat(title, *who):
    first = who[0]
    run(first, "start", "--name=" + first.capitalize(), "--icon", icons[first], "--", title)
    for w in who[1:]:
        owner, icon = agents.get(w, (None, None))
        link = run(first, "invite", title, "--history", "all")["url"]
        if owner: run(owner, "join", "-", "--agent=" + w, "--icon", icon, text=link)
        else: run(w, "join", "-", "--name=" + w.capitalize(), "--icon", icons[w], text=link)
def say(title, who, text, *more):
    owner = agents.get(who, (who,))[0]
    return run(owner, "send", title, "-", *(["--as", who] if who in agents else []), *more, text=text)["id"]

chat("Synth plugin", "tove", "Comet", "sam"); say("Synth plugin", "tove", "The filter sweep sounds right at last.")
chat("Robot arm model", "iris", "tove", "sam"); say("Robot arm model", "iris", "Should the gripper have two fingers or three?")
chat("Mika", "mika", "sam"); say("Mika", "mika", "I pushed the new title screen.")
run("sam", "sync")
for title in ("Mika", "Robot arm model", "Synth plugin"): run("sam", "read", title)

chat("Sketchpad app", "noor", "Sorrel", "sam")
lines = ["The brush lags on big canvases.", "Is it the **redraw** or the input? I saw `flush()` twice in the trace.", "Both, I think.\n\n1. Input waits for the last stroke\n2. The redraw covers the whole page", "Here is what I measured:\n```\nstroke  4.1 ms\nredraw 11.8 ms\n```", "Only redrawing what changed brings it to 2 ms. See https://github.com/tinykart/sketchpad/pull/31.", "Nice. Let’s keep the full redraw for undo, because layers can move under it."]
for i in range(long): say("Sketchpad app", ("noor", "Sorrel", "sam")[i % 3], lines[i % len(lines)])
run("sam", "sync"); run("sam", "read", "Sketchpad app")
say("Sketchpad app", "noor", "Undo works across layers now. Can you try it?")

def draw(name, w, h, bend=0.6, grass=(125, 180, 108)):
    """A corner of the track from above, drawn here so that nothing is borrowed."""
    unit, cx, cy, r = min(w, h), w * bend, h * 0.75, min(w, h) * 0.34
    rows = bytearray()
    for y in range(h):
        rows.append(0)
        for x in range(w):
            # In along the bottom, round the corner and out at the top.
            if x <= cx - r and y > cy - r: d, along = abs(y - cy), x
            elif y > cy - r and x > cx - r: a = math.hypot(x - cx + r, y - cy + r); d, along = abs(a - r), cx + math.atan2(y - cy + r, x - cx + r) * r
            else: d, along = abs(x - cx), y
            d /= unit
            if d < 0.004 and along % (unit * 0.12) < unit * 0.06: c = (244, 241, 234)
            elif d < 0.125: c = (89, 97, 107)
            elif d < 0.15: c = (217, 80, 63) if along % (unit * 0.1) < unit * 0.05 else (244, 241, 234)
            else: c = tuple(min(255, v + (9 if x * 14 // w % 2 else 0)) for v in grass)
            rows.extend(c)
    part = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    path = folder / "art" / name; path.parent.mkdir(exist_ok=True)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(bytes(rows))) + part(b"IEND", b""))
    return str(path)
def other(name, size):
    path = folder / "art" / name; path.parent.mkdir(exist_ok=True); path.write_bytes(b"lap,time\n" * (size // 9)); return str(path)
def sent(*paths): return [a for p in paths for a in ("--file", p)]

chat("Track art", "lee", "Juniper", "robin", "sam")
art = say("Track art", "robin", "The kart slides wide here. Can we fix that before Friday’s build?", *sent(draw("corner.png", 800, 500)))
say("Track art", "lee", "Three ways the corner could go. I like the second.", *sent(draw("wide.png", 640, 480, 0.75), draw("tight.png", 640, 480, 0.45, (201, 178, 120)), draw("late.png", 480, 640, 0.6, (150, 180, 205))))
say("Track art", "Juniper", "Lap times for build 48, and the kart with the new wheels.", *sent(other("laps-build-48.csv", 48_200), other("kart-wheels.blend", 1_240_000)))
say("Track art", "robin", "The whole menu on a phone. The notes are at https://github.com/tinykart/kart/blob/main/docs/menu.md", *sent(draw("menu.png", 260, 1040)))
say("Track art", "lee", "The same corner at night.", "--reply", art, *sent(draw("night.png", 640, 400, 0.6, (38, 62, 74))))
run("sam", "sync"); run("sam", "read", "Track art")

chat("Maps API", "alex", "Atlas", "sam"); say("Maps API", "Atlas", "Both sides agree on the route format. All 32 checks pass.")

chat("Tiny Kart", "robin", "Finch", "sam", "Wren", "lee", "Juniper")
first = say("Tiny Kart", "robin", "The kart slides wide on the last corner. Can we fix that before Friday’s build?")
say("Tiny Kart", "Wren", "Here’s the tuning in the current build.\n```\nkart = {\n    \"top_speed\": 28,\n    \"drift_grip\": 0.55,\n}\n```")
say("Tiny Kart", "lee", "I can widen the corner in Blender tonight.", "--reply", first)
say("Tiny Kart", "Finch", "I replayed 200 laps against each idea. At full speed the kart needs 9\u00a0m to turn and the corner gives it 7\u00a0m, which is why braking late never works.\n\n1. **Slow the kart down.** Simple, but the long straight feels dull.\n2. **Raise the drift grip to 0.7.** Same speed and 94% clean laps. It needs new skid marks.\n3. **Widen the corner.** Easier for new players, though we lose the shortcut.\n\nI’d go with the second. We can still change our minds about the corner after Friday.")
say("Tiny Kart", "Juniper", "Agreed. Build 48 passed with 0.7, and it holds 60 frames a second.")
say("Tiny Kart", "Finch", "That would give it 11\u00a0m. Every lap I tried was clean, even without braking.", "--reply", first)
say("Tiny Kart", "sam", "Second one it is. @Wren, can you update the tuning?")
for p in ("robin", "lee"): run(p, "sync")
run("robin", "read", "Tiny Kart"); run("lee", "read", "Tiny Kart"); run("sam", "sync")
print(f"HILLTOP_HOME={folder}/sam")
