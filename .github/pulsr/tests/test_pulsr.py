import base64
import importlib.util
import io
import os
from pathlib import Path
import plistlib
import re
import sys
import tempfile
import unittest
import zipfile

HERE = Path(__file__).resolve().parents[1]
REPO = HERE.parents[1]
sys.path.insert(0, str(HERE))


def load_module(name, filename):
    spec = importlib.util.spec_from_file_location(name, HERE / filename)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


config_module = load_module('pulsr_config', 'config.py')
archive = load_module('pulsr_archive', 'archive.py')
signing = load_module('pulsr_signing', 'signing-entitlements.py')
profiles = load_module('pulsr_profiles', 'profiles.py')

TEAM = '2ZNGF24932'
GROUP = 'group.dev.rudek.pulsr'
BUNDLE_IDS = ['dev.rudek.pulsr', 'dev.rudek.pulsr.watchkitapp']


def sample_profile(bundle_id):
    return {
        'application-identifier': f'{TEAM}.{bundle_id}',
        'get-task-allow': False,
        'com.apple.developer.team-identifier': TEAM,
        'beta-reports-active': True,
        'com.apple.security.application-groups': [GROUP],
        'com.apple.developer.healthkit': True,
        'com.apple.developer.healthkit.access': ['health-records'],
        'com.apple.developer.healthkit.background-delivery': True,
    }


class PulsrConfigTests(unittest.TestCase):
    def test_identity_matches_project(self):
        config = config_module.load()
        self.assertEqual(config['bundle_ids'], BUNDLE_IDS)
        self.assertEqual((config['team_id'], config['app_group'], config['display_name']),
                         (TEAM, GROUP, 'Pulsr'))
        self.assertEqual((config['asc_app_id'], config['asc_app_name'], config['testflight_group']),
                         ('6851330499', 'Pulsr HR Bridge', 'Pulsr Internal'))
        self.assertEqual(config_module.marketing_version(), '0.1.0')

        project = (REPO / 'project.yml').read_text()
        bundle_ids = re.findall(r'PRODUCT_BUNDLE_IDENTIFIER: (\S+)', project)
        entitlements = re.findall(r'CODE_SIGN_ENTITLEMENTS: (\S+)', project)
        self.assertEqual(sorted(bundle_ids), sorted(config['bundle_ids']))
        self.assertEqual(sorted(entitlements), sorted(config['entitlements'].values()))
        self.assertEqual(re.findall(r'DEVELOPMENT_TEAM: (\S+)', project), [TEAM])
        self.assertEqual(set(re.findall(r'CFBundleDisplayName: (.+)', project)), {'Pulsr'})

    def test_entitlements_permitted_by_profiles(self):
        config = config_module.load()
        for bundle_id in BUNDLE_IDS:
            required = signing.required_entitlements(config, bundle_id)
            self.assertEqual(required['com.apple.security.application-groups'], [GROUP])
            self.assertIs(required['com.apple.developer.healthkit'], True)
            self.assertEqual(signing.missing_permissions(sample_profile(bundle_id), required), [])

    def test_archive_validates_embedded_watch_app(self):
        with tempfile.TemporaryDirectory() as tmp:
            app = Path(tmp, 'Products/Applications/Pulsr.app')
            for rel, bundle_id in (('', 'dev.rudek.pulsr'),
                                   ('Watch/PulsrWatch.app', 'dev.rudek.pulsr.watchkitapp')):
                (app / rel).mkdir(parents=True, exist_ok=True)
                (app / rel / 'Info.plist').write_bytes(plistlib.dumps(
                    {'CFBundleIdentifier': bundle_id, 'CFBundleDisplayName': 'Pulsr'}))
            archive.validate(tmp, BUNDLE_IDS, 'Pulsr')

    def test_profile_zip_extraction(self):
        buf = io.BytesIO()
        with zipfile.ZipFile(buf, 'w') as zf:
            zf.writestr('pulsr.mobileprovision', b'profile')
        with tempfile.TemporaryDirectory() as tmp:
            os.environ.update({
                'IOS_CERTIFICATE_P12_BASE64': base64.b64encode(b'p12').decode(),
                'ZIP_A': base64.b64encode(buf.getvalue()).decode(),
            })
            profiles.main(tmp, 'ZIP_A')
            self.assertEqual([p.name for p in Path(tmp, 'profiles').iterdir()], ['pulsr.mobileprovision'])


if __name__ == '__main__':
    unittest.main()
