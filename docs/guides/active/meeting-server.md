# Running a meeting place server, and losing one

This guide is for an operator. It deploys nothing. Use loopback addresses and temporary directories to try it.

## Run

```sh
hilltop-next server run --data /srv/hilltop --listen 127.0.0.1:7460
```

The data directory must be private (0700) and holds one SQLite database. The first line of output is `{"listening":"http://127.0.0.1:7460"}`. Keep the listener on loopback, behind an HTTPS reverse proxy.

## Behind nginx

Use these settings and `--behind-proxy` together:

```sh
hilltop-next server run --data /srv/hilltop --listen 127.0.0.1:7460 --behind-proxy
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
- **`client_max_body_size`** lets apps give back messages after a restore. The nginx default of 1 MB also refuses long messages.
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
