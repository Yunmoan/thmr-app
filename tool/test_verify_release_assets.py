"""测试普通发布和补发的产物校验，覆盖混用其他构建的场景。"""

import io
import json
from pathlib import Path
import plistlib
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from verify_release_assets import APK, DMG, LINUX, MAC, WINDOWS, verify


class ReleaseAssetsTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        (self.root / APK).write_bytes(b'apk')
        (self.root / DMG).write_bytes(b'dmg')
        with tarfile.open(self.root / LINUX, 'w:gz') as archive:
            info = tarfile.TarInfo('bundle/data/flutter_assets/version.json')
            data = json.dumps({'version': '0.2.3-rc.1', 'build_number': '501'}).encode()
            info.size = len(data)
            archive.addfile(info, io.BytesIO(data))
        with zipfile.ZipFile(self.root / MAC, 'w') as archive:
            archive.writestr('THMR.app/Contents/Info.plist', plistlib.dumps({
                'CFBundleShortVersionString': '0.2.3', 'CFBundleVersion': '501',
            }))
        with zipfile.ZipFile(self.root / WINDOWS, 'w') as archive:
            archive.writestr('thmr_app.exe', '0.2.3-rc.1+501\0'.encode('utf-16-le'))

    @patch('verify_release_assets.android_tool', return_value='aapt')
    @patch('verify_release_assets.subprocess.check_output')
    def test_android_package_version_and_build(self, output, _):
        correct = "package: name='cn.yunmoan.thmr.thmr_app' versionCode='501' versionName='0.2.3-rc.1'"
        output.return_value = correct
        verify(self.root, '0.2.3-rc.1', '501')
        output.side_effect = [correct, 'Signer #1 certificate DN: CN=Android Debug, O=Android, C=US']
        with self.assertRaisesRegex(ValueError, 'debug-signed'):
            verify(self.root, '0.2.3-rc.1', '501', stable=True)
        output.side_effect = None
        for wrong in ['501', '0.2.3-rc.1', 'cn.yunmoan.thmr.thmr_app']:
            output.return_value = correct.replace(wrong, 'other')
            with self.subTest(wrong=wrong), self.assertRaisesRegex(ValueError, 'APK'):
                verify(self.root, '0.2.3-rc.1', '501')

    def test_reject_incomplete_or_mixed_builds(self):
        with self.assertRaisesRegex(ValueError, 'Linux'):
            verify(self.root, '0.2.3-rc.1', '502')
        with zipfile.ZipFile(self.root / WINDOWS, 'w') as archive:
            archive.writestr('thmr_app.exe', '0.2.3-rc.1+5010\0'.encode('utf-16-le'))
        with self.assertRaisesRegex(ValueError, 'Windows'):
            verify(self.root, '0.2.3-rc.1', '501')
        (self.root / DMG).unlink()
        with self.assertRaisesRegex(ValueError, 'missing packages'):
            verify(self.root, '0.2.3-rc.1', '501')
