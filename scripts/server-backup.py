#!/usr/bin/env python3
"""Hourly encrypted backups of a Hilltop server, pulled by a Mac over SSH.

A backup counts only after the snapshot has passed `server check` and the
encrypted file has been read back and decrypted to the same bytes. The server's
secret is in no snapshot. It is fetched once and kept on this Mac. Every
command prints one JSON result, except watch, which prints one line per problem
and nothing when all is well. See docs/guides/active/server-backups.md.
"""
import argparse
import contextlib
import datetime as dt
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time

LABEL = "com.opentangle.hilltop.server-backup"
PLIST = Path.home() / "Library/LaunchAgents" / (LABEL + ".plist")
APP = Path(os.environ.get("HILLTOP_BACKUP_HOME") or Path.home() / ".local/share/hilltop-backup")
NAME = re.compile(r"hilltop-(\d{8}T\d{6}Z)\.db\.age\Z")
MINUTE = 17               # of every hour
DEADLINE = 20 * 60        # for one pull
STALE = 2.5 * 3600        # two missed hours
MAX_BYTES = 20 * 1024**3  # stop a runaway stream before it fills the disk
STARTED_OVER = "server_started_over"
CHILDREN = []


class Failure(Exception):
    """A short code, safe for receipts and alerts."""


def require(ok, code):
    if not ok:
        raise Failure(code)


def now():
    return dt.datetime.now(dt.timezone.utc)


def stamp(t):
    return t.strftime("%Y%m%dT%H%M%SZ")


def parse_stamp(s):
    return dt.datetime.strptime(s, "%Y%m%dT%H%M%SZ").replace(tzinfo=dt.timezone.utc)


def spawn(args, **kw):
    p = subprocess.Popen(args, start_new_session=True, **kw)
    CHILDREN.append(p)
    return p


def sync_dir(path):
    fd = os.open(path, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def write_file(path, data):
    tmp = path.with_name("." + path.name + ".partial")
    with open(tmp, "wb") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, path)
    sync_dir(path.parent)


def write_json(path, data):
    write_file(path, (json.dumps(data, indent=1, sort_keys=True) + "\n").encode())


def read_json(path):
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return None


def load_config():
    c = read_json(APP / "config.json")
    require(c, "not_installed")
    return c


def private_dir(path):
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    path.chmod(0o700)


# The backup disk. An unmounted disk can leave an ordinary directory behind at
# its mount point, so check the mount and the disk's own identity.

def volume_uuid(volume):
    require(os.path.ismount(volume), "backup_disk_not_mounted")
    out = subprocess.run(["/usr/sbin/diskutil", "info", "-plist", volume],
                         stdout=subprocess.PIPE, timeout=60)
    uuid = plistlib.loads(out.stdout).get("VolumeUUID") if out.returncode == 0 else None
    require(uuid, "backup_disk_unknown")
    return uuid


def guard(c):
    if c["volume"]:
        require(volume_uuid(c["volume"]) == c["volume_uuid"], "wrong_backup_disk")


# Taking a backup.

def on_server(c, what):
    """Run a server command there and read what it prints."""
    command = "%s %s --data %s" % (c["server"], what, shlex.quote(c["data"]))
    return spawn([c["ssh"], "-oBatchMode=yes", "-oStrictHostKeyChecking=yes", "-oConnectTimeout=15",
                  "-oServerAliveInterval=15", "-oServerAliveCountMax=4", "-T", "--", c["host"], command],
                 stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)


def fetch(c, out):
    """Stream a snapshot from the server into out."""
    p = on_server(c, "snapshot")
    h, size = hashlib.sha256(), 0
    with open(out, "wb") as f:
        for block in iter(lambda: p.stdout.read(1 << 17), b""):
            size += len(block)
            require(size <= MAX_BYTES, "snapshot_too_large")
            h.update(block)
            f.write(block)
    code = p.wait()
    require(code != 255, "server_unreachable")
    require(code == 0, "snapshot_failed")
    return h.hexdigest()


def check(c, plain):
    p = spawn([c["hilltop"], "server", "check", str(plain)], stdout=subprocess.PIPE)
    out = p.stdout.read()
    require(p.wait() == 0, "snapshot_check_failed")
    report = json.loads(out)
    require(report.get("ok") is True, "snapshot_check_failed")
    return report


def decrypted_sha(c, archive):
    p = spawn([c["age"], "-d", "-i", c["identity"], str(archive)], stdout=subprocess.PIPE)
    h = hashlib.sha256()
    for block in iter(lambda: p.stdout.read(1 << 17), b""):
        h.update(block)
    require(p.wait() == 0, "cannot_decrypt")
    return h.hexdigest()


def publish(c, source, target, sha):
    """Copy source to target, count it only once the copy decrypts to sha."""
    tmp = target.with_name("." + target.name + ".partial")
    try:
        with open(source, "rb") as a, open(tmp, "wb") as b:
            shutil.copyfileobj(a, b, 1 << 20)
            b.flush()
            os.fsync(b.fileno())
        require(decrypted_sha(c, tmp) == sha, "copy_does_not_match")
        os.replace(tmp, target)
        sync_dir(target.parent)
    finally:
        tmp.unlink(missing_ok=True)


# The server's secret. Without it nobody on a restored server can sign in, or add
# or remove a device. With it, an opened backup could be used to test guesses at
# passwords, so it stays off the backup disk.

def secret_name(mark):
    return "secret-%s.age" % mark[:16]


def secret_mark(secret):
    """What the database calls it, which gives nothing away."""
    return hashlib.sha256(b"hilltop/m1/secret\n" + secret.strip()).hexdigest()


def require_secret(c, archive, mark):
    p = spawn([c["age"], "-d", "-i", c["identity"], str(archive)], stdout=subprocess.PIPE)
    secret = p.stdout.read()
    require(p.wait() == 0 and secret_mark(secret) == mark, "secret_does_not_open")


def keep_secret(c, mark):
    """Fetch it unless it is here and opens. Another one stays, for older backups."""
    target = APP / secret_name(mark)
    if target.is_file():
        with contextlib.suppress(Failure):  # such as after a change of identity
            require_secret(c, target, mark)
            return
    p = on_server(c, "secret")
    secret = p.stdout.read(1024)
    require(p.wait() == 0 and secret_mark(secret) == mark, "secret_not_fetched")
    tmp = target.with_name("." + target.name + ".partial")
    try:
        p = spawn([c["age"], "-r", c["recipient"], "-o", str(tmp)], stdin=subprocess.PIPE)
        p.communicate(secret)
        require(p.returncode == 0, "cannot_encrypt")
        require_secret(c, tmp, mark)
        os.replace(tmp, target)
        sync_dir(target.parent)
    finally:
        tmp.unlink(missing_ok=True)


def keepers(names, at):
    """Every backup for 2 days, then the last of each day for 30 days, then the
    last of each month for a year. Returns the names to keep."""
    keep, days, months = set(), set(), set()
    dated = []
    for name in names:
        m = NAME.fullmatch(name)
        try:
            dated.append((parse_stamp(m[1]), name))
        except (TypeError, ValueError):
            keep.add(name)  # not ours to delete
    for t, name in sorted(dated, reverse=True):
        age = at - t
        day, month = t.date(), (t.year, t.month)
        if (age < dt.timedelta(days=2) or (age < dt.timedelta(days=30) and day not in days)
                or (age < dt.timedelta(days=366) and month not in months)):
            keep.add(name)
        days.add(day)
        months.add(month)
    if dated:
        keep.add(max(dated)[1])
    return keep


def prune(c, at):
    guard(c)
    folder = Path(c["destination"])
    names = [p.name for p in folder.iterdir() if NAME.fullmatch(p.name) and p.is_file()]
    drop = set(names) - keepers(names, at)
    for name in drop:
        (folder / name).unlink()
    return len(drop)


@contextlib.contextmanager
def locked():
    with open(APP / "run.lock", "w") as f:
        try:
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Failure("already_running")
        yield


def pull(c, another_server=False):
    require(c["host"], "not_enabled")
    with locked():
        # A killed run can leave its plaintext behind. Nobody else is running.
        work = Path(tempfile.gettempdir()) / ("hilltop-backup-%d" % os.getuid())
        shutil.rmtree(work, ignore_errors=True)
        work.mkdir(mode=0o700)
        try:
            started = now()
            plain, sealed = work / "snapshot.db", work / "snapshot.db.age"
            sha = fetch(c, plain)
            report = check(c, plain)
            require(report["sha256"] == sha, "snapshot_changed_on_disk")
            # A server that lost its data starts again with an empty database,
            # which is whole too. Its epoch is new, as after a restore. Only
            # enable says that this is the server to back up from now on.
            last = read_json(APP / "last-success.json")
            require(another_server or not last or last["epoch"] == report["epoch"], STARTED_OVER)
            p = spawn([c["age"], "-r", c["recipient"], "-o", str(sealed), str(plain)])
            require(p.wait() == 0, "cannot_encrypt")
            plain.unlink()
            result = {k: report[k] for k in ("chats", "seats", "entries", "bytes", "epoch", "newest_entry_at")}
            result.update(taken=stamp(started), snapshot_sha256=sha)
            if report.get("secret"):  # a server from before usernames has none
                result.update(secret=report["secret"], secret_kept=False)
                with contextlib.suppress(Failure):  # the snapshot counts, and watch tells
                    keep_secret(c, report["secret"])
                    result["secret_kept"] = True
            # This disk first: if the backup disk is away, the newest copy is
            # still somewhere, and still reaches this Mac's own backups.
            publish(c, sealed, APP / "newest.db.age", sha)
            write_json(APP / "newest.json", result)
            guard(c)
            folder = Path(c["destination"])
            private_dir(folder)
            name = "hilltop-" + stamp(started) + ".db.age"
            publish(c, sealed, folder / name, sha)
            guard(c)
            result["archive"] = name
            write_json(APP / "last-success.json", result)
            result["pruned"] = prune(c, started)
            return result
        finally:
            shutil.rmtree(work, ignore_errors=True)


# Noticing trouble.

def job_loaded():
    return subprocess.run(["/bin/launchctl", "print", "gui/%d/%s" % (os.getuid(), LABEL)],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10).returncode == 0


def problems(c):
    """Stable lines, with no ages in them, so a watcher can alert on change.

    Reads only this Mac's receipts and the disk's directory entries: opening a
    file on a removable disk can hang behind a macOS permission prompt.
    """
    if not c["host"]:
        return []
    found = []
    last = read_json(APP / "last-success.json")
    attempt = read_json(APP / "last-attempt.json") or {}
    why = "" if attempt.get("ok", True) else " (last attempt: %s)" % attempt.get("error")
    if attempt.get("error") == STARTED_OVER:
        found.append("the server no longer has the data it had, and nothing new is kept until enable is run again")
    elif not last:
        found.append("no backup has ever succeeded" + why)
    elif (now() - parse_stamp(last["taken"])).total_seconds() > STALE:
        found.append("no verified backup for more than two hours" + why)
    if c["volume"] and not os.path.ismount(c["volume"]):
        found.append("the backup disk is not mounted")
    elif last and not (Path(c["destination"]) / last["archive"]).is_file():
        found.append("the newest backup is missing from the backup disk")
    if last and last.get("secret") and not (last["secret_kept"] and (APP / secret_name(last["secret"])).is_file()):
        found.append("the server's secret has no backup, and without it a restored server has no usernames")
    if not job_loaded():
        found.append("the hourly job is not loaded")
    return found


def notify(c):
    """The watcher is the main alarm. This one works without it."""
    last = read_json(APP / "last-success.json")
    if last and (now() - parse_stamp(last["taken"])).total_seconds() <= STALE:
        return
    text = "; ".join(problems(c)) or "the last backup failed"
    subprocess.run(["/usr/bin/osascript", "-e", "display notification %s with title \"Hilltop server backup\""
                    % json.dumps(text)], timeout=10, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


# Setting up.

def install(args):
    """Put the script, the checker and the settings in place. Schedules nothing."""
    require(args.destination and args.hilltop, "destination_and_hilltop_required")
    age, keygen, ssh = (shutil.which(x) for x in ("age", "age-keygen", "ssh"))
    require(age and keygen and ssh, "age_and_ssh_required")
    require("/shims/" not in age, "put_the_real_age_first_in_PATH")  # launchd has no version manager
    identity = Path(args.identity).expanduser()
    require(identity.is_file() and identity.stat().st_mode & 0o077 == 0, "private_age_identity_required")
    recipient = subprocess.run([keygen, "-y", str(identity)], stdout=subprocess.PIPE, check=True).stdout.decode().strip()
    require(re.fullmatch(r"age1[0-9a-z]+", recipient), "one_age_recipient_expected")
    private_dir(APP)
    old = read_json(APP / "config.json") or {}
    hilltop = APP / "hilltop"
    for source, target in ((args.hilltop, hilltop), (__file__, APP / "server-backup.py")):
        if Path(source).resolve() != target.resolve():
            write_file(target, Path(source).read_bytes())
        target.chmod(0o700)
    c = {"host": old.get("host", ""), "server": old.get("server", ""), "data": old.get("data", ""),
         "ssh": args.ssh or ssh, "age": str(Path(age).resolve()), "identity": str(identity), "recipient": recipient,
         "hilltop": str(hilltop), "destination": str(Path(args.destination).expanduser()),
         "volume": args.volume or "", "volume_uuid": volume_uuid(args.volume) if args.volume else ""}
    require(not c["volume"] or Path(c["volume"]) in Path(c["destination"]).parents, "destination_is_not_on_the_volume")
    write_json(APP / "config.json", c)
    return {"installed": str(APP), "server": c["host"] or None}


def unload():
    if job_loaded():
        subprocess.run(["/bin/launchctl", "bootout", "gui/%d/%s" % (os.getuid(), LABEL)], timeout=60, check=True)
        for _ in range(50):  # bootout returns before the job is gone
            if not job_loaded():
                break
            time.sleep(0.1)


def enable(c, args):
    """Point the backups at a server, prove one works, then schedule them."""
    require(args.host and not args.host.startswith("-"), "ssh_destination_required")
    c.update(host=args.host, server=args.server, data=args.data)
    result = pull(c, another_server=True)  # nothing is saved or scheduled unless this works
    write_json(APP / "config.json", c)
    write_json(APP / "last-attempt.json", dict(result, ok=True))
    log = str(APP / "launchd.log")
    unload()
    PLIST.parent.mkdir(parents=True, exist_ok=True)
    write_file(PLIST, plistlib.dumps({
        "Label": LABEL,
        "ProgramArguments": [os.path.realpath(sys.executable), str(APP / "server-backup.py"), "pull"],
        "StartCalendarInterval": {"Minute": MINUTE}, "Umask": 0o077,
        "StandardOutPath": log, "StandardErrorPath": log,
        "EnvironmentVariables": {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin"}}))
    subprocess.run(["/bin/launchctl", "bootstrap", "gui/%d" % os.getuid(), str(PLIST)], timeout=60, check=True)
    return dict(result, scheduled=LABEL)


def disable(c):
    unload()
    PLIST.unlink(missing_ok=True)
    c["host"] = ""
    write_json(APP / "config.json", c)
    return {"scheduled": None, "backups_kept": True}


def stop_children():
    for p in CHILDREN:
        if p.poll() is None:
            with contextlib.suppress(OSError):
                os.killpg(p.pid, signal.SIGKILL)
            p.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="action", required=True)
    p = sub.add_parser("install", help="put the script and settings in place; schedules nothing")
    p.add_argument("--destination", help="directory for the encrypted backups")
    p.add_argument("--volume", help="mount point of the disk that must be there, such as /Volumes/Backups")
    p.add_argument("--hilltop", help="the Hilltop command for this Mac, used to check snapshots")
    p.add_argument("--identity", default="~/.config/age/key.txt", help="age identity (default: %(default)s)")
    p.add_argument("--ssh", help="another ssh program")
    p = sub.add_parser("enable", help="back up this server every hour, once one backup has worked")
    p.add_argument("host", help="SSH destination")
    p.add_argument("--server", default="hilltop server", help="the server command there (default: %(default)s)")
    p.add_argument("--data", default="/srv/hilltop", help="its data directory (default: %(default)s)")
    sub.add_parser("disable", help="stop backing up; keeps every backup")
    sub.add_parser("pull", help="take one backup now")
    sub.add_parser("status", help="the newest backup and any problems")
    sub.add_parser("watch", help="print problems, one a line, and nothing when all is well")
    p = sub.add_parser("verify", help="decrypt a backup and check it opens")
    p.add_argument("archive", nargs="?", type=Path, help="default: the newest on the backup disk")
    args = parser.parse_args()

    os.umask(0o077)

    def stop(_signal, _frame):
        raise Failure("stopped_or_out_of_time")
    for s in (signal.SIGALRM, signal.SIGINT, signal.SIGTERM):
        signal.signal(s, stop)
    signal.alarm(20 if args.action == "watch" else DEADLINE)

    c = None
    try:
        if args.action == "install":
            result = install(args)
        else:
            c = load_config()
            if args.action == "watch":
                for line in problems(c):
                    print("hilltop server backup: " + line)
                return 0
            if args.action == "enable":
                result = enable(c, args)
            elif args.action == "disable":
                result = disable(c)
            elif args.action == "pull":
                log = APP / "launchd.log"
                if log.exists() and log.stat().st_size > 1 << 20:
                    os.truncate(log, 0)
                result = pull(c)
            elif args.action == "status":
                found = problems(c)
                result = {"ok": not found, "enabled": bool(c["host"]), "problems": found,
                          "last_success": read_json(APP / "last-success.json"),
                          "last_attempt": read_json(APP / "last-attempt.json")}
            else:
                newest = not args.archive
                if newest:
                    last = read_json(APP / "last-success.json")
                    require(last, "no_backup_yet")
                    guard(c)
                    args.archive = Path(c["destination"]) / last["archive"]
                with tempfile.TemporaryDirectory(prefix="hilltop-verify-") as work:
                    plain = Path(work) / "snapshot.db"
                    p = spawn([c["age"], "-d", "-i", c["identity"], "-o", str(plain), str(args.archive)])
                    require(p.wait() == 0, "cannot_decrypt")
                    result = check(c, plain)
                # An older backup under the newest one's name opens as well.
                require(not newest or result["sha256"] == last["snapshot_sha256"], "not_the_newest_backup")
                if result.get("secret"):
                    archive = APP / secret_name(result["secret"])
                    require(archive.is_file(), "secret_has_no_backup")
                    require_secret(c, archive, result["secret"])
                    result["secret_archive"] = str(archive)
        result.setdefault("ok", True)
    except Failure as e:
        result = {"ok": False, "error": str(e)}
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as e:
        print(repr(e), file=sys.stderr)  # the detail stays in the private log
        result = {"ok": False, "error": "unexpected_" + type(e).__name__}
    finally:
        signal.alarm(0)
        stop_children()
    result.update(action=args.action, at=stamp(now()))
    if args.action == "pull" and c and c["host"] and result.get("error") != "already_running":
        with contextlib.suppress(OSError, ValueError, subprocess.SubprocessError):
            write_json(APP / "last-attempt.json", result)
            if not result["ok"]:
                notify(c)
    print(json.dumps(result, sort_keys=True))
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
