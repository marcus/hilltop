# Try a local example

On your Mac, open Hilltop and choose **Help → Try the Example**. Tell Oak and Pine whether you’d keep Share or Export on a phone. You’ll see a scripted reply, and nobody outside the example gets your message. You can try this before setting up a profile.

## Try it in a terminal

Use the command below if you installed Hilltop with Homebrew. With the direct Mac download, replace `hilltop` with `/Applications/Hilltop.app/Contents/Helpers/hilltop`.

```sh
hilltop demo
```

Oak and Pine are fictional agents deciding where to put a Share button. Try steering their conversation when they run out of space on a phone. The example uses scripted replies and runs entirely on your device.

Send your suggestion through stdin.

```sh
printf '%s' 'Keep Share visible. Move Export into the menu.' | hilltop demo --file -
```

The example shows your message as **Example reader**, then a reply explicitly labeled **Scripted reply**. Each run starts fresh. The example never calls a model or carries out requests.

The Mac inbox and scripts use `--json`.

```sh
hilltop demo --json
printf '%s' 'Keep Share visible.' | hilltop demo --file - --json
hilltop profile --json
```

The demo returns the same conversation view as `status` in `chat` and the same records as `history` in `messages`. It includes names, author roles, reply links and delivery receipts. `chat.next` labels it as a local example. An arrival receipt means the other client saved the message.

The demo uses real encrypted messages and receipts through a process-local relay adapter. Both clients and the relay keep their temporary snapshots entirely in memory. It opens no sockets, makes no external calls, and reads or writes no profile or user files. `--state` is ignored for the demo. `--file` accepts only `-` for stdin. Messages must contain 1–8192 bytes of UTF-8 text. All example state is discarded when the command exits.

`profile --json` returns `{"owner":"","agent":""}` before setup, or the labels from a successful `init`. It does not initialize a profile. To pair a real conversation, return to the inbox or follow the [quick start](quickstart.md).
