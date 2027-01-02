#!/usr/bin/env python3
"""Put the iPhone app in TestFlight with one command. See docs/guides/active/iphone.md.

  scripts/testflight.py             build what is on main, check it, upload it and say what to test
  scripts/testflight.py --dry-run   build and check your last commit, and upload nothing
  scripts/testflight.py --status    the newest build at Apple

Progress goes to standard error. The result is one JSON object on standard output.
"""
import argparse, base64, contextlib, fcntl, hashlib, json, os, plistlib, re, shutil, signal, subprocess, sys, tempfile, time, urllib.error, urllib.parse, urllib.request
from pathlib import Path

sys.dont_write_bytecode = True
from release import CONFIG, REPO, ROOT, Stop, entry, github_tests, run, say, stop_children, together

API = 'https://api.appstoreconnect.apple.com'
# Each part of the app, with the name of its App Store profile. Nothing else on the account is touched.
APP = 'com.opentangle.Hilltop'
SHARE = 'com.opentangle.Hilltop.share'  # left out when HILLTOP_SHARE in version.env doesn't name the iPhone
PARTS = {APP: 'Hilltop App Store', 'com.opentangle.Hilltop.notifications': 'Hilltop Notifications App Store', SHARE: 'Hilltop Share App Store'}
GROUP = 'group.com.opentangle.Hilltop'
SIGNING = 'hilltop-signing.'  # what the folder with a build's own keychain is called


class Apple:
    """App Store Connect. The ids come from the environment, and nothing here prints them."""

    def __init__(self, settings):
        self.key, self.issuer = os.environ.get('APP_STORE_CONNECT_KEY_ID'), os.environ.get('APP_STORE_CONNECT_ISSUER_ID')
        if not (self.key and self.issuer): raise Stop('Set APP_STORE_CONNECT_KEY_ID and APP_STORE_CONNECT_ISSUER_ID, or a “credentials” command in the settings.')
        self.file = Path(settings.get('api_keys', '~/.apple')).expanduser() / f'AuthKey_{self.key}.p8'
        if not self.file.exists(): raise Stop('The App Store Connect key file is missing.')

    def token(self):
        part = lambda b: base64.urlsafe_b64encode(b).rstrip(b'=')
        now = int(time.time())
        text = part(json.dumps({'alg': 'ES256', 'kid': self.key, 'typ': 'JWT'}).encode()) + b'.' + part(json.dumps(
            {'iss': self.issuer, 'iat': now, 'exp': now + 900, 'aud': 'appstoreconnect-v1'}).encode())
        # The key goes in through a file handle, because its name holds the id.
        with open(self.file, 'rb') as key:
            p = subprocess.run(['openssl', 'dgst', '-sha256', '-sign', f'/dev/fd/{key.fileno()}'], input=text, capture_output=True, pass_fds=[key.fileno()])
        if p.returncode: raise Stop('Could not sign in to App Store Connect with that key.')
        # openssl answers in DER. Apple wants the two numbers side by side.
        der, i, out = p.stdout, 2, b''
        for _ in range(2):
            size = der[i + 1]
            out += der[i + 2:i + 2 + size].lstrip(b'\0').rjust(32, b'\0'); i += 2 + size
        return (text + b'.' + part(out)).decode()

    def ask(self, method, path, body=None):
        for attempt in range(5):
            request = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body else None,
                                             headers={'Authorization': 'Bearer ' + self.token(), 'Content-Type': 'application/json', 'User-Agent': 'hilltop-release'})
            try:
                with urllib.request.urlopen(request, timeout=60) as r: return json.loads(r.read() or b'{}')
            except urllib.error.HTTPError as e:
                said = e.read()
                if method == 'GET' and e.code in (429, 500, 502, 503, 504) and attempt < 4: time.sleep(2 ** attempt); continue
                try: why = '; '.join(x.get('detail') or x.get('title', '') for x in json.loads(said)['errors'])
                except (ValueError, KeyError): why = ''
                raise Stop(f'Apple said no to {method} {path.split("?")[0]} ({e.code}). {why}')
            except OSError as e:
                if method != 'GET' or attempt == 4: raise Stop(f'Could not reach App Store Connect: {e}')
                time.sleep(2 ** attempt)

    def get(self, path, **query): return self.ask('GET', path + ('?' + urllib.parse.urlencode(query) if query else ''))

    def app(self):
        bundle = APP
        found = [a for a in self.get('/v1/apps', **{'filter[bundleId]': bundle})['data'] if a['attributes']['bundleId'] == bundle]
        if not found: raise Stop(f'There is no app record for {bundle}.')
        return found[0]['id']

    def build(self, app, number=None):
        asked = {'filter[app]': app, 'sort': '-uploadedDate', 'limit': 1, 'include': 'preReleaseVersion,buildBetaDetail'}
        if number: asked['filter[version]'] = number
        out = self.get('/v1/builds', **asked)
        if not out['data']: return None
        b, more = out['data'][0], {i['type']: i['attributes'] for i in out.get('included', [])}
        beta, a = more.get('buildBetaDetails', {}), b['attributes']
        return {'id': b['id'], 'version': more.get('preReleaseVersions', {}).get('version'), 'build': a['version'], 'state': a['processingState'],
                'inside': beta.get('internalBuildState'), 'outside': beta.get('externalBuildState'), 'expires': a.get('expirationDate')}

    def crashes(self, app, limit=10):
        rows = self.get(f'/v1/apps/{app}/betaFeedbackCrashSubmissions', limit=limit).get('data', [])
        out = []
        for r in rows:
            a = r.get('attributes', {})
            log = self.get(f'/v1/betaFeedbackCrashSubmissions/{r["id"]}/crashLog').get('data', {}).get('attributes', {}).get('logText', '')
            out.append({'id': r['id'], 'at': a.get('createdDate'), 'device': a.get('deviceModel'), 'os': a.get('osVersion'), 'comment': a.get('comment'), 'log': log})
        return out

    # Signing

    def profile(self, bundle, name, certificate):
        """The App Store profile for one part of the app, made again only when Apple no longer accepts it."""
        found = self.get('/v1/bundleIds', **{'filter[identifier]': bundle, 'limit': 200})['data']
        owner = next((b['id'] for b in found if b['attributes']['identifier'] == bundle), None)
        if not owner: raise Stop(f'{bundle} is not registered at Apple.')
        for p in self.get('/v1/profiles', **{'filter[name]': name, 'limit': 200})['data']:
            if p['attributes']['name'] != name: continue
            if p['attributes']['profileState'] == 'ACTIVE' and self.get(f'/v1/profiles/{p["id"]}/bundleId')['data']['id'] == owner:
                rights = read_profile(base64.b64decode(p['attributes']['profileContent']))['Entitlements']
                if GROUP in rights.get('com.apple.security.application-groups', []) and (
                        bundle != APP or ('com.apple.developer.associated-domains' in rights and rights.get('aps-environment') == 'production')):
                    return p['attributes']
            self.ask('DELETE', f'/v1/profiles/{p["id"]}')
        say(f'making the profile “{name}”')
        made = self.ask('POST', '/v1/profiles', {'data': {'type': 'profiles', 'attributes': {'name': name, 'profileType': 'IOS_APP_STORE'}, 'relationships': {
            'bundleId': {'data': {'type': 'bundleIds', 'id': owner}}, 'certificates': {'data': [{'type': 'certificates', 'id': certificate}]}}}})
        # Without the group a part can't open the chats, and Apple would get the same request again on every run.
        if GROUP not in read_profile(base64.b64decode(made['data']['attributes']['profileContent']))['Entitlements'].get('com.apple.security.application-groups', []):
            raise Stop(f'{bundle} may not use {GROUP} yet. At developer.apple.com, open Identifiers, choose {bundle}, press Configure beside App Groups and choose the group. '
                       'Then run this again. To release without the share sheet, take “iphone” out of HILLTOP_SHARE in packaging/macos/version.env.')
        return made['data']['attributes']

    def mac_profile(self, bundle, name, sign_identity):
        """The Developer ID profile for the Mac app, so macOS allows Associated Domains (Apple Passwords)."""
        pem = subprocess.run(['security', 'find-certificate', '-c', sign_identity, '-p'], capture_output=True, check=True).stdout
        der = subprocess.run(['openssl', 'x509', '-outform', 'DER'], input=pem, capture_output=True, check=True).stdout
        want_sha1 = hashlib.sha1(der).hexdigest().upper()
        certs = self.get('/v1/certificates', **{'filter[certificateType]': 'DEVELOPER_ID_APPLICATION,DEVELOPER_ID_APPLICATION_G2', 'limit': 50})['data']
        cert = next((c['id'] for c in certs if hashlib.sha1(base64.b64decode(c['attributes']['certificateContent'])).hexdigest().upper() == want_sha1), None)
        if not cert: raise Stop('No Developer ID Application certificate at Apple matches sign_identity.')
        found = self.get('/v1/bundleIds', **{'filter[identifier]': bundle, 'limit': 200})['data']
        owner = next((b['id'] for b in found if b['attributes']['identifier'] == bundle), None)
        if not owner: raise Stop(f'{bundle} is not registered at Apple.')
        for p in self.get('/v1/profiles', **{'filter[name]': name, 'limit': 200})['data']:
            if p['attributes']['name'] != name: continue
            if p['attributes']['profileState'] == 'ACTIVE' and p['attributes']['profileType'] == 'MAC_APP_DIRECT' and self.get(f'/v1/profiles/{p["id"]}/bundleId')['data']['id'] == owner:
                inside = read_profile(base64.b64decode(p['attributes']['profileContent']))
                have = {hashlib.sha1(c).hexdigest().upper() for c in inside.get('DeveloperCertificates', [])}
                if want_sha1 in have and 'com.apple.developer.associated-domains' in inside.get('Entitlements', {}):
                    return p['attributes']
            self.ask('DELETE', f'/v1/profiles/{p["id"]}')
        say(f'making the profile “{name}”')
        made = self.ask('POST', '/v1/profiles', {'data': {'type': 'profiles', 'attributes': {'name': name, 'profileType': 'MAC_APP_DIRECT'}, 'relationships': {
            'bundleId': {'data': {'type': 'bundleIds', 'id': owner}}, 'certificates': {'data': [{'type': 'certificates', 'id': cert}]}}}})
        return made['data']['attributes']

    # Sending

    def upload(self, app, version, number, ipa):
        """Sends the file in the parts Apple asks for, and waits until Apple has taken it in."""
        sent = self.ask('POST', '/v1/buildUploads', {'data': {'type': 'buildUploads', 'attributes': {'cfBundleShortVersionString': version, 'cfBundleVersion': number, 'platform': 'IOS'},
                        'relationships': {'app': {'data': {'type': 'apps', 'id': app}}}}})['data']['id']
        words = ipa.read_bytes()
        file = self.ask('POST', '/v1/buildUploadFiles', {'data': {'type': 'buildUploadFiles', 'attributes': {'assetType': 'ASSET', 'fileName': ipa.name, 'fileSize': len(words), 'uti': 'com.apple.ipa'},
                        'relationships': {'buildUpload': {'data': {'type': 'buildUploads', 'id': sent}}}}})['data']
        def put(part):
            piece = words[part['offset']:part['offset'] + part['length']]
            for attempt in range(4):
                try:
                    with urllib.request.urlopen(urllib.request.Request(part['url'], data=piece, method=part['method'], headers={h['name']: h['value'] for h in part.get('requestHeaders') or []}), timeout=300): return
                except OSError as e:
                    # The address is a key to the upload, so it stays out of what is said.
                    if attempt == 3: raise Stop(f'Part {part.get("partNumber")} of the upload failed ({getattr(e, "code", type(e).__name__)}).')
                    time.sleep(2 ** attempt)
        parts = file['attributes']['uploadOperations']
        if sum(p['length'] for p in parts) != len(words): raise Stop('Apple asked for parts that don’t add up to the file.')
        together(**{str(n): (lambda p=p: put(p)) for n, p in enumerate(parts)})
        self.ask('PATCH', f'/v1/buildUploadFiles/{file["id"]}', {'data': {'type': 'buildUploadFiles', 'id': file['id'], 'attributes': {'uploaded': True}}})
        say('uploaded')
        until = time.monotonic() + 3600
        while time.monotonic() < until:
            state = self.get(f'/v1/buildUploads/{sent}')['data']['attributes']['state']
            for kind in ('errors', 'warnings'):
                for d in state.get(kind) or []: say(f'Apple, {kind[:-1]} {d.get("code")}: {d.get("description")}')
            if state['state'] == 'FAILED': raise Stop('Apple refused the build. ' + ' '.join(d.get('description', '') for d in state.get('errors') or []))
            if state['state'] == 'COMPLETE':
                found = self.build(app, number)
                if found and found['state'] != 'PROCESSING': return found
            time.sleep(15)
        raise Stop('Apple took more than an hour to process the build. Look again with --status.')

    def tell(self, build, words):
        """What to Test, which testers read."""
        there = self.get(f'/v1/builds/{build}/betaBuildLocalizations')['data']
        mine = next((t['id'] for t in there if t['attributes']['locale'] == 'en-US'), None)
        if mine: self.ask('PATCH', f'/v1/betaBuildLocalizations/{mine}', {'data': {'type': 'betaBuildLocalizations', 'id': mine, 'attributes': {'whatsNew': words}}})
        else: self.ask('POST', '/v1/betaBuildLocalizations', {'data': {'type': 'betaBuildLocalizations', 'attributes': {'locale': 'en-US', 'whatsNew': words},
                       'relationships': {'build': {'data': {'type': 'builds', 'id': build}}}}})


# On this Mac

def read_profile(content):
    with tempfile.NamedTemporaryFile(suffix='.mobileprovision') as f:
        f.write(content); f.flush()
        return plistlib.loads(subprocess.run(['security', 'cms', '-D', '-i', f.name], capture_output=True, check=True).stdout)


def install(profile):
    """Puts a profile where Xcode looks, in place of an older one with its name."""
    folder = Path.home() / 'Library/Developer/Xcode/UserData/Provisioning Profiles'
    folder.mkdir(parents=True, exist_ok=True)
    for old in folder.glob('*.mobileprovision'):
        if old.stem == profile['uuid']: continue
        try:
            if read_profile(old.read_bytes()).get('Name') == profile['name']: old.unlink()
        except (subprocess.CalledProcessError, OSError, ValueError): pass
    (folder / f'{profile["uuid"]}.mobileprovision').write_bytes(base64.b64decode(profile['profileContent']))


@contextlib.contextmanager
def alone(path):
    """One release at a time. Signing changes the list of keychains that the whole Mac searches, so other apps can share the lock."""
    path = Path(path).expanduser(); path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, 'a+') as f:
        try: fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError: say('waiting for another release on this Mac'); fcntl.flock(f, fcntl.LOCK_EX)
        f.truncate(0); f.write(f'pid {os.getpid()} (Hilltop testflight) since {time.strftime("%Y-%m-%d %H:%M:%S")}'); f.flush()
        try: yield
        finally: f.truncate(0)


@contextlib.contextmanager
def keychain(settings):
    """Signs with a copy of the keychain that exists only for this build, and puts everything back, also when the build fails.

    Other apps sign with the original, so it is only ever read. Locking it here would lock it under them.
    """
    security = lambda *a, **k: subprocess.run(['security', *a], capture_output=True, text=True, **k)
    before = [line.strip().strip('"') for line in security('list-keychains', '-d', 'user', check=True).stdout.splitlines() if line.strip()]
    before = [c for c in before if SIGNING not in c]  # one that a killed build left behind
    folder = Path(tempfile.mkdtemp(prefix=SIGNING))  # readable only by you
    chain = folder / 'signing.keychain-db'
    try:
        shutil.copyfile(Path(settings['keychain']).expanduser(), chain); chain.chmod(0o600)
        # Typed into security's own prompt, so the password is in no list of processes.
        password = Path(settings['keychain_password_file']).expanduser().read_text().strip()
        opened = security('-i', input=f'unlock-keychain -p "{password}" "{chain}"\n')
        if opened.returncode or 'error' in opened.stderr.lower(): raise Stop('The signing keychain didn’t open.')
        security('list-keychains', '-d', 'user', '-s', *before, str(chain), check=True)
        yield
    finally:
        try:
            if chain.exists(): security('lock-keychain', str(chain))
            security('list-keychains', '-d', 'user', '-s', *before, check=True)
        finally: shutil.rmtree(folder)


def check(ipa, folder, version, number, server, team):
    """Opens the finished file and looks at what is really in it."""
    subprocess.run(['ditto', '-x', '-k', str(ipa), str(folder)], check=True)
    app = folder / 'Payload/Hilltop.app'
    bundles = [app, *sorted((app / 'PlugIns').glob('*.appex'))]
    names, wrong = [], []
    def same(what, found, wanted):
        if found != wanted: wrong.append(f'{what} is {found!r}, not {wanted!r}')
    for bundle in bundles:
        info = plistlib.loads((bundle / 'Info.plist').read_bytes()); name = info['CFBundleIdentifier']; names.append(name)
        same(f'{name} version', (info['CFBundleShortVersionString'], info['CFBundleVersion']), (version, number))
        signed = subprocess.run(['codesign', '-d', '--entitlements', '-', '--xml', str(bundle)], capture_output=True).stdout
        rights = plistlib.loads(signed) if signed else {}
        if rights.get('application-identifier') != f'{team}.{name}': wrong.append(f'{name} has the wrong identity')
        if name == APP:
            same('push environment', rights.get('aps-environment'), 'production')
            if 'remote-notification' not in info.get('UIBackgroundModes', []): wrong.append('background push is missing')
        same(f'{name} devices', info.get('UIDeviceFamily'), [1, 2])
        same(f'{name} encryption answer', info.get('ITSAppUsesNonExemptEncryption'), False)
        if not (bundle / 'PrivacyInfo.xcprivacy').exists(): wrong.append(f'{name} privacy file is missing')
        same(f'{name} app group', rights.get('com.apple.security.application-groups'), [GROUP])
        same(f'{name} debugging', rights.get('get-task-allow', False), False)
        who = subprocess.run(['codesign', '-dvv', str(bundle)], capture_output=True, text=True).stderr
        if 'Authority=Apple Distribution' not in who: wrong.append(f'{name} is not signed for distribution')
        same(f'{name} profile', read_profile((bundle / 'embedded.mobileprovision').read_bytes())['Name'], PARTS.get(name))
    same('the parts', sorted(names), sorted(PARTS))
    if subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], capture_output=True).returncode: wrong.append('the signature is broken')
    for sound in ('chirp', 'marimba', 'glass', 'pebble', 'bell'):
        if not (app / f'hilltop-{sound}.caf').is_file(): wrong.append(f'the {sound} sound is missing')
    program = (app / 'Hilltop').read_bytes()
    if server.encode() not in program: wrong.append(f'the command doesn’t know {server}')
    if str(Path.home()).encode() in program: wrong.append('the program contains a path from this Mac')
    if wrong: raise Stop('The finished app is not right: ' + '; '.join(wrong) + '.')


def leave_out_share(project):
    """The share extension has a file of its own, which the project includes."""
    kept = [line for line in project.read_text().splitlines(True) if 'Share/share.yml' not in line]
    project.write_text(''.join(kept))


def make(tree, work, settings, version, number, server, profiles):
    """Archives and exports the app, and returns the file to send."""
    log, archive, derived = work / 'build.log', work / 'Hilltop.xcarchive', Path.home() / 'Library/Caches/ios-kit/HilltopRelease'
    log.unlink(missing_ok=True)
    env = {'DEVELOPER_DIR': os.environ.get('DEVELOPER_DIR', '/Applications/Xcode.app/Contents/Developer'), 'HILLTOP_TEAM': settings['team']}
    run('xcodegen', 'generate', '--quiet', cwd=tree / 'ios', env=env, log=log)
    options = work / 'options.plist'
    options.write_bytes(plistlib.dumps({'method': 'app-store-connect', 'destination': 'export', 'teamID': settings['team'], 'signingStyle': 'manual',
                                        'signingCertificate': settings['certificate_sha1'], 'provisioningProfiles': profiles, 'uploadSymbols': True, 'manageAppVersionAndBuildNumber': False}))
    with keychain(settings):
        run('xcodebuild', 'archive', '-project', 'Hilltop.xcodeproj', '-scheme', 'Hilltop', '-configuration', 'Release', '-destination', 'generic/platform=iOS', '-archivePath', archive,
            '-derivedDataPath', derived, '-quiet', f'MARKETING_VERSION={version}', f'CURRENT_PROJECT_VERSION={number}', f'HILLTOP_SERVER={server}',
            f'CODE_SIGN_IDENTITY={settings["certificate_sha1"]}', cwd=tree / 'ios', env=env, log=log)
        run('xcodebuild', '-exportArchive', '-archivePath', archive, '-exportOptionsPlist', options, '-exportPath', work / 'out', cwd=tree / 'ios', env=env, log=log)
    return work / 'out/Hilltop.ipa'


def release(config, dry):
    settings = config['iphone']
    run('git', 'fetch', '-q', 'origin')
    if dry and run('git', 'status', '--porcelain'): raise Stop('Commit your changes first.')
    commit = run('git', 'rev-parse', 'HEAD' if dry else 'origin/main')
    number = run('git', 'rev-list', '--count', commit)
    text = lambda path: run('git', 'show', f'{commit}:{path}')
    setting = lambda name: re.search(rf'^{name}=(.+)$', text('packaging/macos/version.env'), re.M)[1]
    version, server = setting('HILLTOP_VERSION'), setting('HILLTOP_SERVER')
    if 'iphone' not in setting('HILLTOP_SHARE').strip('"').split(): PARTS.pop(SHARE)
    log = text('CHANGES.md')
    # Most news is about the Mac app or the command. Testers read the lines that name the iPhone.
    news = '\n'.join(line for line in (entry(log, 'Next') or entry(log, version)).splitlines() if 'iPhone' in line)
    news = re.sub(r'\[([^\]]+)\]\([^)]+\)|\*\*([^*]+)\*\*', lambda m: m[1] or m[2], news) or 'Start a chat, send a friend the link and talk. Join one of theirs. Then tell us what felt wrong.'
    words = f'{news[:3800]}\n\nFrom commit {commit[:12]}'
    apple = Apple(settings); app = apple.app()
    say(f'Hilltop {version} ({number}) for iPhone' + (' (dry run)' if dry else ''))
    there = None if dry else apple.build(app, number)
    if there: say('this build is already at Apple')
    else:
        work = Path(config['work_dir']).expanduser() / ('iphone-dry' if dry else 'iphone')
        shutil.rmtree(work, ignore_errors=True); work.mkdir(parents=True)
        tree = work / 'hilltop'
        run('git', 'worktree', 'add', '-q', '--detach', tree, commit)
        if SHARE not in PARTS: leave_out_share(tree / 'ios/project.yml')
        def build():
            with alone(settings['lock']):
                found = {bundle: apple.profile(bundle, name, settings['certificate']) for bundle, name in PARTS.items()}
                for p in found.values(): install(p)
                ipa = make(tree, work, settings, version, number, server, {b: p['name'] for b, p in found.items()})
            check(ipa, work / 'look', version, number, server, settings['team'])
            say('built, signed and checked')
            return ipa
        try:
            jobs = {'ipa': build} | ({} if dry else {'tests': lambda: github_tests(commit)})
            ipa = together(**jobs)['ipa']
        finally: run('git', 'worktree', 'remove', '--force', tree, ok=True)
        if dry: return {'ok': True, 'version': version, 'build': number, 'commit': commit, 'uploaded': False, 'file': str(ipa), 'bytes': ipa.stat().st_size}
        there = apple.upload(app, version, number, ipa)
    if there['state'] != 'VALID': raise Stop(f'Apple says the build is {there["state"]}.')
    apple.tell(there['id'], words)
    return {'ok': True, 'commit': commit, 'uploaded': True, **{k: v for k, v in there.items() if k != 'id'}}


def main():
    ask = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ask.add_argument('--dry-run', action='store_true'); ask.add_argument('--status', action='store_true'); ask.add_argument('--crashes', action='store_true', help='Print recent TestFlight crash reports as JSON')
    ask.add_argument('--mac-profile', metavar='PATH', help='Write the Developer ID provisioning profile for Mac builds')
    a = ask.parse_args()
    signal.signal(signal.SIGTERM, signal.default_int_handler)  # being stopped puts everything back too
    try:
        config = json.loads(CONFIG.read_text()) if CONFIG.exists() else {}
        settings = config.get('iphone')
        if not settings: raise Stop(f'Put the iPhone settings in {CONFIG}. docs/guides/active/iphone.md lists them.')
        if settings.get('credentials') and not os.environ.get('APP_STORE_CONNECT_KEY_ID'):
            os.execvp(settings['credentials'][0], [*settings['credentials'], sys.executable, *sys.argv])
        if a.mac_profile:
            apple = Apple(settings)
            prof = apple.mac_profile('com.opentangle.Hilltop', 'Hilltop Developer ID', config['sign_identity'])
            out = Path(a.mac_profile); out.parent.mkdir(parents=True, exist_ok=True)
            out.write_bytes(base64.b64decode(prof['profileContent'])); out.chmod(0o600)
            print(json.dumps({'ok': True, 'profile': prof['name'], 'path': str(out)}))
        elif a.status:
            apple = Apple(settings); b = apple.build(apple.app())
            print(json.dumps({'ok': True, 'newest': b and {k: v for k, v in b.items() if k != 'id'}}))
        elif a.crashes:
            apple = Apple(settings)
            print(json.dumps({'ok': True, 'crashes': apple.crashes(apple.app())}, ensure_ascii=False))
        else: print(json.dumps(release(config, a.dry_run), ensure_ascii=False))
    except (Stop, KeyboardInterrupt) as e:
        stop_children()
        print(json.dumps({'ok': False, 'problem': str(e) or 'Stopped.'}, ensure_ascii=False)); sys.exit(1)


if __name__ == '__main__': main()
