#!/usr/bin/env python3
"""Publish the website without releasing a new app. See docs/guides/active/website.md.

  scripts/publish-site.py --dry-run   build and check this checkout
  scripts/publish-site.py             publish a clean checkout and check the live pages
"""
import argparse, json, re, sys, tempfile, time, xml.etree.ElementTree as ET
from pathlib import Path

from release import CONFIG, ROOT, SITE, Release, Stop, android_fingerprints, fetch, run, say, stop_children


def check_feed(xml, settings):
    version = re.search(r'^HILLTOP_VERSION=(\d+\.\d+\.\d+)$', settings, re.M)
    build = re.search(r'^HILLTOP_BUILD=(\d+)$', settings, re.M)
    if not version or not build: raise Stop('Check HILLTOP_VERSION and HILLTOP_BUILD in packaging/macos/version.env.')
    try: items = ET.fromstring(xml).findall('channel/item')
    except ET.ParseError: raise Stop('Could not read the live appcast.xml.')
    if len(items) != 1: raise Stop('Expected one release in the live appcast.xml.')
    live, number = items[0].findtext('{*}shortVersionString'), items[0].findtext('{*}version')
    if (live, number) != (version[1], build[1]):
        raise Stop(f'The live feed offers {live} (build {number}). This checkout has {version[1]} (build {build[1]}).')
    return live, int(number)


def check_live(site, team, android_sha256=()):
    pages = {'/': 'index.html', '/join': 'join/index.html', '/agents.txt': 'agents.txt', '/arch.sh': 'arch.sh', '/cli.sh': 'cli.sh', '/appcast.xml': 'appcast.xml'}
    if (site / 'windows.ps1').exists(): pages['/windows.ps1'] = 'windows.ps1'
    if (site / '.well-known/assetlinks.json').exists(): pages['/.well-known/assetlinks.json'] = '.well-known/assetlinks.json'
    for path, file in pages.items():
        if fetch(SITE + path) != (site / file).read_bytes(): raise Stop(f'{SITE}{path} differs from the build.')
    association = json.loads(fetch(f'{SITE}/.well-known/apple-app-site-association'))
    app = f'{team}.com.opentangle.Hilltop'
    links = association.get('applinks', {}).get('details', [])
    joins = any(app in d.get('appIDs', []) and {'/': '/join'} in d.get('components', []) for d in links)
    if not joins or app not in association.get('webcredentials', {}).get('apps', []):
        raise Stop('The Apple association file must cover Hilltop invitations and passwords.')
    if android_sha256:
        assetlinks = json.loads(fetch(f'{SITE}/.well-known/assetlinks.json'))
        want = {s.upper() for s in android_sha256}
        ok = any(
            'delegate_permission/common.handle_all_urls' in entry.get('relation', [])
            and entry.get('target', {}).get('namespace') == 'android_app'
            and entry.get('target', {}).get('package_name') == 'com.opentangle.hilltop'
            and want <= {f.upper() for f in entry.get('target', {}).get('sha256_cert_fingerprints', [])}
            for entry in assetlinks
        )
        if not ok:
            raise Stop('The Android asset links file must cover Hilltop with the signing fingerprint.')
    say('checked the pages, feed and app associations from the outside')


def publish(dry):
    commit = run('git', 'rev-parse', 'HEAD')
    if not dry and run('git', 'status', '--porcelain'): raise Stop('Commit your changes first.')
    xml = fetch(f'{SITE}/appcast.xml')
    version, build = check_feed(xml, (ROOT / 'packaging/macos/version.env').read_text())
    say(f'Hilltop {version}, build {build}' + (' (dry run)' if dry else ''))
    with tempfile.TemporaryDirectory(prefix='hilltop-site-') as folder:
        site, feed = Path(folder) / 'site', Path(folder) / 'appcast.xml'
        feed.write_bytes(xml)
        if not CONFIG.exists(): raise Stop(f'Put the release settings in {CONFIG}. The distribution guide lists them.')
        config = json.loads(CONFIG.read_text())
        fingerprints = android_fingerprints(config)
        site_env = {'HILLTOP_ANDROID_SHA256': ','.join(fingerprints)} if fingerprints else None
        run(Release(config).tools() / 'bin/sign_update', '--account', config['sparkle_key_account'], '--verify', feed)
        run('node', 'scripts/site.mjs', 'release', site, feed, **({'env': site_env} if site_env else {}))
        say('checked the signed feed and built the website')
        if not dry:
            team = config['iphone']['team']
            name = f'release-site-{version.replace(".", "")}-{commit[:7]}-{int(time.time())}'
            if run('git', 'status', '--porcelain') or run('git', 'rev-parse', 'HEAD') != commit: raise Stop('The source changed during the build.')
            if fetch(f'{SITE}/appcast.xml') != xml: raise Stop('The live feed changed during the build. Check the release before trying again.')
            run(*config['publish_site'], site, name)
            check_live(site, team, fingerprints)
    return {'ok': True, 'version': version, 'build': build, 'commit': commit, 'published': not dry}


def main():
    ask = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ask.add_argument('--dry-run', action='store_true')
    args = ask.parse_args()
    try: print(json.dumps(publish(args.dry_run)))
    except (Stop, KeyboardInterrupt, KeyError, OSError, ValueError) as e:
        stop_children()
        print(json.dumps({'ok': False, 'problem': str(e) or 'Stopped.'}, ensure_ascii=False)); sys.exit(1)


if __name__ == '__main__': main()
