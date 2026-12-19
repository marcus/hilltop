# Back up a meeting place server, and bring it back

This guide is for an operator with a Mac that stays on. Every hour the Mac pulls a snapshot from the [server](meeting-server.md) over SSH, checks that it opens, encrypts it and keeps it on a backup disk. A backup counts only after the snapshot has passed `server check` and the encrypted file on the disk has been read back and decrypted to the same bytes.

## Set up

You need Python 3.9 or later, [age](https://age-encryption.org), an age identity with mode 0600 (`age-keygen -o ~/.config/age/key.txt`), and SSH access to the server without a password. Connect once by hand first, so its host key is known. **Keep a copy of the age identity somewhere other than this Mac.** Without it no backup can be opened.

```sh
make next
scripts/server-backup.py install --hilltop bin/hilltop \
  --volume /Volumes/Backups --destination /Volumes/Backups/hilltop
```

This puts a copy of the script, the checker and the settings in `~/.local/share/hilltop-backup`. It schedules nothing. Put the real `age` first in `PATH` if a version manager wraps it. Run `install` again after changing the script, or after upgrading or moving `age`.

Then name the server. This is the only step that depends on it, and the only one to repeat if it moves:

```sh
~/.local/share/hilltop-backup/server-backup.py enable server.example \
  --server 'runuser -u hilltop -- /opt/hilltop/hilltop server' --data /srv/hilltop
```

`--server` is how to run the server command there, as the account that owns the data. `enable` takes a backup first. It saves the settings and schedules the hourly job only if that backup works.

## What is kept

- On the backup disk: every backup for 2 days, the last of each day for 30 days and the last of each month for a year.
- On the Mac: `~/.local/share/hilltop-backup/newest.db.age`, replaced each hour. It is written before the backup disk is touched, so it stays current while that disk is away. Include this directory in the Mac's own backups and the newest copy travels with them.

The checked snapshot is on the Mac's internal disk unencrypted for a moment, in a private temporary directory. It holds no readable messages, titles or names of people. Usernames can be read in it. It does hold a secret that the server signs with, so treat an opened backup as private.

## The server's secret

[The secret](meeting-server.md#the-secret) that usernames need is in no snapshot. The first backup fetches it, checks that it is the one the snapshot needs, and keeps it encrypted in `~/.local/share/hilltop-backup/secret-….age`. It isn't put on the backup disk, because whoever has an opened backup and the secret can try out passwords. Include that directory in the Mac's own backups, or copy the file somewhere safe. Every backup checks that this file still opens, and fetches the secret again if it doesn't, such as after a change of age identity. If that fails the backup still counts, and `watch` says that the secret has none.

After updating a server from a version before usernames, run `install` again with the new Hilltop command, so that the checker knows about the secret.

## Know when it stops

```sh
~/.local/share/hilltop-backup/server-backup.py watch    # one line per problem, nothing when well
~/.local/share/hilltop-backup/server-backup.py status   # the newest backup, the last attempt, any problems
~/.local/share/hilltop-backup/server-backup.py verify   # decrypt the newest backup and the secret, check they open and belong together
```

Run `watch` from whatever already alerts you, every few minutes, and alert when its output changes. It reports no verified backup for more than two hours and why, a backup disk that is not mounted, a newest backup missing from the disk, an hourly job that is not loaded, and a secret that has no backup. One failed hour says nothing, because the next usually works. If the server has lost its data and started over, it says so at once. Nothing from that server replaces a backup until you run `enable` again. It is silent until a server is enabled. A failing job also posts a macOS notification once the last good backup is too old, but a job that never runs cannot, so do not rely on that alone.

`disable` stops the job and keeps every backup.

## Restore

On a fresh machine, install the server command and create its account. Then, from the Mac:

```sh
age -d -i ~/.config/age/key.txt ~/.local/share/hilltop-backup/newest.db.age |
  ssh new-server.example 'hilltop server restore --data /srv/hilltop'
age -d -i ~/.config/age/key.txt ~/.local/share/hilltop-backup/secret-….age |
  ssh new-server.example 'hilltop server restore-secret --data /srv/hilltop'
```

Do both before the server first runs there. If there are several secrets, `verify` names the one that the newest backup needs, and `restore-secret` refuses any other. For a backup from [before usernames](meeting-server.md#restore) use the newest secret.

The key stays on the Mac. `restore` checks the snapshot and prints a line with `"ok":true`. It refuses a directory that already has a database, or files one left behind such as `server.db-wal`. Move those aside together. Run it as the account that will run the server. Any older file from the backup disk works in place of `newest.db.age`.

Start the server, point the name at the new machine, and check one client. The apps then [repair what the snapshot missed](meeting-server.md#what-a-restore-does-to-people). Finally run `enable` again for the new machine. Its host key is new, so connect by hand first.

The data is only part of a server. Keep the service definition, proxy configuration, DNS and certificate steps with your own operations notes.

## Rehearse

```sh
make restore-rehearsal
OLD=host-a OLD_BIN=/path/hilltop NEW=host-b NEW_BIN=/path/hilltop make restore-rehearsal
```

Fictional people talk on one server and it is backed up. Messages, a removal and a new member follow. The server is killed and its data deleted, and the newest backup is restored elsewhere. The same people carry on: every message is there once, the removed member and the old invitation stay out, and an agent's listener returns by itself. Without hosts, both servers run on this computer. The second form uses two SSH destinations, with a Hilltop command built for each.

`make backup-test` checks the script alone: damaged and failed snapshots, the secret, a missing disk, thinning and the alarms.
