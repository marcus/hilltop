#!/usr/bin/env python3
"""Release Hilltop for Windows with one command. See docs/guides/active/windows-releases.md.

  scripts/windows-release.py              build, test and publish what is on main
  scripts/windows-release.py --dry-run    build from this checkout and publish nothing
  scripts/windows-release.py --resume X   finish a release that stopped while publishing

It has the Mac's version, so people can compare. When that one is already out
for Windows, a fourth number counts on: 0.17.0, 0.17.0.1, 0.17.0.2. Progress
goes to standard error. The result is one JSON object on standard output.
"""
import json, shutil, tempfile
from pathlib import Path

import release
from release import REPO, SITE, Stop, digest, fetch, run, say

NEWEST = 'windows'  # the release where every Hilltop on Windows looks for a newer one


class Windows(release.Beside):
    system, tags, title, written = 'windows', 'windows-v', 'Hilltop for Windows', {'everywhere/windows/version.env'}

    def open(self, version):
        self.version, self.dir, self.out = version, self.work / version, self.work / version / 'out'
        self.setup = f'Hilltop-Setup-{version}.exe'
        self.files = [self.setup, 'SHA256SUMS']

    def words(self):
        return (f'**Windows 10 and 11:** open PowerShell and run `irm {SITE}/windows.ps1 | iex`. Hilltop updates itself.\n\n'
                f'Or download `{self.setup}` below. Windows doesn’t know Hilltop yet and warns you: choose **More info**, then **Run anyway**.')

    def build(self, tree):
        """The key that signs the Mac's updates signs these too, so there is only one to look after."""
        folder = Path(tempfile.mkdtemp(prefix='.made-', dir=self.dir))
        made, log = folder / 'files', self.dir / 'build.log'
        run(tree / 'everywhere/windows/build.sh', made, cwd=tree, env={'VERSION': self.version, 'UPDATE_KEY': self.mac.signing()['SPARKLE_PUBLIC_KEY']}, log=log)
        (made / self.setup).rename(self.out / self.setup)
        (self.out / 'SHA256SUMS').write_text(f'{digest(self.out / self.setup)}  {self.setup}\n')
        sign, account = self.mac.tools() / 'bin/sign_update', self.config['sparkle_key_account']
        said = made / 'newest.txt'
        said.write_text(json.dumps({'version': self.version, 'url': self.link(self.setup), 'sha256': digest(self.out / self.setup)}))
        signature = run(sign, '--account', account, '-p', said)
        run(sign, '--account', account, '--verify', said, signature)
        (self.out / 'newest.json').write_text(json.dumps({'signed': said.read_text(), 'signature': signature}) + '\n')
        shutil.rmtree(folder)
        say('the installer is made, and its update signed')

    def offer(self):
        self.stays(NEWEST, 'Updates for Hilltop on Windows', f'Hilltop on Windows looks here for a newer version. To install it, open PowerShell and run `irm {SITE}/windows.ps1 | iex`.')
        run('gh', 'release', 'upload', NEWEST, '-R', REPO, '--clobber', self.out / 'newest.json')
        say('every Hilltop on Windows can have it')

    def check(self):
        if fetch(f'https://github.com/{REPO}/releases/download/{NEWEST}/newest.json') != (self.out / 'newest.json').read_bytes(): raise Stop('newest.json on GitHub is not the file made here.')
        super().check()


if __name__ == '__main__': release.main(Windows, __doc__)
