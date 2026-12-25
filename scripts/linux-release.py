#!/usr/bin/env python3
"""Release Hilltop for Linux with one command. See docs/guides/active/linux-releases.md.

  scripts/linux-release.py              build, test and publish what is on main
  scripts/linux-release.py --dry-run    build from this checkout and publish nothing
  scripts/linux-release.py --resume X   finish a release that stopped while publishing

It has the Mac's version, so people can compare. When that one is already out
for Linux, a fourth number counts on: 0.17.0, 0.17.0.1, 0.17.0.2. Progress goes
to standard error. The result is one JSON object on standard output.
"""
import json, platform, re, shutil, sys, tempfile, time
from pathlib import Path

import release
from release import REPO, SITE, Stop, digest, fetch, run, say, together

AUR = 'aur@aur.archlinux.org'
CPUS = ('amd64', 'arm64')
PAGES = ('README.md', 'docs/guides/active/using-hilltop.md', 'docs/guides/active/bring-an-agent.md')


def next_version(mac, tags):
    if f'linux-v{mac}' not in tags: return mac
    return f'{mac}.{max([int(t.rsplit(".", 1)[1]) for t in tags if re.fullmatch(rf"linux-v{re.escape(mac)}[.][0-9]+", t)], default=0) + 1}'


def show_linux(text):
    """What a page says about the app for Linux waits in a comment. This takes it out, and what it replaces away."""
    text = re.sub(r'<!-- no-linux -->.*?<!-- /no-linux -->\n?', '', text, flags=re.S)
    return re.sub(r'<!-- linux\n(.*?)\n-->', r'\1', text, flags=re.S)


class Linux(release.Release):
    tags, title, written = 'linux-v', 'Hilltop for Linux', {'everywhere/linux/version.env'}

    def __init__(self, config, version=None): super().__init__({**config, 'work_dir': str(Path(config['work_dir']) / 'linux')}, version)

    def open(self, version):
        self.version, self.dir, self.out = version, self.work / version, self.work / version / 'out'
        self.debs = {cpu: f'hilltop_{version}_{cpu}.deb' for cpu in CPUS}
        self.files = [*self.debs.values(), 'SHA256SUMS']

    # Before anything is public

    def prepare(self, how, dry):
        run('docker', 'info', timeout=30)
        if not dry:
            run('ssh', '-o', 'BatchMode=yes', AUR, 'help', timeout=60)
            if self.config.get('server_revision'):
                run('git', 'fetch', '-q', 'origin')
                live = run(*self.config['server_revision'])
                if run('git', 'diff', '--name-only', live, 'origin/main', '--', 'internal/meet/server', 'internal/meet/proto'):
                    raise Stop('The server is older than main. Release for the Mac first, which updates it.')
        super().prepare(how, dry)

    def write(self, tree, how):
        mac = re.search(r'^HILLTOP_VERSION=(.+)$', (tree / 'packaging/macos/version.env').read_text(), re.M)[1]
        self.open(next_version(mac, run('git', 'tag', '-l', 'linux-v*').split()))
        settings = tree / 'everywhere/linux/version.env'
        settings.write_text(re.sub(r'^HILLTOP_LINUX_VERSION=.*$', f'HILLTOP_LINUX_VERSION={self.version}', settings.read_text(), flags=re.M))
        for page in PAGES: (tree / page).write_text(show_linux((tree / page).read_text()))
        blob = f'https://github.com/{REPO}/blob/{self.tag}'
        return (f'**Omarchy and Arch:** `yay -S hilltop-bin`. It updates with your system.\n\n'
                f'**Ubuntu 24.04, Debian 13 and newer:** download `{self.debs["amd64"]}` below and open it. On an ARM computer, take `{self.debs["arm64"]}`. '
                f'To update, do the same with a newer one.\n\n[What’s new]({blob}/CHANGES.md) · [Using Hilltop]({blob}/docs/guides/active/using-hilltop.md)\n'), {}

    def build(self, tree):
        linux, log = tree / 'everywhere/linux', lambda name: self.dir / f'{name}.log'
        run('pnpm', 'install', '--frozen-lockfile', cwd=tree / 'everywhere/ui', log=log('screens'))
        run('pnpm', 'build', cwd=tree / 'everywhere/ui', log=log('screens'))
        go = run('go', 'env', 'GOVERSION')

        def package(cpu):
            image, system = f'hilltop-linux-build:{cpu}', ('--platform', f'linux/{cpu}')
            run('docker', 'build', '-q', *system, '-t', image, linux, log=log(cpu))
            # What Go has fetched and built stays in a volume, so the next one is faster.
            run('docker', 'run', '--rm', '--init', *system, '-e', f'GOTOOLCHAIN={go}', '-e', f'VERSION={self.version}', '-e', 'SCREENS=ready', '-v', f'hilltop-linux-go-{cpu}:/root',
                '-v', f'{tree}:/src:ro', '-v', f'{self.out}:/out', image, '/src/everywhere/linux/build.sh', '/tmp/files', f'/out/{self.debs[cpu]}', log=log(cpu))
            say(f'{self.debs[cpu]} built')

        together(**{cpu: lambda cpu=cpu: package(cpu) for cpu in CPUS})
        sums = {cpu: digest(self.out / name) for cpu, name in self.debs.items()}
        (self.out / 'SHA256SUMS').write_text(''.join(f'{sums[cpu]}  {self.debs[cpu]}\n' for cpu in CPUS))
        aur = self.out / 'aur'
        shutil.copytree(linux / 'aur', aur)
        recipe = (aur / 'PKGBUILD').read_text().replace('@VERSION@', self.version)
        for cpu in CPUS: recipe = recipe.replace(f'@{cpu.upper()}@', sums[cpu])
        (aur / 'PKGBUILD').write_text(recipe)
        together(arch=self.arch, trial=self.trial)

    def arch(self):
        """Make the Arch package the way someone's computer will, from the file made here instead of the one on GitHub."""
        run('docker', 'run', '--rm', '--init', '--platform', 'linux/amd64', '-v', f'{self.out}:/out', 'archlinux:base-devel', 'bash', '-euc', f'''
            useradd -m maker; cd /home/maker; cp /out/aur/PKGBUILD /out/{self.debs['amd64']} .; chown -R maker .
            su maker -c "makepkg --printsrcinfo > .SRCINFO && makepkg --nodeps"
            bsdtar -tf hilltop-bin-{self.version}-1-x86_64.pkg.tar.zst; pkg/hilltop-bin/usr/bin/hilltop --help > /dev/null
            cp .SRCINFO /out/aur/''', log=self.dir / 'arch.log')
        say('the Arch package builds from it')

    def trial(self):
        """Install the package on a clean Ubuntu, open the app where nobody sees it, and wait until it has drawn something."""
        cpu = 'arm64' if platform.machine() in ('arm64', 'aarch64') else 'amd64'
        # WebKit keeps web pages in a sandbox of its own, and can't make one inside a plain container.
        run('docker', 'run', '--rm', '--init', '--privileged', '--platform', f'linux/{cpu}', '-v', f'{self.out}:/out', 'ubuntu:24.04', 'bash', '-euc', f'''
            export DEBIAN_FRONTEND=noninteractive HILLTOP_HOME=/tmp/hilltop
            apt-get update -qq; apt-get install -y -qq --no-install-recommends /out/{self.debs[cpu]} dbus-daemon imagemagick xauth xvfb > /dev/null
            hilltop --help > /dev/null
            xvfb-run -s "-screen 0 980x680x24" dbus-run-session -- bash -euc '
                hilltop-desktop & app=$!
                for _ in $(seq 60); do
                    sleep 1; kill -0 $app
                    import -window root /tmp/seen.png
                    if (($(identify -format %k /tmp/seen.png) > 500)); then sleep 2; kill -0 $app; import -window root /out/linux.png; kill $app; exit 0; fi
                done
                echo "Nothing was drawn in a minute."; exit 1\'''', log=self.dir / 'trial.log')
        say('the finished app installs on Ubuntu and opens')

    # Publishing. Each step looks first, so running it again is safe.

    def publish(self):
        commit, base = self.record['commit'], self.record['base']
        if self.record['dry_run']: raise Stop('That was a dry run. Run a release without --dry-run.')
        run('git', 'fetch', '-q', '--tags', 'origin')
        if not run('git', 'cat-file', '-t', commit, ok=True): raise Stop('The release commit is missing from this checkout.')
        main = self.join_main(commit, base)
        self.github(commit, '--latest=false')  # GitHub's “latest” stays the Mac's
        if main: run('git', 'push', '-q', 'origin', f'{main}:refs/heads/main'); say('main is up to date')
        self.aur()
        self.website()
        self.check()
        self.drop(f'release/{self.tag}')
        self.tidy()

    def aur(self):
        with tempfile.TemporaryDirectory() as folder:
            run('git', '-c', 'init.defaultBranch=master', 'clone', '-q', f'ssh://{AUR}/hilltop-bin.git', folder)
            for file in (self.out / 'aur').iterdir(): shutil.copy2(file, folder)
            run('git', 'add', '-A', cwd=folder)
            if run('git', 'status', '--porcelain', cwd=folder):
                run('git', 'commit', '-q', '-m', self.version, cwd=folder)
                run('git', 'push', '-q', 'origin', 'HEAD:master', cwd=folder)
        say('on the AUR')

    def website(self):
        """From what main says now, which may already hold a newer Mac release than this one was built beside."""
        if self.debs['amd64'] in fetch(f'{SITE}/join').decode(): return say('the website has it')
        run('git', 'fetch', '-q', 'origin')
        folder = Path(tempfile.mkdtemp(prefix='.tree-', dir=self.work)); tree = folder / 'hilltop'
        run('git', 'worktree', 'add', '-q', '--detach', tree, 'origin/main')
        try: run(sys.executable, '-B', tree / 'scripts/publish-site.py', cwd=tree, log=self.dir / 'website.log')
        finally: run('git', 'worktree', 'remove', '--force', tree, ok=True); shutil.rmtree(folder, ignore_errors=True)
        say('website published')

    def check(self):
        """Look at it the way everyone else does."""
        for _ in range(12):  # the AUR takes a moment to list a new version
            found = json.loads(fetch('https://aur.archlinux.org/rpc/v5/info?arg[]=hilltop-bin'))['results']
            if found and found[0]['Version'] == f'{self.version}-1': break
            time.sleep(10)
        else: raise Stop(f'The AUR doesn’t offer {self.version} yet.')
        if self.debs['amd64'] not in fetch(f'{SITE}/join').decode(): raise Stop(f'{SITE}/join doesn’t offer {self.version}.')
        say('checked from the outside')


if __name__ == '__main__': release.main(Linux, __doc__)
