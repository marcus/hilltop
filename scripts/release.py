#!/usr/bin/env python3
"""Release Hilltop with one command. See docs/guides/active/distribution.md.

  scripts/release.py [patch|minor|major|X.Y.Z]   build, test and publish what is on main
  scripts/release.py --dry-run [...]             build from this checkout and publish nothing
  scripts/release.py --resume X.Y.Z              finish a release that stopped while publishing

What people read comes from **Next** in CHANGES.md. Nothing public changes until
the tests have passed and the finished app has opened. Progress goes to standard
error. The result is one JSON object on standard output.
"""
import argparse, concurrent.futures as futures, datetime, hashlib, json, os, re, shutil, signal, subprocess, sys, tempfile, threading, time, urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO, TAP, SITE = 'marcus/hilltop', 'marcus/homebrew-tap', 'https://hilltop.opentangle.com'
CONFIG = Path(os.environ.get('HILLTOP_RELEASE_CONFIG', Path.home() / '.config/hilltop/release.json'))
WRITTEN = {'CHANGES.md', 'README.md', 'packaging/macos/version.env'}


class Stop(Exception):
    """A reason to stop, in words for whoever ran this."""


# The words

def entry(changes, heading):
    """The text under one heading in CHANGES.md."""
    found = re.search(rf'^## {re.escape(heading)}(?: ·[^\n]*)?\n(.*?)(?=^## |\Z)', changes, re.M | re.S)
    if not found: raise Stop(f'CHANGES.md has no “{heading}” section.')
    return found[1].strip()


def bump(version, how):
    if re.fullmatch(r'\d+\.\d+\.\d+', how): new = how
    else:
        a, b, c = map(int, version.split('.'))
        new = {'patch': f'{a}.{b}.{c + 1}', 'minor': f'{a}.{b + 1}.0', 'major': f'{a + 1}.0.0'}[how]
    if tuple(map(int, new.split('.'))) <= tuple(map(int, version.split('.'))): raise Stop(f'{new} is not newer than {version}.')
    return new


def write_release(tree, how, today):
    """Turn Next into a version, everywhere it is named. Returns the version, build and notes."""
    env, changes, readme = tree / 'packaging/macos/version.env', tree / 'CHANGES.md', tree / 'README.md'
    settings, log, page = env.read_text(), changes.read_text(), readme.read_text()
    version = bump(re.search(r'^HILLTOP_VERSION=(.+)$', settings, re.M)[1], how)
    build = int(re.search(r'^HILLTOP_BUILD=(\d+)$', settings, re.M)[1]) + 1
    notes = entry(log, 'Next')
    if not notes: raise Stop('Nothing is under Next in CHANGES.md. Say what people will notice, then run this again.')
    if '—' in notes: raise Stop('Use a comma, a period or parentheses instead of an em dash in CHANGES.md.')
    settings = re.sub(r'^HILLTOP_VERSION=.+$', f'HILLTOP_VERSION={version}', settings, flags=re.M)
    env.write_text(re.sub(r'^HILLTOP_BUILD=.+$', f'HILLTOP_BUILD={build}', settings, flags=re.M))
    changes.write_text(log.replace('## Next\n', f'## Next\n\n## {version} · {today}\n', 1))
    section = (f'## What’s new in {version}\n\n{notes}\n\n[Release notes](https://github.com/{REPO}/releases/tag/v{version})'
               ' · [Every release](CHANGES.md) · [How updates work](docs/guides/active/using-hilltop.md#updates)\n\n')
    page, n = re.subn(r'^## What’s new in [^\n]+\n.*?(?=^## )', lambda _: section, page, flags=re.M | re.S)
    if n != 1: raise Stop('README.md needs exactly one “What’s new in” section.')
    readme.write_text(page)
    return version, build, notes


def release_notes(version, notes):
    guide = f'https://github.com/{REPO}/blob/v{version}/docs/guides/active'
    return (f'{notes}\n\nHilltop updates itself. To get this now, choose **Hilltop → Check for Updates…**\n\n'
            f'[Using Hilltop]({guide}/using-hilltop.md) · [Bring an agent]({guide}/bring-an-agent.md)\n')


# Running things

started, children = time.monotonic(), set()
stopping, causes = threading.Event(), []  # what went wrong first, before everything else was stopped


def say(text): print(f'{int(time.monotonic() - started) // 60}:{int(time.monotonic() - started) % 60:02} {text}', file=sys.stderr, flush=True)


def run(*command, cwd=ROOT, env=None, log=None, ok=False, timeout=1800):
    """Run one command and return what it printed. Its own group, so stopping stops everything under it."""
    if stopping.is_set() and not ok: raise Stop('Stopped.')
    p = subprocess.Popen([str(c) for c in command], cwd=cwd, env={**os.environ, **(env or {})}, stdin=subprocess.DEVNULL,
                         stdout=subprocess.PIPE, stderr=open(log, 'ab') if log else subprocess.PIPE, start_new_session=True)
    children.add(p)
    try: out, err = p.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL); p.communicate()
        raise Stop(f'{Path(str(command[0])).name} took more than {timeout // 60} minutes.')
    finally: children.discard(p)
    if log and out: Path(log).open('ab').write(out)
    if p.returncode and not ok:
        said = Path(log).read_bytes() if log else (err or b'') + (out or b'')
        tail = '\n'.join(said.decode(errors='replace').strip().splitlines()[-15:])
        raise Stop(f'{" ".join(str(c) for c in command[:3])} failed.\n{tail}' + (f'\nAll of it: {log}' if log else ''))
    return '' if ok and p.returncode else out.decode(errors='replace').strip()


def stop_children():
    for p in list(children):
        try: os.killpg(p.pid, signal.SIGTERM)
        except (ProcessLookupError, PermissionError): pass  # already finished; macOS says it isn't permitted


def together(**jobs):
    """Do independent jobs at once. The first failure stops the rest."""
    with futures.ThreadPoolExecutor(len(jobs)) as pool:
        going = {pool.submit(job): name for name, job in jobs.items()}
        try: return {going[f]: f.result() for f in futures.as_completed(going)}
        except BaseException as e:
            causes.append(e); stopping.set(); stop_children()
            raise


def fetch(url, tries=8):
    """Waits up to two minutes. GitHub can take more than half a one to hand out a file it has just been given."""
    for n in range(tries):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': 'hilltop-release', 'Cache-Control': 'no-cache'}), timeout=60) as r: return r.read()
        except OSError as e:
            if n == tries - 1: raise Stop(f'Could not fetch {url}: {e}')
            time.sleep(2 ** n)


def ask_github(*command):
    """Tries for five minutes. The tests can take hours to get a machine, and this Mac can be off the network for a moment meanwhile."""
    for n in range(11):
        try: return run('gh', *command)
        except Stop:
            if n == 10 or stopping.wait(30): raise


def no_machine(r):
    """True when a run only failed because GitHub never found a machine for a job. It gives up after 15 minutes, and some days its Macs are gone for hours."""
    jobs = json.loads(ask_github('api', f"repos/{REPO}/actions/runs/{r['databaseId']}/jobs"))['jobs']
    bad = [j for j in jobs if j['conclusion'] != 'success']
    return bool(bad) and all(not j['runner_name'] and not j['steps'] for j in bad)


def github_tests(commit):
    until, again = time.monotonic() + 3600, 0
    while time.monotonic() < until:
        runs = json.loads(ask_github('run', 'list', '-R', REPO, '--commit', commit, '--json', 'databaseId,workflowName,status,conclusion,url') or '[]')
        by_flow = {}
        for r in runs:
            by_flow.setdefault(r.get('workflowName') or '', []).append(r)
        if by_flow:
            passed = {w for w, rs in by_flow.items() if any(r['status'] == 'completed' and r['conclusion'] == 'success' for r in rs)}
            if len(passed) == len(by_flow):
                return say('tests passed on GitHub')
            if all(all(r['status'] == 'completed' for r in rs) for w, rs in by_flow.items() if w not in passed):
                bad = [r for w, rs in by_flow.items() if w not in passed for r in rs if r['conclusion'] != 'success']
                if again == 12 or not all(no_machine(r) for r in bad):
                    raise Stop('The tests on GitHub failed: ' + ', '.join(r['url'] for r in bad))
                again += 1
                say('GitHub had no machine for the tests, asking again')
                for r in bad: run('gh', 'run', 'rerun', '-R', REPO, str(r['databaseId']), '--failed', ok=True)  # if it didn't get there, the next look asks again
                until = time.monotonic() + 3600
                if stopping.wait(20): raise Stop('Stopped.')  # it takes a moment to say it is running again
                continue
        if stopping.wait(10): raise Stop('Stopped.')
    raise Stop('The tests on GitHub took more than an hour.')


def digest(path): return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def android_fingerprints(config):
    raw = config.get('android_sha256')
    if not raw: return []
    return [raw] if isinstance(raw, str) else list(raw)


class Release:
    """The Mac's release."""
    tags, title, written = 'v', 'Hilltop', WRITTEN
    system = ''
    can_resume = False

    def __init__(self, config, version=None):
        self.config, self.work = config, Path(config['work_dir']).expanduser()
        self.work.mkdir(parents=True, exist_ok=True)
        if version: self.open(version)

    def open(self, version):
        self.version, self.dir, self.out = version, self.work / version, self.work / version / 'out'
        self.zip = f'Hilltop-{version}-macos-arm64.zip'
        self.linux = [f'hilltop-{version}-linux-{cpu}' for cpu in ('amd64', 'arm64')]
        self.files = [self.zip, 'SHA256SUMS'] + [n + end for n in self.linux for end in ('', '.sha256')]

    @property
    def tag(self): return self.tags + self.version

    @property
    def record(self): return json.loads((self.dir / 'release.json').read_text())

    def tools(self):
        """Sparkle's pinned tools, downloaded and checked once for each version."""
        pin = re.search(r'^SPARKLE_VERSION=(.+)$', (ROOT / 'packaging/macos/version.env').read_text(), re.M)[1]
        tools = self.work / f'sparkle-{pin}'
        if not tools.exists(): run(ROOT / 'scripts/mac-sparkle.sh', tools)
        return tools

    def signing(self):
        account = self.config['sparkle_key_account']
        return {'SIGN_IDENTITY': self.config['sign_identity'], 'NOTARY_PROFILE': self.config['notary_profile'], 'SPARKLE_KEY_ACCOUNT': account,
                'SPARKLE_PUBLIC_KEY': run(self.tools() / 'bin/generate_keys', '--account', account, '-p')}

    # Before anything is public

    def write(self, tree, how):
        """Names the release in the source. Returns its notes and what to remember about it."""
        today = datetime.date.today()
        version, build, notes = write_release(tree, how, f'{today:%B} {today.day}, {today.year}')
        self.open(version)
        live = max(map(int, re.findall(rb'<sparkle:version>(\d+)<', fetch(f'{SITE}/appcast.xml'))))
        if build <= live: raise Stop(f'Build {build} must be higher than {live}, the one people have.')
        return release_notes(version, notes), {'build': build}

    def prepare(self, how, dry):
        run('git', 'fetch', '-q', '--tags', 'origin')
        if dry:
            if run('git', 'status', '--porcelain'): raise Stop('Commit your changes first.')
            base = run('git', 'rev-parse', 'HEAD')
        else:
            base = run('git', 'rev-parse', 'origin/main')
            ahead = run('git', 'rev-list', '--count', 'origin/main..main', ok=True)
            if ahead not in ('', '0'): raise Stop(f'Your main has {ahead} commits that aren’t pushed. Push them first, or they would be left out.')
        tree = Path(tempfile.mkdtemp(prefix='.tree-', dir=self.work)) / 'hilltop'
        run('git', 'worktree', 'add', '-q', '--detach', tree, base)
        branch = None
        try:
            notes, about = self.write(tree, how)
            if run('git', 'tag', '-l', self.tag): raise Stop(f'{self.tag} is already out. If it stopped partway, use --resume {self.version}.')
            if self.dir.exists(): shutil.rmtree(self.dir)
            self.out.mkdir(parents=True)
            say(f'{self.title} {self.version}' + ''.join(f', {k} {v}' for k, v in about.items()) + (' (dry run)' if dry else ''))
            run('git', 'commit', '-q', '-a', '-m', f'Release {self.title} {self.version}', cwd=tree)
            commit = run('git', 'rev-parse', 'HEAD', cwd=tree)
            (self.out / 'release-notes.md').write_text(notes)
            jobs = {'files': lambda: self.build(tree)}
            if not dry:
                branch = f'release/{self.tag}'
                run('git', 'push', '-q', '--force', 'origin', f'{commit}:refs/heads/{branch}')
                jobs['tests'] = lambda: github_tests(commit)
            together(**jobs)
            if run('git', 'status', '--porcelain', cwd=tree) or run('git', 'rev-parse', 'HEAD', cwd=tree) != commit: raise Stop('The source changed during the build.')
            (self.dir / 'release.json').write_text(json.dumps({'version': self.version, **about, 'base': base, 'commit': commit, 'dry_run': dry}, indent=1) + '\n')
        except BaseException:
            stop_children()
            if branch: self.drop(branch)
            raise
        finally:
            run('git', 'worktree', 'remove', '--force', tree, ok=True); shutil.rmtree(tree.parent, ignore_errors=True)

    def drop(self, branch): run('git', 'push', '-q', 'origin', '--delete', branch, ok=True)

    def build(self, tree):
        env, logs, made = self.signing(), self.dir, Path(tempfile.mkdtemp(prefix='.made-', dir=self.dir))
        scripts, archive = tree / 'scripts', made / 'mac' / self.zip

        def mac():
            mac_env = dict(env)
            if self.config.get('iphone'):
                profile_path = made / 'Hilltop.provisionprofile'
                run(sys.executable, scripts / 'testflight.py', '--mac-profile', profile_path, cwd=tree, log=logs / 'mac.log')
                mac_env['PROVISIONING_PROFILE'] = str(profile_path)
            run(scripts / 'mac-package.sh', 'release', '--output', made / 'mac', cwd=tree, env=mac_env, log=logs / 'mac.log')
            say('signed and notarized')
            together(
                feed=lambda: run(scripts / 'mac-appcast.sh', '--archive', archive, '--tools', self.tools(), '--output', made / 'feed', cwd=tree, env=env, log=logs / 'feed.log'),
                cask=lambda: run(scripts / 'mac-cask.sh', '--archive', archive, '--homepage', SITE + '/', '--url', self.link(self.zip), '--output', made / 'cask/hilltop.rb', cwd=tree, log=logs / 'cask.log'),
                trial=lambda: self.trial(archive, tree))
            site_env = {'HILLTOP_ANDROID_SHA256': ','.join(android_fingerprints(self.config))} if android_fingerprints(self.config) else None
            run('node', scripts / 'site.mjs', 'release', self.out / 'site', made / 'feed/appcast.xml', cwd=tree, env=site_env, log=logs / 'site.log')

        together(mac=mac, linux=lambda: run(scripts / 'linux-package.sh', made / 'linux', cwd=tree, log=logs / 'linux.log'))
        for source in [archive, made / 'mac/SHA256SUMS', made / 'feed/appcast.xml', made / 'cask/hilltop.rb', *(made / 'linux').iterdir()]: shutil.copy2(source, self.out)
        shutil.rmtree(made)
        say('files ready')

    def trial(self, archive, tree):
        """Open the app that will ship, and hold a whole meeting with the command inside it."""
        with tempfile.TemporaryDirectory(prefix='hilltop-release-trial-') as folder:
            folder = Path(folder).resolve(); app = folder / 'Hilltop.app'
            run('ditto', '-x', '-k', archive, folder)
            run(tree / 'scripts/meeting-scenario.sh', cwd=tree, env={'HILLTOP_BIN': str(app / 'Contents/Helpers/hilltop')}, log=self.dir / 'scenario.log')
            # Hidden and in the background. It has started once its window's store runs the command that listens.
            run('open', '-g', '-j', '-n', app, '--args', '--profile', folder / 'profile')
            # By the folder's own name, since macOS gives some of these paths with /private and some without.
            mine = lambda name: [int(p) for p in run('pgrep', '-f', f'/{folder.name}/Hilltop.app/Contents/{name}', ok=True).split()]
            try:
                until = time.monotonic() + 30
                while not (mine('MacOS/Hilltop') and mine('Helpers/hilltop .*listen')):
                    if time.monotonic() > until: raise Stop('The finished app didn’t start.')
                    if stopping.wait(0.25): raise Stop('Stopped.')
                time.sleep(3)
                if not (mine('MacOS/Hilltop') and mine('Helpers/hilltop .*listen')): raise Stop('The finished app stopped right after it opened.')
            finally:
                for sign in (signal.SIGTERM, signal.SIGKILL):
                    for pid in mine('MacOS/Hilltop'):
                        try: os.kill(pid, sign)
                        except ProcessLookupError: pass
                    until = time.monotonic() + 10
                    while mine('MacOS/Hilltop') and time.monotonic() < until: time.sleep(0.2)
                run('/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister', '-u', app, ok=True)
        say('the finished app opens, and a meeting works')

    # Publishing. Each step looks first, so running it again is safe.

    def link(self, name): return f'https://github.com/{REPO}/releases/download/{self.tag}/{name}'

    def publish(self):
        self.can_resume = False
        commit, base = self.record['commit'], self.record['base']
        if self.record['dry_run']: raise Stop('That was a dry run. Run a release without --dry-run.')
        run('git', 'fetch', '-q', '--tags', 'origin')
        if not run('git', 'cat-file', '-t', commit, ok=True): raise Stop('The release commit is missing from this checkout.')
        main = self.join_main(commit, base)
        self.can_resume = True
        self.distribute(commit, main)
        self.check()
        self.drop(f'release/{self.tag}')
        self.tidy()

    def distribute(self, commit, main):
        self.server(commit)
        self.github(commit)
        if main: run('git', 'push', '-q', 'origin', f'{main}:refs/heads/main'); say('main is up to date')
        self.tap()
        self.website(commit)

    def tidy(self):
        """Keep the last two."""
        old = sorted((p for p in self.work.iterdir() if re.fullmatch(r'\d+(\.\d+){2,3}', p.name)), key=lambda p: tuple(map(int, p.name.split('.'))))
        for folder in old[:-2]: shutil.rmtree(folder)

    def join_main(self, commit, base):
        """What main should become. Other work may have landed while the tests ran."""
        now = run('git', 'rev-parse', 'origin/main')
        if not run('git', 'rev-list', '--max-count=1', f'{now}..{commit}'):
            # A previous attempt already merged. Only the current release may replace a feed.
            path = f'everywhere/{self.system}/version.env' if self.system else 'packaging/macos/version.env'
            key = f'HILLTOP_{self.system.upper()}_VERSION' if self.system else 'HILLTOP_VERSION'
            if f'{key}={self.version}' not in run('git', 'show', f'{now}:{path}').splitlines():
                raise Stop(f'{self.tag} has been superseded. Leave the current release in place.')
            return None
        if now == base: return commit
        clash = self.written & set(run('git', 'diff', '--name-only', base, now).splitlines())
        if clash: raise Stop(f'main changed {", ".join(sorted(clash))} while this ran. Nothing is public yet. Run the release again to include it.')
        tree = run('git', 'merge-tree', '--write-tree', now, commit)
        return run('git', 'commit-tree', tree, '-p', now, '-p', commit, '-m', f'Merge the release of {self.title} {self.version}')

    def server(self, commit):
        """The server goes first, because a new app may need it."""
        if not self.config.get('server_revision'): return
        live = run(*self.config['server_revision'])
        if not re.fullmatch(r'[0-9a-f]{7,40}', live): raise Stop('Could not tell which version the server runs.')
        if not run('git', 'diff', '--name-only', live, commit, '--', 'internal/meet/server', 'internal/meet/proto', 'go.mod'): return say('the server needs no update')
        run(*self.config['deploy_server'], self.out / self.linux[0], commit[:12], log=self.dir / 'server.log')
        if json.loads(fetch(f'{SITE}/v1/health')).get('hilltop') != 'meeting-place': raise Stop('The server doesn’t answer after its update.')
        say('server updated')

    def github(self, commit, *more):
        tag = self.tag
        there = run('git', 'ls-remote', 'origin', f'refs/tags/{tag}').split('\t')[0]
        if there and there != commit: raise Stop(f'{tag} already points at another commit.')
        if not there: run('git', 'push', '-q', 'origin', f'{commit}:refs/tags/{tag}')
        found = run('gh', 'release', 'view', tag, '-R', REPO, '--json', 'assets', ok=True)
        if not found:
            run('gh', 'release', 'create', tag, '-R', REPO, '--verify-tag', '--title', f'{self.title} {self.version}', *more, '--notes-file', self.out / 'release-notes.md', *[self.out / f for f in self.files])
        else:
            missing = set(self.files) - {a['name'] for a in json.loads(found)['assets']}
            if missing: run('gh', 'release', 'upload', tag, '-R', REPO, *[self.out / f for f in missing])
        for name, same in together(**{f: (lambda f=f: fetch(self.link(f)) == (self.out / f).read_bytes()) for f in self.files}).items():
            if not same: raise Stop(f'{name} on GitHub is not the file made here. Never replace a published file. Make a new version.')
        say('on GitHub, and every download matches')

    def tap(self):
        with tempfile.TemporaryDirectory() as folder:
            run('git', 'clone', '-q', '--depth', '1', f'git@github.com:{TAP}.git', folder)
            cask = Path(folder) / 'Casks/hilltop.rb'
            if not cask.exists() or cask.read_bytes() != (self.out / 'hilltop.rb').read_bytes():
                cask.write_bytes((self.out / 'hilltop.rb').read_bytes()); cask.chmod(0o644)
                run('git', 'add', 'Casks/hilltop.rb', cwd=folder)
                run('git', 'commit', '-q', '-m', f'hilltop {self.version}', cwd=folder)
                run('git', 'push', '-q', 'origin', 'HEAD:main', cwd=folder)
        say('on Homebrew')

    def website(self, commit):
        """Last, because it carries the feed. From here on, people get the update."""
        if fetch(f'{SITE}/appcast.xml') != (self.out / 'appcast.xml').read_bytes():
            run(*self.config['publish_site'], self.out / 'site', f'release-{self.version.replace(".", "")}-{commit[:7]}-{int(time.time())}', log=self.dir / 'website.log')
        say('website and update feed published')

    def check(self):
        """Look at it the way everyone else does."""
        sign, account = self.tools() / 'bin/sign_update', self.config['sparkle_key_account']
        with tempfile.TemporaryDirectory() as folder:
            feed, archive = Path(folder) / 'appcast.xml', Path(folder) / self.zip
            feed.write_bytes(fetch(f'{SITE}/appcast.xml'))
            text = feed.read_text()
            if self.link(self.zip) not in text or feed.read_bytes() != (self.out / 'appcast.xml').read_bytes(): raise Stop('The public feed is not this release.')
            archive.write_bytes(fetch(self.link(self.zip)))
            run(sign, '--account', account, '--verify', feed)
            run(sign, '--account', account, '--verify', archive, re.search(r'sparkle:edSignature="([^"]+)"', text)[1])
        for page, words in {'/': self.link(self.zip), '/join': self.link(self.zip), '/agents.txt': self.version}.items():
            if words not in fetch(SITE + page).decode(): raise Stop(f'{SITE}{page} doesn’t show {self.version}.')
        if json.loads(fetch(f'{SITE}/v1/health')).get('hilltop') != 'meeting-place': raise Stop('The server doesn’t answer.')
        say('checked from the outside')


def next_version(mac, tags, start):
    if start + mac not in tags: return mac
    return f'{mac}.{max([int(t.rsplit(".", 1)[1]) for t in tags if re.fullmatch(rf"{start}{re.escape(mac)}[.][0-9]+", t)], default=0) + 1}'


def show(text, system):
    """What a page says about the app for a system that has none yet waits in a comment. This takes it out, and what it replaces away."""
    text = re.sub(rf'<!-- no-{system} -->.*?<!-- /no-{system} -->\n?', '', text, flags=re.S)
    return re.sub(rf'<!-- {system}\n(.*?)\n-->', r'\1', text, flags=re.S)


class Beside(Release):
    """The app for another system. It has the Mac's version, so people can compare, and goes out in its own time.
    When that version is already out there, a fourth number counts on: 0.17.0, 0.17.0.1, 0.17.0.2."""
    pages = ('README.md', 'docs/guides/active/using-hilltop.md', 'docs/guides/active/bring-an-agent.md')

    def __init__(self, config, version=None):
        self.mac = Release(config)
        super().__init__({**config, 'work_dir': str(Path(config['work_dir']) / self.system)}, version)

    def prepare(self, how, dry):
        if not dry and self.config.get('server_revision'):
            run('git', 'fetch', '-q', 'origin')
            live = run(*self.config['server_revision'])
            if run('git', 'diff', '--name-only', live, 'origin/main', '--', 'internal/meet/server', 'internal/meet/proto'):
                raise Stop('The server is older than main. Release for the Mac first, which updates it.')
        super().prepare(how, dry)

    def write(self, tree, how):
        mac = re.search(r'^HILLTOP_VERSION=(.+)$', (tree / 'packaging/macos/version.env').read_text(), re.M)[1]
        self.open(next_version(mac, run('git', 'tag', '-l', self.tags + '*').split(), self.tags))
        settings, name = tree / f'everywhere/{self.system}/version.env', f'HILLTOP_{self.system.upper()}_VERSION'
        settings.write_text(re.sub(rf'^{name}=.*$', f'{name}={self.version}', settings.read_text(), flags=re.M))
        for page in self.pages: (tree / page).write_text(show((tree / page).read_text(), self.system))
        blob = f'https://github.com/{REPO}/blob/{self.tag}'
        return f'{self.words()}\n\n[What’s new]({blob}/CHANGES.md) · [Using Hilltop]({blob}/docs/guides/active/using-hilltop.md)\n', {}

    # Publishing. Each step looks first, so running it again is safe.

    def distribute(self, commit, main):
        self.github(commit, '--latest=false')  # GitHub's “latest” stays the Mac's
        if main: run('git', 'push', '-q', 'origin', f'{main}:refs/heads/main'); say('main is up to date')
        self.offer()
        self.website()

    def stays(self, tag, title, notes):
        """The files in a GitHub release that stays at one address, for programs that look there."""
        there = run('gh', 'release', 'view', tag, '-R', REPO, '--json', 'assets', ok=True)
        if not there: run('gh', 'release', 'create', tag, '-R', REPO, '--target', 'main', '--prerelease', '--latest=false', '--title', title, '--notes', notes)
        return [a['name'] for a in json.loads(there)['assets']] if there else []

    def website(self):
        """From what main says now, which may already hold a newer Mac release than this one was built beside."""
        if self.files[0] in fetch(f'{SITE}/join').decode(): return say('the website has it')
        run('git', 'fetch', '-q', 'origin')
        folder = Path(tempfile.mkdtemp(prefix='.tree-', dir=self.work)); tree = folder / 'hilltop'
        run('git', 'worktree', 'add', '-q', '--detach', tree, 'origin/main')
        try: run(sys.executable, '-B', tree / 'scripts/publish-site.py', cwd=tree, log=self.dir / 'website.log')
        finally: run('git', 'worktree', 'remove', '--force', tree, ok=True); shutil.rmtree(folder, ignore_errors=True)
        say('website published')

    def check(self):
        """Look at it the way everyone else does."""
        if self.files[0] not in fetch(f'{SITE}/join').decode(): raise Stop(f'{SITE}/join doesn’t offer {self.version}.')
        say('checked from the outside')


def main(kind=Release, about=__doc__):
    ask = argparse.ArgumentParser(description=about, formatter_class=argparse.RawDescriptionHelpFormatter)
    if kind is Release: ask.add_argument('how', nargs='?', help='patch (the default), minor, major or a version')
    ask.set_defaults(how='patch')
    ask.add_argument('--dry-run', action='store_true')
    ask.add_argument('--resume', metavar='X.Y.Z')
    a = ask.parse_args()
    release = None
    if a.how not in ('patch', 'minor', 'major') and not re.fullmatch(r'\d+\.\d+\.\d+', a.how): ask.error('say patch, minor, major or a version such as 0.9.0')
    try:
        if not CONFIG.exists(): raise Stop(f'Put the signing and publishing settings in {CONFIG}. The distribution guide lists them.')
        config = json.loads(CONFIG.read_text())
        release = kind(config, a.resume)
        if a.resume:
            if not (release.dir / 'release.json').exists(): raise Stop(f'There is no finished build of {a.resume} here.')
        else: release.prepare(a.how, a.dry_run)
        if not a.dry_run: release.publish()
        print(json.dumps({'ok': True, 'version': release.version, 'commit': release.record['commit'], 'published': not a.dry_run, 'files': str(release.out),
                          'seconds': int(time.monotonic() - started), **({} if a.dry_run else {'notes': f'https://github.com/{REPO}/releases/tag/{release.tag}'})}))
    except (Stop, KeyboardInterrupt) as e:
        stop_children()
        e = causes[0] if causes else e
        result = {'ok': False, 'problem': str(e) or 'Stopped.'}
        if release and release.can_resume:
            result['resume'] = f'python3 -B scripts/{Path(sys.argv[0]).name} --resume {release.version}'
        print(json.dumps(result, ensure_ascii=False)); sys.exit(1)


if __name__ == '__main__': main()
