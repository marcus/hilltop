#!/usr/bin/env python3
"""Tiny Kart, for trying the screens: a server on this computer, made-up people, and one of them for you to be.

  sample.py FOLDER [PORT] [LONG]   LONG more messages go in one chat, to try a long one
  sample.py FOLDER stop

Everything is in FOLDER. Then run the app with HILLTOP_HOME=FOLDER/sam.
"""
import json, os, pathlib, signal, subprocess, sys, time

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
