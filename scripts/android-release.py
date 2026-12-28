#!/usr/bin/env python3
"""Release Hilltop for Android with one command. See docs/guides/active/android-releases.md.

  scripts/android-release.py              build, test and publish what is on main
  scripts/android-release.py --dry-run    build from this checkout and publish nothing
  scripts/android-release.py --resume X   finish a release that stopped while publishing

It has the Mac's version, so people can compare, and a build number that only
ever rises. When that Mac version is already out for Android, a fourth number
counts on: 0.17.0, 0.17.0.1, 0.17.0.2. Progress goes to standard error. The
result is one JSON object on standard output.
"""
import json, os, re, shutil, tempfile
from pathlib import Path

import release
from release import REPO, SITE, Stop, android_fingerprints, digest, fetch, run, say

NEWEST = 'android'  # the release where every Hilltop on Android looks for a newer one


def apk_sha256(apk, tree):
    sdk = Path(os.environ.get('ANDROID_HOME', ''))
    if not (sdk / 'build-tools').is_dir() and (Path.home() / 'Library/Android/sdk/build-tools').is_dir():
        sdk = Path.home() / 'Library/Android/sdk'
    tools_ver = re.search(r"buildToolsVersion\s*=\s*'([^']+)'", (tree / 'everywhere/android/build.gradle').read_text())[1]
    out = run(sdk / 'build-tools' / tools_ver / 'apksigner', 'verify', '--print-certs', apk)
    found = re.search(r'certificate SHA-256 digest:\s*([0-9a-fA-F]{64})', out)
    if not found: raise Stop('Could not read the signing certificate from the built APK.')
    hex_digest = found[1].upper()
    return ':'.join(hex_digest[i:i + 2] for i in range(0, 64, 2))


class Android(release.Beside):
    system, tags, title, written = 'android', 'android-v', 'Hilltop for Android', {'everywhere/android/version.env'}

    def open(self, version):
        self.version, self.dir, self.out = version, self.work / version, self.work / version / 'out'
        self.apk = f'Hilltop-{version}.apk'
        self.files = [self.apk, 'SHA256SUMS']

    def words(self):
        return (f'**Android 10 and later:** download `{self.apk}` below and open it. '
                'Android asks once to allow your browser to install apps in Settings, then tap **Install**. Hilltop updates itself after that.')

    def prepare(self, how, dry):
        if 'android_key' not in self.config:
            raise Stop('The settings need android_key, the command that hands over the signing key for Android. See the guide for Android releases.')
        super().prepare(how, dry)

    def write(self, tree, how):
        notes, about = super().write(tree, how)
        settings = tree / 'everywhere/android/version.env'
        text = settings.read_text()
        self.build_number = int(re.search(r'^HILLTOP_ANDROID_BUILD=(\d+)$', text, re.M)[1]) + 1
        settings.write_text(re.sub(r'^HILLTOP_ANDROID_BUILD=\d+$', f'HILLTOP_ANDROID_BUILD={self.build_number}', text, flags=re.M))
        return notes, {**about, 'build': self.build_number}

    def build(self, tree):
        """The key that signs the Mac's updates signs these too; the Android key signs the APK."""
        folder = Path(tempfile.mkdtemp(prefix='.made-', dir=self.dir))
        made, log = folder / 'files', self.dir / 'build.log'
        run(tree / 'everywhere/android/build.sh', made, cwd=tree,
            env={'VERSION': self.version, 'BUILD': str(self.build_number), 'UPDATE_KEY': self.mac.signing()['SPARKLE_PUBLIC_KEY']}, log=log)
        unsigned, signed = made / f'Hilltop-{self.version}-unsigned.apk', self.out / self.apk
        run(*self.config['android_key'], tree / 'everywhere/android/sign.sh', unsigned, signed, cwd=tree, log=log)
        want = {s.upper() for s in android_fingerprints(self.config)}
        if want:
            got = apk_sha256(signed, tree)
            if got not in want:
                raise Stop(f'The APK was signed with {got}, which is not in android_sha256.')
        (self.out / 'SHA256SUMS').write_text(f'{digest(signed)}  {self.apk}\n')
        sign, account = self.mac.tools() / 'bin/sign_update', self.config['sparkle_key_account']
        said = made / 'newest.txt'
        said.write_text(json.dumps({'version': self.version, 'url': self.link(self.apk), 'sha256': digest(signed)}))
        signature = run(sign, '--account', account, '-p', said)
        run(sign, '--account', account, '--verify', said, signature)
        (self.out / 'newest.json').write_text(json.dumps({'signed': said.read_text(), 'signature': signature}) + '\n')
        shutil.rmtree(folder)
        say('the APK is built and signed, and its update signed')

    def offer(self):
        self.stays(NEWEST, 'Updates for Hilltop on Android', f'Hilltop on Android looks here for a newer version. To install it, visit {SITE}/#android.')
        run('gh', 'release', 'upload', NEWEST, '-R', REPO, '--clobber', self.out / 'newest.json')
        say('every Hilltop on Android can have it')

    def check(self):
        if fetch(f'https://github.com/{REPO}/releases/download/{NEWEST}/newest.json') != (self.out / 'newest.json').read_bytes():
            raise Stop('newest.json on GitHub is not the file made here.')
        super().check()


if __name__ == '__main__': release.main(Android, __doc__)
