"""How a release is written, without building or publishing anything. Run: python3 -B scripts/test_release.py"""
import shutil, subprocess, sys, tempfile, time, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import release


class Writing(unittest.TestCase):
    def setUp(self):
        self.tree = Path(tempfile.mkdtemp()); self.addCleanup(shutil.rmtree, self.tree)
        (self.tree / 'packaging/macos').mkdir(parents=True)
        for name in release.WRITTEN: shutil.copy(release.ROOT / name, self.tree / name)
        self.log = self.tree / 'CHANGES.md'
        self.log.write_text('# What’s new\n\n## Next\n\n- Chats have **threads**.\n- Faster \\1 search.\n\n## 0.8.0 · December 18, 2026\n\nOlder words.\n')
        (self.tree / 'packaging/macos/version.env').write_text('HILLTOP_VERSION=0.8.0\nHILLTOP_BUILD=12\nHILLTOP_SERVER=https://example.org\n')

    def test_every_place_gets_the_same_words(self):
        version, build, notes = release.write_release(self.tree, 'patch', 'January 2, 2027')
        self.assertEqual((version, build), ('0.8.1', 13))
        self.assertEqual((self.tree / 'packaging/macos/version.env').read_text(), 'HILLTOP_VERSION=0.8.1\nHILLTOP_BUILD=13\nHILLTOP_SERVER=https://example.org\n')
        log, page = self.log.read_text(), (self.tree / 'README.md').read_text()
        self.assertEqual(release.entry(log, 'Next'), '')
        self.assertEqual(release.entry(log, '0.8.1'), notes)
        self.assertEqual(release.entry(log, '0.8.0'), 'Older words.')
        self.assertIn(f'## What’s new in 0.8.1\n\n{notes}\n', page)
        self.assertEqual(page.count('What’s new in'), 1)
        self.assertIn('## What belongs in Hilltop', page)
        self.assertIn(notes, release.release_notes(version, notes))
        # A second release starts from an empty Next, and says so.
        with self.assertRaisesRegex(release.Stop, 'Nothing is under Next'): release.write_release(self.tree, 'patch', 'January 3, 2027')

    def test_versions_only_go_up(self):
        self.assertEqual([release.bump('0.8.9', how) for how in ('patch', 'minor', 'major', '0.10.0')], ['0.8.10', '0.9.0', '1.0.0', '0.10.0'])
        for how in ('0.8.9', '0.7.12'):
            with self.assertRaises(release.Stop): release.bump('0.8.9', how)


class Stopping(unittest.TestCase):
    def test_one_failure_stops_the_rest_and_is_the_one_reported(self):
        self.addCleanup(release.stopping.clear); self.addCleanup(release.causes.clear)
        began = time.monotonic()
        with self.assertRaises(release.Stop):
            release.together(slow=lambda: release.run('sleep', '60'), nested=lambda: release.together(bad=lambda: release.run('sh', '-c', 'sleep 0.3; echo the real reason >&2; exit 3'), other=lambda: release.run('sleep', '60')))
        self.assertLess(time.monotonic() - began, 20)
        self.assertIn('the real reason', str(release.causes[0]))
        self.assertFalse(release.children)


if __name__ == '__main__': unittest.main()
