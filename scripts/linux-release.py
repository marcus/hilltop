#!/usr/bin/env python3
"""Release Hilltop for Linux with one command. See docs/guides/active/linux-releases.md.

  scripts/linux-release.py              build, test and publish what is on main
  scripts/linux-release.py --dry-run    build from this checkout and publish nothing
  scripts/linux-release.py --resume X   finish a release that stopped while publishing

It has the Mac's version, so people can compare. When that one is already out
for Linux, a fourth number counts on: 0.17.0, 0.17.0.1, 0.17.0.2. Progress goes
to standard error. The result is one JSON object on standard output.
"""
import platform

import release
from release import REPO, SITE, Stop, digest, fetch, run, say, together

CPUS = ('amd64', 'arm64')
HOST = 'arm64' if platform.machine() in ('arm64', 'aarch64') else 'amd64'
ARCH = {'x86_64': 'amd64', 'aarch64': 'arm64'}  # what Arch calls them


class Linux(release.Beside):
    system, tags, title, written = 'linux', 'linux-v', 'Hilltop for Linux', {'everywhere/linux/version.env'}

    def open(self, version):
        self.version, self.dir, self.out = version, self.work / version, self.work / version / 'out'
        self.debs = {cpu: f'hilltop_{version}_{cpu}.deb' for cpu in CPUS}
        self.files = [*self.debs.values(), 'SHA256SUMS']

    def words(self):
        return (f'**Omarchy and Arch:** `curl -fsSL {SITE}/arch.sh | bash`. It updates with your system.\n\n'
                f'**Ubuntu 24.04, Debian 13 and newer:** download `{self.debs["amd64"]}` below and open it. On an ARM computer, take `{self.debs["arm64"]}`. '
                'From then on, Hilltop updates with your system.')

    # Before anything is public

    def prepare(self, how, dry):
        run('docker', 'info', timeout=30)
        if 'arch_key' not in self.config: raise Stop('The settings need arch_key, the command that hands over the key for the Arch packages. See the guide for Linux releases.')
        super().prepare(how, dry)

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
        recipe = (linux / 'arch/PKGBUILD').read_text().replace('@VERSION@', self.version)
        for cpu in CPUS: recipe = recipe.replace(f'@{cpu.upper()}@', sums[cpu])
        (self.out / 'PKGBUILD').write_text(recipe)
        # A flat APT repository fits in one persistent GitHub release, like pacman's.
        run('docker', 'run', '--rm', '-v', f'{self.out}:/out', '-w', '/out',
            f'hilltop-linux-build:{HOST}',
            'sh', '-ec', 'apt-ftparchive packages . > Packages; apt-ftparchive -o APT::FTPArchive::Release::Origin=Hilltop release . > /tmp/Release; cp /tmp/Release .',
            log=log('apt'))
        self.arch()
        self.trial()

    def arch(self):
        """Make the Arch packages from the files made here, sign them, and make the list that pacman reads."""
        each = '\n'.join(f"""
            mkdir {arch}; cp /out/PKGBUILD /out/{self.debs[cpu]} {arch}
            sed 's/^CARCH=.*/CARCH={arch}/' /etc/makepkg.conf > {arch}/makepkg.conf; chown -R maker {arch}
            (cd {arch}; su maker -c 'makepkg --config ./makepkg.conf --nodeps')
            mkdir -p /out/arch-{arch}; cd /out/arch-{arch}; rm -f *; cp /home/maker/{arch}/{self.package(arch)} .
            gpg --batch --detach-sign {self.package(arch)}
            repo-add --include-sigs hilltop.db.tar.gz {self.package(arch)}
            for list in db files; do rm hilltop.$list; mv hilltop.$list.tar.gz hilltop.$list; done
            cd /home/maker""" for arch, cpu in ARCH.items())
        run(*self.config['arch_key'], 'docker', 'run', '--rm', '-i', '--init', '--platform', 'linux/amd64', '-v', f'{self.out}:/out', 'archlinux:base-devel', 'bash', '-euc', f"""
            base64 -d | gpg --batch --import
            gpg --batch --clearsign --output /out/InRelease /out/Release
            useradd -m maker; cd /home/maker{each}
            x86_64/pkg/hilltop/usr/bin/hilltop --help > /dev/null""", log=self.dir / 'arch.log')
        say('the Arch packages and APT index are signed')

    def package(self, arch): return f'hilltop-{self.version}-1-{arch}.pkg.tar.zst'

    def trial(self):
        """Install the package on a clean Ubuntu, open the app where nobody sees it, and wait until it has drawn something."""
        cpu = HOST
        # WebKit keeps web pages in a sandbox of its own, and can't make one inside a plain container.
        run('docker', 'run', '--rm', '--init', '--privileged', '--platform', f'linux/{cpu}', '-v', f'{self.out}:/out', 'ubuntu:24.04', 'bash', '-euc', f'''
            export DEBIAN_FRONTEND=noninteractive HILLTOP_HOME=/tmp/hilltop
            apt-get update -qq; apt-get install -y -qq --no-install-recommends /out/{self.debs[cpu]} dbus-daemon imagemagick xauth xvfb > /dev/null
            sed 's|^URIs: .*|URIs: file:/out|' /etc/apt/sources.list.d/hilltop.sources > /tmp/trial.sources
            apt-get -o Dir::Etc::sourcelist=/tmp/trial.sources -o Dir::Etc::sourceparts=- update --error-on=any
            apt-cache -o Dir::Etc::sourcelist=/tmp/trial.sources -o Dir::Etc::sourceparts=- madison hilltop | grep -F '{self.version} | file:/out'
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

    def offer(self):
        names = self.stays('apt', 'Hilltop for Ubuntu and Debian', 'APT reads these files. Install the .deb from Hilltop’s website once.')
        for name in self.debs.values():
            if name not in names: run('gh', 'release', 'upload', 'apt', '-R', REPO, self.out / name)
            self.check_apt(name)
        for name in ('Packages', 'InRelease'):
            run('gh', 'release', 'upload', 'apt', '-R', REPO, '--clobber', self.out / name)
            self.check_apt(name)
        # Keep the preceding release for machines with an older package list.
        for cpu in CPUS:
            old = [n for n in names if n.startswith('hilltop_') and n.endswith(f'_{cpu}.deb') and n != self.debs[cpu]]
            for name in sorted(old, key=lambda n: tuple(map(int, n.split('_')[1].split('.'))))[:-1]:
                run('gh', 'release', 'delete-asset', 'apt', name, '-R', REPO, '--yes')
        say('Ubuntu and Debian have it')
        together(**{arch: lambda arch=arch: self.repository(arch) for arch in ARCH})
        say('Omarchy and Arch have it')

    def check_apt(self, name):
        if fetch(f'https://github.com/{REPO}/releases/download/apt/{name}') != (self.out / name).read_bytes():
            raise Stop(f'{name} in the APT repository differs from the build.')

    def repository(self, arch):
        """Where pacman looks. First the package, then the list that names it."""
        tag, made = f'arch-{arch}', self.out / f'arch-{arch}'
        names = self.stays(tag, f'Hilltop for Omarchy and Arch ({arch})', f'pacman reads these files. To install Hilltop, run `curl -fsSL {SITE}/arch.sh | bash`.')
        if self.package(arch) not in names: run('gh', 'release', 'upload', tag, '-R', REPO, made / self.package(arch), made / f'{self.package(arch)}.sig')
        run('gh', 'release', 'upload', tag, '-R', REPO, '--clobber', made / 'hilltop.db', made / 'hilltop.files')
        # Someone whose list is a little older still finds the package it names.
        number = lambda name: tuple(map(int, name.split('-')[1].split('.')))
        for old in sorted({n for n in names if n.endswith('.pkg.tar.zst')} - {self.package(arch)}, key=number)[:-1]:
            for name in {old, f'{old}.sig'} & set(names): run('gh', 'release', 'delete-asset', tag, name, '-R', REPO, '--yes')

    def check(self):
        for arch in ARCH:
            for name in (self.package(arch), 'hilltop.db'):
                if fetch(f'https://github.com/{REPO}/releases/download/arch-{arch}/{name}') != (self.out / f'arch-{arch}' / name).read_bytes(): raise Stop(f'{name} for {arch} on GitHub is not the file made here.')
        super().check()


if __name__ == '__main__': release.main(Linux, __doc__)
