#!/usr/bin/env python3
import fnmatch
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import zipfile

from archive import bundles, validate

ROOT = Path(__file__).resolve().parents[2]


def required_entitlements(config, bundle_id, root=ROOT):
    if bundle_id not in config['entitlements']:
        raise ValueError(f'Unexpected bundle ID: {bundle_id}')
    required = plistlib.loads((root / config['entitlements'][bundle_id]).read_bytes())
    if config['app_group'] not in required.get('com.apple.security.application-groups', []):
        raise ValueError(f'Every target must use the App Group: {bundle_id}')
    return required


def permits(allowed, value):
    if allowed == '*':
        return True
    if isinstance(value, list):
        return isinstance(allowed, list) and all(permits(allowed, item) for item in value)
    if isinstance(allowed, list):
        return any(item == value or isinstance(item, str) and isinstance(value, str)
                   and '*' in item and fnmatch.fnmatchcase(value, item) for item in allowed)
    return allowed == value


def missing_permissions(profile_entitlements, required):
    return sorted(key for key, value in required.items()
                  if key not in profile_entitlements or not permits(profile_entitlements[key], value))


def validate_entitlements(actual, required, bundle_id, team):
    if actual.get('com.apple.developer.team-identifier') != team:
        raise ValueError(f'Wrong signing team: {bundle_id}')
    app_id = actual.get('application-identifier', '')
    if '.' not in app_id or app_id.split('.', 1)[1] != bundle_id:
        raise ValueError(f'Wrong signed application identifier: {bundle_id}')
    if actual.get('get-task-allow') is not False:
        raise ValueError(f'Expected distribution entitlements: {bundle_id}')
    for key, value in required.items():
        if actual.get(key) != value:
            raise ValueError(f'Missing or unexpected signed entitlement {key}: {bundle_id}')


def seed(archive, profile_dir, keychain, config, team):
    validate(archive, config['bundle_ids'])
    profiles = {}
    for path in profile_dir.rglob('*.mobileprovision'):
        profile = plistlib.loads(subprocess.check_output(['security', 'cms', '-D', '-i', str(path)]))
        bundle_id = profile['Entitlements']['application-identifier'].split('.', 1)[1]
        if bundle_id in profiles:
            raise ValueError('Duplicate profile')
        profiles[bundle_id] = (profile, path)
    if not set(config['bundle_ids']) <= set(profiles):
        raise ValueError('Profile target set mismatch')
    profiles = {bundle: entry for bundle, entry in profiles.items() if bundle in config['bundle_ids']}
    targets = bundles(archive)
    nested = [p for p in targets[0].rglob('*') if p.suffix == '.framework' and p.is_dir()
              or p.suffix == '.dylib' and p.is_file()]
    problems = []
    for target in targets:
        bundle_id = plistlib.loads((target / 'Info.plist').read_bytes())['CFBundleIdentifier']
        missing = missing_permissions(profiles[bundle_id][0]['Entitlements'],
                                      required_entitlements(config, bundle_id))
        if missing:
            problems.append(f'{bundle_id}: profile does not permit {", ".join(missing)}')
    if problems:
        raise ValueError('Regenerate the provisioning profiles:\n  ' + '\n  '.join(problems))
    with tempfile.TemporaryDirectory() as tmp:
        for target in sorted(nested + targets, key=lambda p: len(p.parts), reverse=True):
            command = ['codesign', '--force', '--sign', 'Apple Distribution',
                       '--keychain', str(keychain), '--generate-entitlement-der']
            if target in targets:
                bundle_id = plistlib.loads((target / 'Info.plist').read_bytes())['CFBundleIdentifier']
                profile, profile_path = profiles[bundle_id]
                required = required_entitlements(config, bundle_id)
                entitlements = {**required,
                                'application-identifier': profile['Entitlements']['application-identifier'],
                                'com.apple.developer.team-identifier': team, 'get-task-allow': False}
                validate_entitlements(entitlements, required, bundle_id, team)
                entitlements_path = Path(tmp) / f'{bundle_id}.plist'
                entitlements_path.write_bytes(plistlib.dumps(entitlements))
                (target / 'embedded.mobileprovision').write_bytes(profile_path.read_bytes())
                command += ['--entitlements', str(entitlements_path)]
            subprocess.run(command + [str(target)], check=True)


def ipa_bundle(name):
    parts = Path(name).parts
    if len(parts) < 3 or parts[0] != 'Payload' or parts[-1] != 'Info.plist':
        return None
    containers = parts[1:-1]
    if not containers[0].endswith('.app') or not containers[-1].endswith(('.app', '.appex')):
        return None
    for index, part in enumerate(containers[1:], start=1):
        if part in ('PlugIns', 'Watch'):
            if index == len(containers) - 1:
                return None
        elif not part.endswith(('.app', '.appex')) or containers[index - 1] not in ('PlugIns', 'Watch'):
            return None
    return Path(name).parent


def verify(ipa, config, team):
    actual_ids = set()
    with zipfile.ZipFile(ipa) as archive, tempfile.TemporaryDirectory() as tmp:
        for name in archive.namelist():
            bundle = ipa_bundle(name)
            if bundle is None:
                continue
            info = plistlib.loads(archive.read(name))
            bundle_id = info['CFBundleIdentifier']
            if bundle_id in actual_ids:
                raise ValueError('Duplicate IPA bundle ID')
            actual_ids.add(bundle_id)
            executable = info['CFBundleExecutable']
            if not executable or Path(executable).name != executable:
                raise ValueError('Invalid bundle executable')
            binary = Path(tmp) / 'executable'
            binary.write_bytes(archive.read(str(bundle / executable)))
            raw = subprocess.check_output(['codesign', '--display', '--entitlements', ':-', str(binary)])
            validate_entitlements(plistlib.loads(raw), required_entitlements(config, bundle_id),
                                  bundle_id, team)
            print(f'Verified signed entitlements: {bundle_id}')
    if actual_ids != set(config['bundle_ids']):
        raise ValueError(f'IPA target set mismatch: {sorted(actual_ids)}')


if __name__ == '__main__':
    config = json.loads(os.environ['APP_CONFIG'])
    team = os.environ['APPLE_TEAM_ID']
    if sys.argv[1] == 'seed':
        seed(*map(Path, sys.argv[2:5]), config, team)
    elif sys.argv[1] == 'verify':
        verify(Path(sys.argv[2]), config, team)
    else:
        raise SystemExit('Expected seed or verify')
