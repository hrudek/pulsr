#!/usr/bin/env python3
import json
import os
from pathlib import Path
import re

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def load():
    config = json.loads((HERE / 'app.json').read_text())
    if config['app'] != 'pulsr':
        raise ValueError('app.json describes the Pulsr iOS app only')
    if not re.fullmatch(r'[A-Za-z0-9_-]+\.xcodeproj', config['project']):
        raise ValueError('Invalid Xcode project')
    if not re.fullmatch(r'[A-Za-z0-9_-]+', config['scheme']):
        raise ValueError('Invalid Xcode scheme')
    if not re.fullmatch(r'[A-Za-z0-9_-]+', config['product']):
        raise ValueError('Invalid product name')
    if not re.fullmatch(r'[A-Z0-9]{10}', config['team_id']):
        raise ValueError('Invalid team')
    if not re.fullmatch(r'[a-z0-9-]+(?:\.[a-z0-9-]+)+', config['bundle_id']):
        raise ValueError('Invalid bundle ID')
    if config['app_group'] != 'group.' + config['bundle_id']:
        raise ValueError('App Group must be group.<bundle ID>')
    if not re.fullmatch(r'[0-9]+', config['asc_app_id']):
        raise ValueError('Invalid App Store Connect app ID')
    bundle_ids = list(config['entitlements'])
    if bundle_ids[0] != config['bundle_id']:
        raise ValueError('The main app must come first in entitlements')
    for bundle_id, path in config['entitlements'].items():
        if not bundle_id.startswith(config['bundle_id'] + '.') and bundle_id != config['bundle_id']:
            raise ValueError(f'Bundle ID outside the app: {bundle_id}')
        if not re.fullmatch(r'[A-Za-z0-9_-]+/[A-Za-z0-9_-]+\.entitlements', path):
            raise ValueError(f'Invalid entitlements path: {path}')
    config['bundle_ids'] = bundle_ids
    return config


def marketing_version(root=ROOT):
    versions = re.findall(r'^\s*MARKETING_VERSION: *"?([^"\s#]+)"?', (Path(root) / 'project.yml').read_text(), re.M)
    if len(set(versions)) != 1:
        raise ValueError(f'Expected one marketing version, found {sorted(set(versions))}')
    if not re.fullmatch(r'\d+(?:\.\d+){1,2}', versions[0]):
        raise ValueError(f'Unsupported marketing version {versions[0]!r}')
    return versions[0]


if __name__ == '__main__':
    serialized = json.dumps({**load(), 'marketing_version': marketing_version()}, separators=(',', ':'))
    print(serialized)
    if os.getenv('GITHUB_OUTPUT'):
        with open(os.environ['GITHUB_OUTPUT'], 'a') as output:
            output.write(f'config={serialized}\n')
