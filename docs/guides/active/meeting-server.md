# Running a meeting place server, and losing one

This guide is for an operator. It deploys nothing. Use loopback addresses and temporary directories to try it.

## Run

```sh
hilltop-next server run --data /srv/hilltop --listen 127.0.0.1:7460
```

The data directory must be private (0700) and holds one SQLite database. The first line of output is `{"listening":"http://127.0.0.1:7460"}`. Keep the listener on loopback behind an HTTPS reverse proxy that does not buffer responses, and pass `--behind-proxy` so limits count the caller's address from the last `X-Forwarded-For` entry. Without a proxy that writes that header, never pass it.

The database holds sealed messages, sealed names and hashed credentials. It holds no chat keys. Whoever has it learns which seats share a chat, sizes and times, and nothing that was said.

## Back up

```sh
ssh server 'hilltop-next server snapshot --data /srv/hilltop' > snapshot.db
hilltop-next server check snapshot.db
```

`snapshot` writes a consistent copy to standard output while the server keeps running. `check` proves the file is a whole Hilltop database and prints one line of JSON:

```json
{"ok":true,"epoch":"…","chats":12,"seats":40,"entries":3180,"links":9,"bytes":1048576,"newest_entry_at":1797622928740,"sha256":"…"}
```

It exits 1 with `"ok":false` and a `problem` otherwise. Count a backup only after `check` passes on the backup machine. `newest_entry_at` shows how fresh it is. A snapshot holds only what the server holds, so encrypt it for the metadata's sake and keep it off the server.

[Back up a meeting place server](server-backups.md) does this every hour, with encryption, thinning and alarms.

## Restore

On a fresh machine, into an empty directory:

```sh
hilltop-next server restore --data /srv/hilltop < snapshot.db
hilltop-next server run --data /srv/hilltop --listen 127.0.0.1:7460
```

`restore` refuses a directory that already has a database. It prints the same report as `check`.

## What a restore does to people

A snapshot is older than what people have seen, so a restore goes back in time. The server and the apps repair that between them. Nobody is asked to do anything unless noted here.

- **Every link the snapshot knew is closed, and later ones never existed.** Any of them may have been used or revoked since. Someone holding an unused invitation needs a new one.
- **Messages come back.** Each app gives the server what it holds from after the snapshot, before it sends anything new. The server keeps each message once. People who had read them do not see them as unread again.
- **Leavings and removals come back the same way,** carried by any app that saw them and proved by the signature of whoever left or did the removing.
- **Someone who joined after the snapshot has lost their seat.** Their app keeps their copy of the chat, tells them the server was restored from an earlier backup and asks them to get a new link. When they rejoin they keep their history and their earlier messages are still theirs.
- **A chat started after the snapshot** is started again by the app of whoever started it, with its messages. Its other members need new links.

Know these limits:

- Until the first app that saw a removal reconnects, the restored server does not know about it, and a removed seat that kept its credential could read and post in that chat. The removal is replayed before any later message, so nothing said after the removal is exposed. This window is the price of hourly snapshots. Shorter intervals shrink the chance, and continuous replication of the database would close it.
- A member who left after the snapshot and whose app never runs again is shown as a member until another app that saw them leave reconnects.
- Messages that no surviving app holds are gone.

[Rehearse a restore](server-backups.md#rehearse) before relying on it.
