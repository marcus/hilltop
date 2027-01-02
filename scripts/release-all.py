#!/usr/bin/env python3
"""Publish Hilltop for Mac and the server, then the other apps, including TestFlight."""
import argparse, contextlib, json, subprocess, sys, tempfile
from pathlib import Path

from release import ROOT, Stop, run, say

scripts = {'mac': 'release.py', 'linux': 'linux-release.py', 'windows': 'windows-release.py',
           'android': 'android-release.py', 'testflight': 'testflight.py'}


def launch(tree, platform, how, dry):
    # Each command owns its own signing, tests, recovery and cancellation.
    args = [sys.executable, '-B', tree / 'scripts' / scripts[platform]]
    if dry: args.append('--dry-run')
    if platform == 'mac': args.append(how)
    result = subprocess.run(args, cwd=tree, stdout=subprocess.PIPE, text=True)
    try:
        answer = json.loads(result.stdout)
        if isinstance(answer, dict) and answer.get('ok') is (result.returncode == 0): return answer
    except ValueError: pass
    return {'ok': False, 'problem': f'{scripts[platform]} exited without a release result (status {result.returncode}).'}


@contextlib.contextmanager
def rehearsal(commit):
    """In a rehearsal the new Mac version never reaches main. Let the other apps read it here."""
    with tempfile.TemporaryDirectory(prefix='hilltop-all-') as work:
        tree = Path(work) / 'hilltop'
        run('git', 'worktree', 'add', '-q', '--detach', tree, commit)
        try: yield tree
        finally: run('git', 'worktree', 'remove', '--force', tree)


def release_all(how, dry, only):
    if only == []: raise Stop("Name at least one app to retry.")
    results = {}
    with contextlib.ExitStack() as stack:
        tree = ROOT
        for platform in scripts:
            if only and platform not in only: continue
            say(f'Starting {platform}')
            result = results[platform] = launch(tree, platform, how, dry)
            if not result['ok']:
                say(f'{platform} failed. {result["problem"]}')
                if 'resume' in result: say(f'Finish with {result["resume"]}')
                if platform == 'mac': break  # the server and version must be in place first
            else:
                say(f'{platform} finished, version {result["version"]}')
                if dry and platform == 'mac':
                    tree = stack.enter_context(rehearsal(result['commit']))
    return {'ok': all(r['ok'] for r in results.values()), 'dry_run': dry, 'platforms': results}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('how', nargs='?', default='patch', help='patch, minor, major or a new version')
    parser.add_argument('--dry-run', action='store_true')
    parser.add_argument('--only', choices=list(scripts)[1:], nargs='+', help='run just these apps beside the current Mac version')
    args = parser.parse_args()
    if args.only and args.how != 'patch': parser.error('choose a version only when releasing the Mac')
    try: result = release_all(args.how, args.dry_run, args.only)
    except (Stop, OSError, KeyboardInterrupt) as e:
        result = {'ok': False, 'problem': str(e) or 'Stopped.'}
    print(json.dumps(result, ensure_ascii=False))
    return 0 if result['ok'] else 1


if __name__ == '__main__': sys.exit(main())
