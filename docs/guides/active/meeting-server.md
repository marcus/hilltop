# Running a meeting place server, and losing one

This guide is for an operator. It deploys nothing. Use loopback addresses and temporary directories to try it.

## Run

```sh
hilltop server run --data /srv/hilltop --listen 127.0.0.1:7460
```

The data directory must be private (0700). It holds one SQLite database, a folder for the files people send, and [a secret](#the-secret). The first line of output is `{"listening":"http://127.0.0.1:7460"}`. Keep the listener on loopback, behind an HTTPS reverse proxy.

## Behind nginx

Use these settings and `--behind-proxy` together:

```sh
hilltop server run --data /srv/hilltop --listen 127.0.0.1:7460 --behind-proxy
```

```nginx
server {
    listen 443 ssl;
    server_name chat.example.com;
    ssl_certificate     /etc/ssl/chat.example.com/fullchain.pem;
    ssl_certificate_key /etc/ssl/chat.example.com/key.pem;

    client_max_body_size 32m;
    location / {
        proxy_pass http://127.0.0.1:7460;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_buffering off;
        proxy_read_timeout 90s;
    }
}
```

- **The flag and the `X-Forwarded-For` line belong together.** Limits against abuse count by address. Without the flag, everyone shares the proxy's address, so one stranger can use up the limits for all. Without the line, callers can claim any address and no limit holds. The server cannot tell either mistake from normal use.
- **`client_max_body_size`** lets apps give back messages after a restore. The nginx default of 1 MB also refuses long messages and every piece of a file.
- **Buffering off** delivers changes as they happen.
- Each open app holds one connection to nginx and one from nginx to the server, so allow for both in `worker_connections` and the open file limit.

After any change to the proxy, check the limits from another machine. Every request below claims a different address, so it should print `not_found` 30 times and then `rate_limited`. Your own address then waits up to ten minutes before it can open a link.

```sh
for i in $(seq 35); do
  curl -s -H "X-Forwarded-For: 203.0.113.$i" -d '{"proof":""}' \
    https://chat.example.com/v1/links/AAAAAAAAAAAAAAAAAAAAAA/look; echo
done
```

Then open a link from a different network. If that is refused too, the flag is missing.

## What it holds

The database holds sealed messages, sealed names and hashed credentials. It holds no chat keys. Whoever has it learns which seats share a chat, sizes and times, and nothing that was said.

It also holds the [list of each person's devices](meeting-protocol.md#sets), as public keys and sealed names. Whoever has it learns how many devices someone has and when that changed, and not which seats are theirs.

For someone with a username it holds that name, and a sealed note that only their password opens. The whole of it is sealed again with the server's secret, so nobody can use a copy of the database to try out passwords. Someone who has the secret too, or takes over the running server, can.

## The secret

The server makes `secret` in the data directory when it first runs. It is a file of 64 characters that only the server's account can read. **It is in no snapshot, so keep a copy of it elsewhere,** away from the snapshots:

```sh
hilltop server secret --data /srv/hilltop
```

It never changes, so one copy is enough. [The hourly backup](server-backups.md#the-servers-secret) makes one by itself.

If the secret is missing, or belongs to another server, chats go on as before. Nobody can sign in, or add or remove a device, until it is back, and `server run` says so in its second line. The server never replaces a lost one by itself, because what it sealed would then be lost for good. To put it back, stop the server and run:

```sh
hilltop server restore-secret --data /srv/hilltop < secret
```

If it is lost for good, everyone keeps the chats on the devices they have. Nobody can use a username on that server again, or change the list of devices of one they had.

## Files

Files people send are kept sealed in `files` inside the data directory, for 30 days or until their chat ends. They may take up 5 GB in all. `--files-space 20GB` changes that, and `--files-space 0` takes none.

When the room is used up, new files are refused and the sender is told there's no room right now. Messages carry on. Files also stop before they would leave the disk with less than 2 GB free, counting those still on their way, whatever the flag says. The smallest file counts as 64 KB.

The server can't read files, so it can't look for anything in them. If someone reports a chat, this deletes every file in it and leaves the chat itself alone:

```sh
hilltop server delete-files CHAT --data /srv/hilltop
```

CHAT is the 32-character ID that `hilltop chats --json` shows to anyone in the chat. It says how many files it deleted. The server may be running.

## Back up

```sh
ssh server 'hilltop server snapshot --data /srv/hilltop' > snapshot.db
hilltop server check snapshot.db
```

`snapshot` writes a consistent copy to standard output while the server keeps running. `check` proves the file is a whole Hilltop database and prints one line of JSON:

```json
{"ok":true,"epoch":"…","chats":12,"seats":40,"entries":3180,"links":9,"usernames":5,"secret":"…","bytes":1048576,"newest_entry_at":1797622928740,"sha256":"…"}
```

It exits 1 with `"ok":false` and a `problem` otherwise. Count a backup only after `check` passes on the backup machine. `newest_entry_at` shows how fresh it is. `secret` is a hash that says which secret the snapshot needs. A snapshot holds only what the server holds, so encrypt it for the metadata's sake and keep it off the server. It leaves out files people sent.

[Back up a meeting place server](server-backups.md) does this every hour, with encryption, thinning and alarms.

## Restore

On a fresh machine, into an empty directory:

```sh
hilltop server restore --data /srv/hilltop < snapshot.db
hilltop server restore-secret --data /srv/hilltop < secret
hilltop server run --data /srv/hilltop --listen 127.0.0.1:7460
```

`restore` refuses a directory that already has a database. It prints the same report as `check`. `restore-secret` refuses a secret that the database wasn't made with.

**Put the secret back before the server first runs,** also with a snapshot from before usernames. Such a snapshot can't say which secret it needs, and `restore-secret` then takes any. But the apps bring back usernames that were chosen after it, and only the old secret opens those. Without one, the server makes another when it first runs. If that has happened, start again in an empty directory.

## What a restore does to people

A snapshot is older than what people have seen, so a restore goes back in time. The server and the apps repair that between them. Nobody is asked to do anything unless noted here.

- **Every link the snapshot knew is closed, and later ones never existed.** Any of them may have been used or revoked since. Someone holding an unused invitation needs a new one.
- **Messages come back.** Each app gives the server what it holds from after the snapshot, before it sends anything new. The server keeps each message once. People who had read them do not see them as unread again.
- **Leavings and removals come back the same way,** carried by any app that saw them and proved by the signature of whoever left or did the removing.
- **Someone who joined after the snapshot has lost their seat.** Their app keeps their copy of the chat, tells them the server was restored from an earlier backup and asks them to get a new link. When they rejoin they keep their history and their earlier messages are still theirs.
- **A chat started after the snapshot** is started again by the app of whoever started it, with its messages. Its other members need new links.

Know these limits:

- Until the first app that saw a removal reconnects, the restored server does not know about it, and a removed seat that kept its credential could read and post in that chat. The removal is replayed before any later message, so nothing said after the removal is exposed. Anyone the removed person let in meanwhile goes with them. This window is the price of hourly snapshots. Shorter intervals shrink the chance, and continuous replication of the database would close it.
- A member who left after the snapshot and whose app never runs again is shown as a member until another app that saw them leave reconnects.
- Messages that no surviving app holds are gone.
- Files are not in the snapshot. Whoever opened one still has it. Anyone else is told to ask the sender for it again.

[Rehearse a restore](server-backups.md#rehearse) before relying on it.
