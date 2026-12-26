"""检查小组件和主应用的描述文件与导出选项，不接触真实签名材料。"""

from datetime import datetime
import hashlib
import os
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch
import uuid

import prepare_ios_signing as ios


def profile(app, group=True, cert=b'distribution'):
    rights = {'application-identifier': f'ABCDE12345.{app}'}
    if group:
        rights['com.apple.security.application-groups'] = [ios.GROUP]
    return {
        'Entitlements': rights,
        'Platform': ['iOS'],
        'ExpirationDate': datetime(2099, 1, 1),
        'TeamIdentifier': ['ABCDE12345'],
        'UUID': str(uuid.uuid4()),
        'Name': app,
        'DeveloperCertificates': [cert],
    }


class WidgetSigningTest(unittest.TestCase):
    def test_requires_matching_ids_and_app_group(self):
        for app in [ios.APP_ID, ios.WIDGET_ID]:
            with self.assertRaises(SystemExit):
                ios.validate_profile(profile(app, group=False), app, True)
            with self.assertRaises(SystemExit):
                ios.validate_profile(profile('example.test'), app, True)
        ios.validate_profile(profile(ios.APP_ID, group=False), ios.APP_ID, False)

    def test_project_entitlements(self):
        folder = Path(__file__).resolve().parents[1] / 'ios'
        entitlements = plistlib.loads((folder / 'RadioWidget/Shared.entitlements').read_bytes())
        self.assertEqual(entitlements['com.apple.security.application-groups'], [ios.GROUP])
        for name in ['Runner', 'RadioWidget']:
            info = plistlib.loads((folder / name / 'Info.plist').read_bytes())
            self.assertEqual(info['CFBundleVersion'], '$(FLUTTER_BUILD_NUMBER)')
            self.assertEqual(info['CFBundleShortVersionString'], '$(FLUTTER_BUILD_NAME)')

    def test_app_only_and_widget_export(self):
        for enabled in (True, False):
            app = profile(ios.APP_ID, group=enabled)
            widget = profile(ios.WIDGET_ID)

            def security(command, *args, **kwargs):
                if command == 'cms':
                    return plistlib.dumps(widget if 'WidgetSigning' in args[-1] else app)
                if command == 'find-identity':
                    return hashlib.sha1(b'distribution').hexdigest().upper().encode()

            with tempfile.TemporaryDirectory() as directory, patch.dict(
                os.environ, RUNNER_TEMP=directory, IOS_CERTIFICATE_PASSWORD='test'
            ), patch.object(ios, 'security', security), patch.object(
                ios, 'decode_secret', return_value=b'test'
            ), patch.object(Path, 'home', return_value=Path(directory)), patch.object(
                Path, 'write_text', autospec=True
            ) as write:
                ios.prepare_signing(enabled)
                output = Path(directory) / 'ios-export-options.plist'
                expected = {ios.APP_ID: app['UUID']}
                if enabled:
                    expected[ios.WIDGET_ID] = widget['UUID']
                self.assertEqual(plistlib.loads(output.read_bytes())['provisioningProfiles'], expected)
                self.assertEqual(write.call_count, len(expected))
                if enabled:
                    widget['DeveloperCertificates'] = [b'other']
                    with self.assertRaisesRegex(SystemExit, 'same team and certificate'):
                        ios.prepare_signing(True)


if __name__ == '__main__':
    unittest.main()
