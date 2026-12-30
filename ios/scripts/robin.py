"""Robin, at the other end of the live check. Opens a chat, writes the link to a file and answers Sam."""
import json, pathlib, struct, subprocess, sys, time, zlib

hilltop, profile, server, link_file = sys.argv[1:]
base = [hilltop, "--profile", profile]
desk = pathlib.Path(link_file).parent / "desk"
desk.mkdir(exist_ok=True)


def picture(name, wide=1200, high=800):
    """A corner of a track, drawn here so that nothing is borrowed."""
    rows = bytearray()
    for y in range(high):
        rows.append(0)
        for x in range(wide):
            away = ((x - 750) ** 2 + (y - 750) ** 2) ** 0.5
            rows += b"\x59\x61\x6b" if 320 < away < 560 else b"\xf4\xf1\xea" if 305 < away < 575 else b"\x7d\xb4\x6c"
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    path = desk / name
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", wide, high, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(bytes(rows), 1)) + chunk(b"IEND", b""))
    return str(path)


def photo(name):
    """A photo the way a phone takes it: it says when and where."""
    path = str(desk / name)
    subprocess.run(["sips", "-s", "format", "jpeg", picture("windmill.png"), "--out", path], check=True, capture_output=True)
    inner = struct.pack(">H", 1) + struct.pack(">HHII", 0x9003, 2, 20, 8 + 2 + 24 + 4 + 18) + bytes(4) + b"2026:07:04 10:11:12\0"
    place = struct.pack(">H", 1) + struct.pack(">HHII", 0x1C, 2, 8, 8 + 2 + 24 + 4 + len(inner) + 18) + bytes(4) + b"Elmwood\0"
    outer = struct.pack(">H", 2) + struct.pack(">HHII", 0x8769, 4, 1, 38) + struct.pack(">HHII", 0x8825, 4, 1, 38 + len(inner)) + bytes(4)
    notes = b"Exif\0\0MM\0*\0\0\0\x08" + outer + inner + place
    plain = pathlib.Path(path).read_bytes()
    pathlib.Path(path).write_bytes(plain[:2] + b"\xff\xe1" + struct.pack(">H", len(notes) + 2) + notes + plain[2:])


def run(*args):
    return json.loads(subprocess.run([*base, *args, "--json"], check=True, capture_output=True, text=True).stdout)


photo("windmill.jpg")
(desk / "laps.csv").write_text("lap,time\n1,12.431\n2,12.206\n")
run("server", "use", server)
run("name", "Robin")
chat = run("start", "Tiny Kart", "--icon", "bird-1")["id"]
run("send", chat, "The track editor lands this week.")
run("bring", chat, "--agent", "Finch", "--icon", "comet-1")
with open(link_file, "w") as out:
    out.write(run("invite", chat, "--history", "all")["url"])

answers = {"Hello from my phone": (0, "Hi Sam, good to see you"), "is the corner fixed?": (0, "Yes, it is fixed"),
           "Show me the corner": (0, "Here it is, with the laps"), "Back in a minute": (6, "Said while you were away"), "Where does the windmill go?": (0, "Beside the last corner"),
           "Answered from the notification": (0, "Got your answer")}
in_thread = {"Where does the windmill go?"}
with_files = {"Show me the corner": ["--file", picture("corner.png"), "--file", str(desk / "laps.csv")]}


def asks():
    looks = [picture(name) for name in ("painterly.png", "pixel.png", "flat.png")]
    words = "# Which look for the start screen?\nAll three run at 60 fps.\n\n" + "".join(f"- [ ] {n} ![]({p})\n" for n, p in zip(("Painterly", "Pixel", "Flat"), looks)) + "\nIf nobody answers: I start on Painterly.\n"
    subprocess.run([*base, "ask", chat, "-", "--as", "Finch"], input=words, check=True, capture_output=True, text=True)


def sound():
    beside = run("start", "Sound", "--in", chat)["id"]
    run("send", beside, "The engine loop clicks at the end.")


def three():
    words = "# Three things before Friday\n\n## Which look?\n- [ ] Painterly\n- [ ] Pixel\n\n## May I move the save files?\n- [ ] Move them\n- [ ] Leave them\n\n## What is the last corner called?\n"
    subprocess.run([*base, "ask", chat, "-", "--as", "Finch"], input=words, check=True, capture_output=True, text=True)

def icon():
    group = run("groups")[0]
    run("send", "Sound", "Pink it is" if group.get("icon") == {"color": "pink"} else f"It is {group.get('icon')}")
    run("icon", group["id"], "--group", "--picture=" + picture("kart.png"))


does = {"Finch may ask three things": three, "Sound needs its own chat": sound, "Finch may ask me": asks, "I can hear it too": lambda: run("send", "Sound", "Good ears"), "Is the group pink?": icon,
        "That was all from me": lambda: run("remove", run("groups")[0]["id"], "Sam")}
heard = set()
listener = subprocess.Popen([*base, "listen", "--json"], stdout=subprocess.PIPE, text=True)
for line in listener.stdout:
    event = json.loads(line)
    message = event.get("message") or {}
    # Sam's note is the last thing Finch waits for.
    if event["type"] == "reacted" and any(len(a.get("each", [])) == 3 for a in message.get("question", {}).get("answers", [])):
        news = f"![Night]({picture('night.png')})\n# Tiny Kart 0.4 is out\nNight races are here.\n\n[See What’s New](https://example.org/0.4)\n"
        subprocess.run([*base, "announce", chat, "-", "--as", "Finch"], input=news, check=True, capture_output=True, text=True)
        print("Finch announced it", flush=True)
    if event["type"] == "reacted" and any(a.get("text") == "With bolder shapes" for a in message.get("question", {}).get("answers", [])) and not message["question"].get("closed"):
        # Sam looks at the answer first.
        time.sleep(6)
        run("close", chat, message["id"], "--choice", "1", "The bold shapes go on the menu.", "--as", "Finch")
        print("Finch closed the question", flush=True)
    if event["type"] != "message" or (message.get("from") or {}).get("mine") or message["id"] in heard:
        continue
    heard.add(message["id"])
    done = [act for said, act in does.items() if said in message.get("text", "")]
    if done:
        done[0]()
        print(f"{message['from']['label']}: {message['text']}", flush=True)
        continue
    for said, (pause, answer) in answers.items():
        if said in message.get("text", ""):
            time.sleep(pause)
            run("send", chat, answer, *with_files.get(said, []), *(["--reply", message["id"]] if said in in_thread else []))
            print(f"{message['from']['label']}: {message['text']} -> {answer}", flush=True)
            break
    else:
        # Whatever Sam sends arrives intact, including photo metadata.
        for file in message.get("files") or []:
            got = pathlib.Path(run("fetch", chat, message["id"], file["id"])[0]["path"]).read_bytes()
            said = f"Got {file['name'].rsplit('.', 1)[-1].lower()}, {'with' if b'Elmwood' in got else 'without'} the place, {'with' if b'2026:07:04 10:11:12' in got else 'without'} the time"
            run("send", chat, said, *(["--reply", message["thread"]] if message.get("thread", message["id"]) != message["id"] else []))
            print(f"{message['from']['label']}: {file['name']}, {len(got)} bytes -> {said}", flush=True)
