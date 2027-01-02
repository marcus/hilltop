"""The release commands for the Mac and for Linux, and the website's, without building an app or publishing anything. Run: python3 -B scripts/test_release.py"""
import importlib, json, os, re, shutil, subprocess, sys, tempfile, time, unittest
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0, str(Path(__file__).parent))
import release
website = importlib.import_module("publish-site")
linux = importlib.import_module("linux-release")
android = importlib.import_module("android-release")
coordinator = importlib.import_module("release-all")


class AllApps(unittest.TestCase):
    def test_empty_retry_never_becomes_a_full_release(self):
        # Keep --only even with no arguments, so argparse rejects it.
        cmd = subprocess.check_output(['make', '-n', 'release-all', 'ONLY='], cwd=release.ROOT, text=True)
        self.assertIn('--only', cmd.split())
        with patch.object(coordinator, 'launch') as build:
            with self.assertRaises(release.Stop): coordinator.release_all('patch', False, [])
            build.assert_not_called()

    def test_rehearsal_uses_the_new_version_and_continues_after_a_failure(self):
        calls = []
        def build(tree, platform, how, dry):
            calls.append((tree, platform, how, dry))
            if platform == 'windows': return {'ok': False, 'problem': 'No installer'}
            return {'ok': True, 'commit': 'candidate', 'version': '1.2.3'}
        with patch.object(coordinator, 'launch', build), patch.object(coordinator, 'rehearsal') as checkout:
            checkout.return_value.__enter__.return_value = 'candidate tree'
            result = coordinator.release_all('minor', True, None)
            checkout.assert_called_once_with('candidate')
        self.assertFalse(result['ok'])
        self.assertEqual(calls[0], (release.ROOT, 'mac', 'minor', True))
        self.assertEqual(calls[1:], [('candidate tree', p, 'minor', True) for p in ('linux', 'windows', 'android', 'testflight')])

    def test_mac_failure_stops_publication_and_retry_is_selective(self):
        with patch.object(coordinator, 'launch', return_value={'ok': False, 'problem': 'Stopped'}) as build:
            self.assertFalse(coordinator.release_all('minor', False, None)['ok'])
            build.assert_called_once_with(release.ROOT, 'mac', 'minor', False)
            build.reset_mock()
            coordinator.release_all('patch', False, ['android'])
            build.assert_called_once_with(release.ROOT, 'android', 'patch', False)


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
        self.beside = {system: self.tree / f'everywhere/{system}/version.env' for system in ('linux', 'windows', 'android')}
        for system, settings in self.beside.items():
            settings.parent.mkdir(parents=True)
            extra = 'HILLTOP_ANDROID_BUILD=0\n' if system == 'android' else ''
            settings.write_text(f'HILLTOP_{system.upper()}_VERSION=\n{extra}')
        (self.tree / 'site').symlink_to(release.ROOT / 'site')
        (self.tree / 'docs/guides/active').mkdir(parents=True)
        (self.tree / 'CONTRIBUTING.md').touch()
        for guide in ['using-hilltop', 'bring-an-agent', 'meeting-cli']: (self.tree / f'docs/guides/active/{guide}.md').touch()
        (self.tree / 'CHANGES.md').write_text('## 1.2.3 · January 2, 2027\n\nRelease.\n')
        (self.tree / 'README.md').write_text('## What’s new in 1.2.3\n\nRelease.\n\n[Release notes](https://github.com/marcus/hilltop/releases/tag/v1.2.3)\n')
        self.xml = b'''<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
          <sparkle:version>42</sparkle:version><sparkle:shortVersionString>1.2.3</sparkle:shortVersionString>
          <enclosure url="https://github.com/marcus/hilltop/releases/download/v1.2.3/Hilltop-1.2.3-macos-arm64.zip" sparkle:edSignature="test"/>
        </item></channel></rss><!-- sparkle-signatures: test -->'''
        self.config = self.tree / 'release.json'
        self.config.write_text(json.dumps({'work_dir': str(self.tree), 'sparkle_key_account': 'test', 'iphone': {'team': 'test'}, 'publish_site': ['upload']}))
        self.pages = {'/': 'index.html', '/join': 'join/index.html', '/agents.txt': 'agents.txt', '/arch.sh': 'arch.sh', '/cli.sh': 'cli.sh', '/windows.ps1': 'windows.ps1', '/appcast.xml': 'appcast.xml', '/.well-known/assetlinks.json': '.well-known/assetlinks.json'}
        self.live = {'/appcast.xml': self.xml}
        for name, value in dict(ROOT=self.tree, CONFIG=self.config, run=self.command, fetch=lambda url: self.live[url.removeprefix(website.SITE)]).items():
            swap = patch.object(website, name, value)
            swap.start(); self.addCleanup(swap.stop)
        tools = patch.object(release.Release, 'tools', return_value=self.tree)
        tools.start(); self.addCleanup(tools.stop)

    def command(self, cmd, *args, **kw):
        if cmd == 'git': return 'abcdef123' if args[0] == 'rev-parse' else ''
        if cmd == self.tree / 'bin/sign_update':
            self.assertEqual(args[-2], '--verify')
            self.assertEqual(args[-1].read_bytes(), self.xml)
        elif cmd == 'node': release.run(cmd, *args, cwd=self.tree, **kw)
        elif cmd == 'upload':
            site, name = args
            self.assertRegex(name, r'^release-site-123-abcdef1-\d+$')
            self.live.update({path: (site / file).read_bytes() for path, file in self.pages.items() if (site / file).exists()})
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

    def test_android_assetlinks_from_settings(self):
        fp = ':'.join(['AA'] * 32)
        self.config.write_text(json.dumps({'work_dir': str(self.tree), 'sparkle_key_account': 'test', 'iphone': {'team': 'test'}, 'publish_site': ['upload'], 'android_sha256': fp}))
        website.publish(False)
        links = json.loads(self.live['/.well-known/assetlinks.json'])
        self.assertEqual(links[0]['target']['package_name'], 'com.opentangle.hilltop')
        self.assertEqual(links[0]['target']['sha256_cert_fingerprints'], [fp])
        fetch = website.fetch
        with patch.object(website, 'fetch', lambda url: b'[]' if 'assetlinks.json' in url else fetch(url)):
            with self.assertRaisesRegex(release.Stop, 'assetlinks.json|Android asset links'): website.publish(False)

    def test_iphone_link_on_both_pages(self):
        # The homepage shows the link as a code too, and that is a picture of one link.
        drawn = (release.ROOT / 'site/testflight.svg').read_text().split('data-opens="')[1].split('"')[0]
        self.settings.write_text('HILLTOP_VERSION=1.2.3\nHILLTOP_BUILD=42\nHILLTOP_TESTFLIGHT_URL=https://testflight.apple.com/join/Sample42\n')
        with self.assertRaisesRegex(release.Stop, 'testflight.svg'): website.publish(True)
        for url in ('', drawn, 'https://testflight.apple.com.example/join/Sample42'):
            with self.subTest(url=url):
                self.settings.write_text(f'HILLTOP_VERSION=1.2.3\nHILLTOP_BUILD=42\nHILLTOP_TESTFLIGHT_URL={url}\n')
                if '.example' in url:
                    with self.assertRaisesRegex(release.Stop, 'HILLTOP_TESTFLIGHT_URL'): website.publish(True)
                    continue
                website.publish(False)
                for page in ['/', '/join']:
                    self.assertEqual(b'testflight.apple.com' in self.live[page], bool(url))
                    if url: self.assertIn(url.encode(), self.live[page])

    def test_an_app_beside_the_mac_shows_once_it_is_out(self):
        for system, seen, instead in [
            ('linux', {'/': 'linux-v1.2.2.1/hilltop_1.2.2.1_amd64.deb', '/join': 'id="open-linux"', '/agents.txt': '/usr/bin/hilltop'}, 'hilltop join -'),
            ('windows', {'/': 'windows-v1.2.2.1/Hilltop-Setup-1.2.2.1.exe', '/join': 'id="open-windows"', '/agents.txt': 'windows.ps1 | iex', '/cli.sh': 'windows.ps1 | iex'}, 'Android and Windows come'),
            ('android', {'/': 'android-v1.2.2.1/Hilltop-1.2.2.1.apk', '/join': 'id="open-android"'}, 'Android and Windows come')]:
            settings, name = self.beside[system], f'HILLTOP_{system.upper()}_VERSION'
            extra = 'HILLTOP_ANDROID_BUILD=0\n' if system == 'android' else ''
            for version in ('', '1.2.2.1'):
                with self.subTest(system=system, version=version):
                    settings.write_text(f'{name}={version}\n{extra}')
                    website.publish(False)
                    for page, words in seen.items(): self.assertEqual(words in self.live[page].decode(), bool(version), page)
                    self.assertEqual(instead in self.live['/join'].decode(), not version)
            settings.write_text(f'{name}=soon\n{extra}')
            with self.assertRaisesRegex(release.Stop, name): website.publish(True)
            settings.write_text(f'{name}=\n{extra}')

    def test_stop_if_the_feed_changes_during_the_build(self):
        with patch.object(website, 'fetch', side_effect=[self.xml, b'new feed']):
            with self.assertRaisesRegex(release.Stop, 'changed during the build'): website.publish(False)
        self.assertNotIn('/', self.live)


class Linux(unittest.TestCase):
    """A whole release for Linux in a repository of its own, with a stand-in for whatever leaves this computer."""
    def setUp(self):
        folder = Path(tempfile.mkdtemp()).resolve(); self.addCleanup(shutil.rmtree, folder)
        self.here, self.origin, self.arch = folder / 'here', folder / 'origin', {}
        sam = patch.dict(os.environ, {f'GIT_{who}_{what}': value for who in ('AUTHOR', 'COMMITTER') for what, value in (('NAME', 'Sam'), ('EMAIL', 'sam@example.org'))})
        sam.start(); self.addCleanup(sam.stop)
        self.git('init', '-q', '--bare', '-b', 'main', self.origin, cwd=folder)
        self.git('init', '-q', '-b', 'main', self.here, cwd=folder)
        for path in ['README.md', 'packaging/macos/version.env', 'everywhere/linux/version.env', *release.Beside.pages[1:]]:
            (self.here / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(release.ROOT / path, self.here / path)
        self.settings = self.here / 'packaging/macos/version.env'
        self.settings.write_text('HILLTOP_VERSION=1.2.3\nHILLTOP_BUILD=42\n')
        self.git('remote', 'add', 'origin', self.origin)
        self.commit()
        self.calls, self.assets, real = [], {}, release.run
        def run(cmd, *args, cwd=self.here, **more):
            if cmd == 'git':
                return real(cmd, *args, cwd=cwd, **more)
            if cmd == 'gh' and args[0] == 'release' and (args[2] == 'apt' or str(args[2]).startswith('arch-')):
                here = self.arch.get(args[2])
                if args[1] == 'view': return json.dumps({'assets': [{'name': n} for n in here]}) if here is not None else ''
                if args[1] == 'create': self.arch[args[2]] = {}
                if args[1] == 'upload': here.update({Path(a).name: Path(a).read_bytes() for a in args[3:] if Path(str(a)).is_file()})
                if args[1] == 'delete-asset': del here[args[3]]
                return ''
            self.calls.append([str(cmd), *map(str, args)])
            if cmd == 'gh' and args[1] == 'create': self.assets.update({Path(a).name: Path(a).read_bytes() for a in args if Path(str(a)).is_file() and Path(str(a)).suffix != '.md'})
            return ''
        def fetch(url):
            if '/arch-' in url or '/apt/' in url: return self.arch[url.split('/')[-2]][url.rsplit('/', 1)[1]]
            return self.assets.get(url.rsplit('/', 1)[1]) or ' '.join(self.assets).encode()
        def build(made, tree):
            for name in made.files: (made.out / name).write_text(name)
            for name in ('Packages', 'InRelease'): (made.out / name).write_text(f'{name} {made.version}')
            for arch in linux.ARCH:
                (made.out / f'arch-{arch}').mkdir()
                for name in (made.package(arch), f'{made.package(arch)}.sig', 'hilltop.db', 'hilltop.files'): (made.out / f'arch-{arch}' / name).write_text(f'{name} {made.version}')
        for where in (release, linux):
            for name, value in dict(run=run, fetch=fetch).items():
                swap = patch.object(where, name, value); swap.start(); self.addCleanup(swap.stop)
        for swap in (patch.object(linux.Linux, 'build', build), patch.object(release, 'github_tests'), patch.object(release, 'say'), patch.object(linux, 'say')): swap.start(); self.addCleanup(swap.stop)
        self.config = {'work_dir': str(folder / 'work'), 'arch_key': []}

    def git(self, *args, cwd=None): return subprocess.run(['git', *map(str, args)], cwd=cwd or self.here, check=True, capture_output=True, text=True).stdout.strip()

    def commit(self):
        self.git('add', '-A'); self.git('commit', '-q', '-m', 'Something'); self.git('push', '-q', 'origin', 'main')

    def release(self, dry=False):
        made = linux.Linux(self.config)
        made.prepare(None, dry)
        if not dry: made.publish(); self.git('pull', '-q', '--ff-only', 'origin', 'main')
        return made.version

    def test_from_a_dry_run_to_a_second_one(self):
        self.assertEqual(self.release(dry=True), '1.2.3')
        self.assertEqual((self.git('tag', cwd=self.origin), self.git('branch', cwd=self.origin), self.assets), ('', '* main', {}))
        self.assertEqual(self.arch, {})

        self.assertEqual(self.release(), '1.2.3')
        self.assertEqual(self.git('tag', cwd=self.origin), 'linux-v1.2.3')
        self.assertEqual(sorted(self.assets), ['SHA256SUMS', 'hilltop_1.2.3_amd64.deb', 'hilltop_1.2.3_arm64.deb'])
        create = next(c for c in self.calls if c[:3] == ['gh', 'release', 'create'])
        self.assertIn('--latest=false', create)
        self.assertIn('HILLTOP_LINUX_VERSION=1.2.3\n', (self.here / 'everywhere/linux/version.env').read_text())
        self.assertIn('HILLTOP_VERSION=1.2.3\n', self.settings.read_text())
        for page in release.Beside.pages: self.assertNotRegex((self.here / page).read_text(), r'<!-- /?(no-)?linux')
        self.assertIn('/#linux', (self.here / 'README.md').read_text())

        # The Mac's version is the same, so this one counts on. Then the Mac moves.
        self.assertEqual(self.release(), '1.2.3.1')
        self.settings.write_text('HILLTOP_VERSION=1.3.0\nHILLTOP_BUILD=43\n'); self.commit()
        self.assertEqual(self.release(), '1.3.0')
        self.assertEqual(self.git('tag', cwd=self.origin).split(), ['linux-v1.2.3', 'linux-v1.2.3.1', 'linux-v1.3.0'])
        self.assertEqual(self.arch['apt']['InRelease'], b'InRelease 1.3.0')
        self.assertEqual(sorted(self.arch['apt']), ['InRelease', 'Packages', *(f'hilltop_{v}_{cpu}.deb' for v in ('1.2.3.1', '1.3.0') for cpu in linux.CPUS)])
        # pacman finds the new one, and someone with an older list the one before it.
        self.assertEqual(sorted(self.arch['arch-aarch64']), sorted(['hilltop.db', 'hilltop.files', *(f'hilltop-{v}-1-aarch64.pkg.tar.zst{sig}' for v in ('1.2.3.1', '1.3.0') for sig in ('', '.sig'))]))
        self.assertEqual(self.arch['arch-x86_64']['hilltop.db'], b'hilltop.db 1.3.0')

    def test_resuming_an_old_version_leaves_both_repositories_alone(self):
        old = linux.Linux(self.config, self.release())
        current = self.release()
        with self.assertRaisesRegex(release.Stop, 'superseded'): old.publish()
        self.assertFalse(old.can_resume)
        self.assertEqual(self.arch['apt']['InRelease'], f'InRelease {current}'.encode())
        self.assertEqual(self.arch['arch-aarch64']['hilltop.db'], f'hilltop.db {current}'.encode())

    def test_conflict_has_no_resume_hint(self):
        made = linux.Linux(self.config)
        made.prepare(None, False)
        with (self.here / 'everywhere/linux/version.env').open('a') as f: f.write('# changed during build\n')
        self.commit()
        with self.assertRaisesRegex(release.Stop, 'main changed'): made.publish()
        self.assertFalse(made.can_resume)

    def test_what_waits_for_the_release_is_out_of_sight(self):
        for page in release.Beside.pages:
            text = (release.ROOT / page).read_text()
            if 'HILLTOP_WINDOWS_VERSION=\n' in (release.ROOT / 'everywhere/windows/version.env').read_text():
                seen = re.sub(r'<!--.*?-->', '', text, flags=re.S)
                self.assertNotIn('windows.ps1', seen); self.assertNotIn('On Windows', seen)
            self.assertNotRegex(release.show(text, 'windows'), r'<!-- /?(no-)?windows')
            if 'HILLTOP_LINUX_VERSION=\n' in (release.ROOT / 'everywhere/linux/version.env').read_text():
                seen = re.sub(r'<!--.*?-->', '', text, flags=re.S)
                self.assertNotIn('arch.sh', seen); self.assertNotIn('app for Linux', seen)
            self.assertNotRegex(release.show(text, 'linux'), r'<!-- /?(no-)?linux')
            if 'HILLTOP_ANDROID_VERSION=\n' in (release.ROOT / 'everywhere/android/version.env').read_text():
                seen = re.sub(r'<!--.*?-->', '', text, flags=re.S)
                self.assertNotIn('/#android', seen); self.assertNotIn('On Android', seen)
            self.assertNotRegex(release.show(text, 'android'), r'<!-- /?(no-)?android')

    def test_versions(self):
        self.assertEqual([release.next_version('0.17.0', tags, 'linux-v') for tags in ([], ['linux-v0.16.0'], ['linux-v0.17.0'], ['linux-v0.17.0', 'linux-v0.17.0.9', 'linux-v0.17.0.10'])], ['0.17.0', '0.17.0', '0.17.0.1', '0.17.0.11'])


class Android(unittest.TestCase):
    """A whole release for Android in a repository of its own, including resuming after a stop halfway."""
    def setUp(self):
        folder = Path(tempfile.mkdtemp()).resolve(); self.addCleanup(shutil.rmtree, folder)
        self.here, self.origin, self.releases, self.site_has = folder / 'here', folder / 'origin', {}, set()
        sam = patch.dict(os.environ, {f'GIT_{who}_{what}': value for who in ('AUTHOR', 'COMMITTER') for what, value in (('NAME', 'Sam'), ('EMAIL', 'sam@example.org'))})
        sam.start(); self.addCleanup(sam.stop)
        self.git('init', '-q', '--bare', '-b', 'main', self.origin, cwd=folder)
        self.git('init', '-q', '-b', 'main', self.here, cwd=folder)
        for path in ['README.md', 'packaging/macos/version.env', 'everywhere/android/version.env', *release.Beside.pages[1:]]:
            (self.here / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(release.ROOT / path, self.here / path)
        self.settings = self.here / 'packaging/macos/version.env'
        self.settings.write_text('HILLTOP_VERSION=1.2.3\nHILLTOP_BUILD=42\n')
        (self.here / 'everywhere/android/version.env').write_text('HILLTOP_ANDROID_VERSION=\nHILLTOP_ANDROID_BUILD=0\n')
        self.git('remote', 'add', 'origin', self.origin)
        self.commit()
        self.calls, self.stop_at_offer, real = [], False, release.run

        def run(cmd, *args, cwd=self.here, **more):
            if cmd == 'git':
                return real(cmd, *args, cwd=cwd, **more)
            self.calls.append([str(cmd), *map(str, args)])
            if cmd == 'gh' and args[0] == 'release':
                action, tag = args[1], str(args[2])
                if action == 'view':
                    return json.dumps({'assets': [{'name': n} for n in self.releases[tag]]}) if tag in self.releases else ''
                if action == 'create':
                    self.releases[tag] = {Path(a).name: Path(a).read_bytes() for a in args[3:] if Path(str(a)).is_file() and Path(str(a)).suffix != '.md'}
                if action == 'upload':
                    if tag == android.NEWEST and self.stop_at_offer:
                        raise release.Stop('Network cut before upload')
                    self.releases.setdefault(tag, {}).update({Path(a).name: Path(a).read_bytes() for a in args[3:] if Path(str(a)).is_file()})
                return ''
            if str(cmd) == sys.executable and any('publish-site.py' in str(a) for a in args):
                v = re.search(r'^HILLTOP_ANDROID_VERSION=(.+)$', (self.here / 'everywhere/android/version.env').read_text(), re.M)
                # publish-site runs from origin/main worktree
                for a in args:
                    if str(a).endswith('publish-site.py'):
                        v = re.search(r'^HILLTOP_ANDROID_VERSION=(.+)$', (Path(a).parent.parent / 'everywhere/android/version.env').read_text(), re.M)
                if v: self.site_has.add(f'Hilltop-{v[1]}.apk')
                return ''
            return ''

        def fetch(url):
            if url.endswith('/join'):
                return ' '.join(sorted(self.site_has)).encode()
            tag, name = url.split('/')[-2:]
            return self.releases[tag][name]

        def build(made, tree):
            for name in made.files: (made.out / name).write_text(f'{name} {made.version} build {made.build_number}')
            (made.out / 'newest.json').write_text(json.dumps({'signed': made.version, 'signature': 'sig'}))

        for where in (release, android):
            for name, value in dict(run=run, fetch=fetch).items():
                swap = patch.object(where, name, value); swap.start(); self.addCleanup(swap.stop)
        for swap in (patch.object(android.Android, 'build', build), patch.object(release, 'github_tests'), patch.object(release, 'say'), patch.object(android, 'say')):
            swap.start(); self.addCleanup(swap.stop)
        self.config = {'work_dir': str(folder / 'work'), 'android_key': ['true']}

    def git(self, *args, cwd=None): return subprocess.run(['git', *map(str, args)], cwd=cwd or self.here, check=True, capture_output=True, text=True).stdout.strip()

    def commit(self):
        self.git('add', '-A'); self.git('commit', '-q', '-m', 'Something'); self.git('push', '-q', 'origin', 'main')

    def release(self, dry=False):
        made = android.Android(self.config)
        made.prepare(None, dry)
        if not dry: made.publish(); self.git('pull', '-q', '--ff-only', 'origin', 'main')
        return made

    def test_dry_run_release_resume_and_version_code_rises(self):
        dry = self.release(dry=True)
        self.assertEqual((dry.version, dry.build_number), ('1.2.3', 1))
        self.assertEqual((self.git('tag', cwd=self.origin), self.releases, self.site_has), ('', {}, set()))

        # Stop halfway while publishing, then resume.
        self.stop_at_offer = True
        first = android.Android(self.config)
        first.prepare(None, False)
        with self.assertRaisesRegex(release.Stop, 'Network cut'): first.publish()
        self.assertTrue(first.can_resume)
        self.assertIn('android-v1.2.3', self.releases)
        self.assertNotIn('newest.json', self.releases.get('android', {}))

        self.stop_at_offer = False
        resumed = android.Android(self.config, '1.2.3')
        resumed.publish()
        self.git('pull', '-q', '--ff-only', 'origin', 'main')
        self.assertEqual(self.git('tag', cwd=self.origin), 'android-v1.2.3')
        self.assertEqual(sorted(self.releases['android-v1.2.3']), ['Hilltop-1.2.3.apk', 'SHA256SUMS'])
        self.assertIn('newest.json', self.releases['android'])
        self.assertIn('Hilltop-1.2.3.apk', self.site_has)
        env_text = (self.here / 'everywhere/android/version.env').read_text()
        self.assertIn('HILLTOP_ANDROID_VERSION=1.2.3\n', env_text)
        self.assertIn('HILLTOP_ANDROID_BUILD=1\n', env_text)
        for page in release.Beside.pages: self.assertNotRegex((self.here / page).read_text(), r'<!-- /?(no-)?android')
        self.assertIn('/#android', (self.here / 'README.md').read_text())

        # Same Mac version -> fourth number counts on, build number rises to 2.
        second = self.release()
        self.assertEqual((second.version, second.build_number), ('1.2.3.1', 2))
        # Mac moves -> Android matches, build number rises to 3.
        self.settings.write_text('HILLTOP_VERSION=1.3.0\nHILLTOP_BUILD=43\n'); self.commit()
        third = self.release()
        self.assertEqual((third.version, third.build_number), ('1.3.0', 3))
        self.assertIn('HILLTOP_ANDROID_BUILD=3\n', (self.here / 'everywhere/android/version.env').read_text())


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
        def run(*args, ok=False):
            if args[1] == 'api': return json.dumps({'jobs': [{'conclusion': 'success', 'runner_name': 'one', 'steps': [{}]}, {'conclusion': 'cancelled', 'runner_name': '', 'steps': []}]})
            if args[2] == 'rerun': state['conclusion'] = 'success'; return ''
            return json.dumps([{'databaseId': 1, 'workflowName': 'Hilltop', 'status': 'completed', 'url': 'https://example/1', **state}])
        with patch.object(release, 'run', side_effect=run), patch.object(release.stopping, 'wait', return_value=False):
            release.github_tests('abc123')

    def test_a_moment_without_a_network_does_not_end_it(self):
        runs, tries = [{'databaseId': 1, 'workflowName': 'Hilltop', 'status': 'completed', 'conclusion': 'success', 'url': 'https://example/1'}], []
        def run(*args):
            tries.append(args)
            if len(tries) < 3: raise release.Stop('i/o timeout')
            return json.dumps(runs)
        with patch.object(release, 'run', side_effect=run), patch.object(release.stopping, 'wait', return_value=False):
            release.github_tests('abc123')
        self.assertEqual(len(tries), 3)


if __name__ == '__main__': unittest.main()
