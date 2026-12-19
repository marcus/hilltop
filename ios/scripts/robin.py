"""Robin, at the other end of the live check. Opens a chat, writes the link to a file and answers Sam."""
import json, subprocess, sys, time

hilltop, profile, server, link_file = sys.argv[1:]
base = [hilltop, "--profile", profile]


def run(*args):
    return json.loads(subprocess.run([*base, *args, "--json"], check=True, capture_output=True, text=True).stdout)


run("server", "use", server)
run("name", "Robin")
chat = run("start", "Tiny Kart", "--icon", "bird-1")["id"]
run("send", chat, "The track editor lands this week.")
run("bring", chat, "--agent", "Finch", "--icon", "comet-1")
with open(link_file, "w") as out:
    out.write(run("invite", chat, "--history", "all")["url"])

answers = {"Hello from my phone": (0, "Hi Sam, good to see you"), "is the corner fixed?": (0, "Yes, it is fixed"),
           "Back in a minute": (6, "Said while you were away"), "Where does the windmill go?": (0, "Beside the last corner")}
in_thread = {"Where does the windmill go?"}
heard = set()
listener = subprocess.Popen([*base, "listen", "--json"], stdout=subprocess.PIPE, text=True)
for line in listener.stdout:
    event = json.loads(line)
    message = event.get("message") or {}
    if event["type"] != "message" or (message.get("from") or {}).get("mine") or message["id"] in heard:
        continue
    heard.add(message["id"])
    for said, (pause, answer) in answers.items():
        if said in message.get("text", ""):
            time.sleep(pause)
            run("send", chat, answer, *(["--reply", message["id"]] if said in in_thread else []))
            print(f"{message['from']['label']}: {message['text']} -> {answer}", flush=True)
