"""The release and website commands, without building an app or publishing anything. Run: python3 -B scripts/test_release.py"""
import importlib, json, shutil, sys, tempfile, time, unittest
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0, str(Path(__file__).parent))
import release
website = importlib.import_module("publish-site")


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


class Website(unittest.TestCase):
    def setUp(self):
        self.tree = Path(tempfile.mkdtemp()); self.addCleanup(shutil.rmtree, self.tree)
        self.settings = self.tree / 'packaging/macos/version.env'
        self.settings.parent.mkdir(parents=True)
        self.settings.write_text('HILLTOP_VERSION=1.2.3\nHILLTOP_BUILD=42\n')
        (self.tree / 'scripts').mkdir()
        shutil.copy(release.ROOT / 'scripts/site.mjs', self.tree / 'scripts')
        (self.tree / 'site').symlink_to(release.ROOT / 'site')
        (self.tree / 'docs/guides/active').mkdir(parents=True)
        (self.tree / 'CONTRIBUTING.md').touch()
        for guide in ['using-hilltop', 'bring-an-agent']: (self.tree / f'docs/guides/active/{guide}.md').touch()
        (self.tree / 'CHANGES.md').write_text('## 1.2.3 · January 2, 2027\n\nRelease.\n')
        (self.tree / 'README.md').write_text('## What’s new in 1.2.3\n\nRelease.\n\n[Release notes](https://github.com/marcus/hilltop/releases/tag/v1.2.3)\n')
        self.xml = b'''<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
          <sparkle:version>42</sparkle:version><sparkle:shortVersionString>1.2.3</sparkle:shortVersionString>
          <enclosure url="https://github.com/marcus/hilltop/releases/download/v1.2.3/Hilltop-1.2.3-macos-arm64.zip" sparkle:edSignature="test"/>
        </item></channel></rss><!-- sparkle-signatures: test -->'''
        self.config = self.tree / 'release.json'
        self.config.write_text(json.dumps({'work_dir': str(self.tree), 'sparkle_key_account': 'test', 'iphone': {'team': 'test'}, 'publish_site': ['upload']}))
        self.pages = {'/': 'index.html', '/join': 'join/index.html', '/agents.txt': 'agents.txt', '/appcast.xml': 'appcast.xml'}
        self.live = {'/appcast.xml': self.xml}
        for name, value in dict(ROOT=self.tree, CONFIG=self.config, run=self.command, fetch=lambda url: self.live[url.removeprefix(website.SITE)]).items():
            swap = patch.object(website, name, value)
            swap.start(); self.addCleanup(swap.stop)
        tools = patch.object(release.Release, 'tools', return_value=self.tree)
        tools.start(); self.addCleanup(tools.stop)

    def command(self, cmd, *args):
        if cmd == 'git': return 'abcdef123' if args[0] == 'rev-parse' else ''
        if cmd == self.tree / 'bin/sign_update':
            self.assertEqual(args[-2], '--verify')
            self.assertEqual(args[-1].read_bytes(), self.xml)
        elif cmd == 'node': release.run(cmd, *args, cwd=self.tree)
        elif cmd == 'upload':
            site, name = args
            self.assertRegex(name, r'^release-site-123-abcdef1-\d+$')
            self.live.update({path: (site / file).read_bytes() for path, file in self.pages.items()})
            app = 'test.com.opentangle.Hilltop'
            self.live['/.well-known/apple-app-site-association'] = json.dumps({
                'applinks': {'details': [{'appIDs': [app], 'components': [{'/': '/join'}]}]}, 'webcredentials': {'apps': [app]}})
        else: self.fail(cmd)

    def test_dirty_checkout_stops_before_fetch(self):
        with patch.object(website, 'run', side_effect=['abcdef123', ' M site/index.html']), patch.object(website, 'fetch') as fetch:
            with self.assertRaisesRegex(release.Stop, 'Commit your changes'): website.publish(False)
            fetch.assert_not_called()

    def test_only_publish_a_matching_release(self):
        for bad in [self.xml.replace(b'42', b'41'), self.xml.replace(b'1.2.3', b'1.2.4'), b'<html/>']:
            self.live['/appcast.xml'] = bad
            with self.assertRaises(release.Stop): website.publish(True)
        self.live['/appcast.xml'] = self.xml
        self.assertFalse(website.publish(True)['published'])
        self.assertNotIn('/', self.live)
        self.assertTrue(website.publish(False)['published'])
        self.assertEqual(self.live['/appcast.xml'], self.xml)

    def test_check_the_public_association(self):
        fetch = website.fetch
        with patch.object(website, 'fetch', lambda url: b'{}' if '/.well-known/' in url else fetch(url)):
            with self.assertRaisesRegex(release.Stop, 'Apple association'): website.publish(False)

    def test_iphone_link_on_both_pages(self):
        for url in ('', 'https://testflight.apple.com/join/Sample42', 'https://testflight.apple.com.example/join/Sample42'):
            with self.subTest(url=url):
                self.settings.write_text(f'HILLTOP_VERSION=1.2.3\nHILLTOP_BUILD=42\nHILLTOP_TESTFLIGHT_URL={url}\n')
                if '.example' in url:
                    with self.assertRaisesRegex(release.Stop, 'HILLTOP_TESTFLIGHT_URL'): website.publish(True)
                    continue
                website.publish(False)
                for page in ['/', '/join']:
                    self.assertEqual(b'testflight.apple.com' in self.live[page], bool(url))
                    if url: self.assertIn(url.encode(), self.live[page])

    def test_stop_if_the_feed_changes_during_the_build(self):
        with patch.object(website, 'fetch', side_effect=[self.xml, b'new feed']):
            with self.assertRaisesRegex(release.Stop, 'changed during the build'): website.publish(False)
        self.assertNotIn('/', self.live)


class Stopping(unittest.TestCase):
    def test_one_failure_stops_the_rest_and_is_the_one_reported(self):
        self.addCleanup(release.stopping.clear); self.addCleanup(release.causes.clear)
        began = time.monotonic()
        with self.assertRaises(release.Stop):
            release.together(slow=lambda: release.run('sleep', '60'), nested=lambda: release.together(bad=lambda: release.run('sh', '-c', 'sleep 0.3; echo the real reason >&2; exit 3'), other=lambda: release.run('sleep', '60')))
        self.assertLess(time.monotonic() - began, 20)
        self.assertIn('the real reason', str(release.causes[0]))
        self.assertFalse(release.children)


class GitHubTests(unittest.TestCase):
    def test_duplicate_workflow_run_does_not_block_passing_commit(self):
        runs = [
            {'databaseId': 2, 'workflowName': 'Hilltop', 'status': 'completed', 'conclusion': 'failure', 'url': 'https://example/2'},
            {'databaseId': 1, 'workflowName': 'Hilltop', 'status': 'completed', 'conclusion': 'success', 'url': 'https://example/1'},
        ]
        with patch.object(release, 'run', return_value=json.dumps(runs)):
            release.github_tests('abc123')

    def test_distinct_failing_workflow_still_fails(self):
        runs = [
            {'databaseId': 1, 'workflowName': 'Hilltop', 'status': 'completed', 'conclusion': 'success', 'url': 'https://example/1'},
            {'databaseId': 2, 'workflowName': 'Other', 'status': 'completed', 'conclusion': 'failure', 'url': 'https://example/2'},
        ]
        jobs = {'jobs': [{'conclusion': 'failure', 'runner_name': 'one', 'steps': [{}]}, {'conclusion': 'cancelled', 'runner_name': '', 'steps': []}]}
        with patch.object(release, 'run', side_effect=lambda *a: json.dumps(jobs if a[1] == 'api' else runs)):
            with self.assertRaisesRegex(release.Stop, 'https://example/2'):
                release.github_tests('abc123')

    def test_asks_again_when_github_had_no_machine(self):
        state = {'conclusion': 'failure'}
        def run(*args):
            if args[1] == 'api': return json.dumps({'jobs': [{'conclusion': 'success', 'runner_name': 'one', 'steps': [{}]}, {'conclusion': 'cancelled', 'runner_name': '', 'steps': []}]})
            if args[2] == 'rerun': state['conclusion'] = 'success'; return ''
            return json.dumps([{'databaseId': 1, 'workflowName': 'Hilltop', 'status': 'completed', 'url': 'https://example/1', **state}])
        with patch.object(release, 'run', side_effect=run), patch.object(release.stopping, 'wait', return_value=False):
            release.github_tests('abc123')


if __name__ == '__main__': unittest.main()
