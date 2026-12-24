#!/usr/bin/env python3
"""The backup script with real age, a real server database and a fake ssh.

Everything is temporary. Nothing is scheduled. HILLTOP_BIN names the command.
"""
import datetime as dt
import importlib.util
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

HERE = Path(__file__).resolve().parent
BIN = os.environ.get("HILLTOP_BIN") or str(HERE.parent / "bin/hilltop")
spec = importlib.util.spec_from_file_location("server_backup", HERE / "server-backup.py")
backup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(backup)


class Backup(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.dir = Path(t.name).resolve()
        self.data = self.dir / "server"
        self.start_server(self.data)
        self.ssh = self.dir / "ssh"
        self.server('eval "$command"')
        key = self.dir / "key.txt"
        subprocess.run(["age-keygen", "-o", key], check=True, stderr=subprocess.DEVNULL)
        key.chmod(0o600)
        self.app, self.dest = self.dir / "app", self.dir / "disk/backups"
        self.env = dict(os.environ, HILLTOP_BACKUP_HOME=str(self.app), TMPDIR=str(self.dir))
        self.run_("install", "--destination", self.dest, "--hilltop", BIN, "--identity", key, "--ssh", self.ssh)
        self.config(host="test", server=BIN + " server", data=str(self.data))

    def start_server(self, data):
        """Runs it once, so that it makes its database."""
        p = subprocess.Popen([BIN, "server", "run", "--data", data, "--listen", "127.0.0.1:0"], stdout=subprocess.PIPE)
        p.stdout.readline()
        p.terminate()
        p.wait()
        p.stdout.close()

    def server(self, body):
        self.ssh.write_text('#!/bin/sh\nfor command; do :; done\n' + body + "\n")
        self.ssh.chmod(0o700)

    def config(self, **kw):
        path = self.app / "config.json"
        path.write_text(json.dumps(dict(json.loads(path.read_text()), **kw)))

    def run_(self, *args, ok=True):
        # osascript is not reached: a failure soon after a success is not stale.
        p = subprocess.run([sys.executable, HERE / "server-backup.py", *args], env=self.env, stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL)
        result = json.loads(p.stdout)
        self.assertEqual((p.returncode == 0, result["ok"]), (ok, ok), result)
        return result

    def archives(self):
        return sorted(p.name for p in self.dest.iterdir())

    def test_pull_is_encrypted_and_opens(self):
        r = self.run_("pull")
        self.assertEqual(self.archives(), [r["archive"]])
        for f in (self.dest / r["archive"], self.app / "newest.db.age"):
            self.assertTrue(f.read_bytes().startswith(b"age-encryption.org/"))
            self.assertEqual(self.run_("verify", f)["sha256"], r["snapshot_sha256"])
        self.assertEqual([p.name for p in self.dir.glob("hilltop-*")], [], "plaintext left behind")

    def test_a_bad_snapshot_does_not_count(self):
        good = self.run_("pull")
        for body, error in (('eval "$command" | head -c 9000', "snapshot_check_failed"),
                            ('eval "$command"; exit 1', "snapshot_failed"), ("exit 255", "server_unreachable"),
                            ("exit 0", "snapshot_check_failed")):
            self.server(body)
            self.assertEqual(self.run_("pull", ok=False)["error"], error)
            self.assertEqual(self.archives(), [good["archive"]])
            self.assertEqual(json.loads((self.app / "last-success.json").read_text())["archive"], good["archive"])
            self.run_("verify", self.app / "newest.db.age")

    def test_a_server_that_started_over_does_not_replace_what_it_had(self):
        good = self.run_("pull")
        self.start_server(self.dir / "empty")
        self.config(data=str(self.dir / "empty"))
        self.assertEqual(self.run_("pull", ok=False)["error"], "server_started_over")
        self.assertEqual(self.archives(), [good["archive"]])
        self.assertEqual(self.run_("verify", self.app / "newest.db.age")["epoch"], good["epoch"])
        with mock.patch.object(backup, "APP", self.app), mock.patch.object(backup, "job_loaded", lambda: True):
            self.assertIn("no longer has the data", "".join(backup.problems(backup.load_config())), "told at once")
            new = backup.pull(backup.load_config(), another_server=True)  # as enable does
        self.assertNotEqual(new["epoch"], good["epoch"])
        self.assertEqual(self.run_("pull")["epoch"], new["epoch"])

    def test_verify_wants_the_newest(self):
        old = self.run_("pull")
        (self.dest / old["archive"]).rename(self.dir / "old")
        with sqlite3.connect(self.data / "server.db") as db:
            db.execute("INSERT INTO meta VALUES('test', '1')")
        db.close()
        new = self.run_("pull")
        self.run_("verify")
        (self.dir / "old").replace(self.dest / new["archive"])
        self.assertEqual(self.run_("verify", ok=False)["error"], "not_the_newest_backup")

    def test_a_missing_disk_fails_but_keeps_the_newest_copy_here(self):
        before = self.run_("pull")
        self.config(volume=str(self.dir / "disk"), volume_uuid="x")  # a directory, not a mount
        self.assertEqual(self.run_("pull", ok=False)["error"], "backup_disk_not_mounted")
        self.assertEqual(self.archives(), [before["archive"]])
        self.assertGreaterEqual(json.loads((self.app / "newest.json").read_text())["taken"], before["taken"])
        self.run_("verify", self.app / "newest.db.age")

    def test_watch(self):
        def watch(loaded=True, hours=0):
            with mock.patch.object(backup, "APP", self.app), mock.patch.object(backup, "job_loaded", lambda: loaded), \
                    mock.patch.object(backup, "now", lambda: dt.datetime.now(dt.timezone.utc) + dt.timedelta(hours=hours)):
                return backup.problems(backup.load_config())
        self.assertEqual(watch(), ["no backup has ever succeeded"])
        r = self.run_("pull")
        self.assertEqual(watch(), [])
        self.assertEqual(watch(hours=1.5), [])
        self.assertEqual(watch(loaded=False), ["the hourly job is not loaded"])
        self.server("exit 255")
        self.run_("pull", ok=False)
        self.assertEqual(watch(), [], "one failed hour waits for the next")
        self.assertEqual(watch(hours=3), ["no verified backup for more than two hours (last attempt: server_unreachable)"])
        (self.dest / r["archive"]).unlink()
        self.assertEqual(watch(), ["the newest backup is missing from the backup disk"])
        self.config(volume=str(self.dir / "disk"))
        self.assertEqual(watch(), ["the backup disk is not mounted"])
        self.config(host="")
        self.assertEqual(watch(loaded=False, hours=99), [], "nothing to say before there is a server")

    def test_thinning(self):
        at = dt.datetime(2027, 6, 15, 12, 17, tzinfo=dt.timezone.utc)
        hourly = [at - dt.timedelta(hours=h) for h in range(24 * 500)]
        names = ["hilltop-" + backup.stamp(t) + ".db.age" for t in hourly]
        keep = backup.keepers(names + ["notes.txt"], at)
        self.assertIn("notes.txt", keep)
        self.assertTrue(set(names[:48]) <= keep)
        self.assertEqual(len(keep), 1 + 48 + 28 + 11)  # May and June are already kept as days
        # Thinning every hour as backups arrive ends in the same place.
        kept = set()
        for t, name in zip(reversed(hourly), reversed(names)):
            kept = backup.keepers(kept | {name}, t)
        self.assertEqual(kept, keep - {"notes.txt"})
        self.assertEqual(backup.keepers(names[-1:], at), set(names[-1:]), "the only backup stays, however old")

    @unittest.skipUnless(sys.platform == "darwin" and os.access("/usr/bin/cc", os.X_OK), "macOS launcher only")
    def test_launcher_is_stable_and_runs_pull(self):
        launcher = self.app / backup.LAUNCHER
        self.assertTrue(launcher.is_file())
        before = launcher.stat()
        key = self.dir / "key.txt"
        self.run_("install", "--destination", self.dest, "--hilltop", BIN, "--identity", key, "--ssh", self.ssh)
        after = launcher.stat()
        self.assertEqual((before.st_ino, before.st_mtime_ns), (after.st_ino, after.st_mtime_ns),
                         "re-installing must not rebuild the launcher and void its TCC grant")
        p = subprocess.run([str(launcher)], env=self.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.assertEqual(p.returncode, 0, p.stderr.decode())
        result = json.loads(p.stdout)
        self.assertTrue(result["ok"], result)
        self.assertEqual(self.archives(), [result["archive"]])


if __name__ == "__main__":
    unittest.main()
