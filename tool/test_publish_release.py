"""使用模拟 GitHub 接口验证发布顺序，不写入仓库或发布页。"""

from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from publish_release import publish, PACKAGES


class PublishTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        metadata = self.root / 'metadata'
        metadata.mkdir()
        self.manifest = metadata / 'thmr-update.json'
        for filename in PACKAGES:
            (self.root / filename).write_bytes(b'file')
        for filename in ['SHA256SUMS', 'RELEASE_NOTES.md', 'thmr-update.json']:
            (metadata / filename).write_text('test')
        self.env = dict(RELEASE_VERSION='1.0.0', RELEASE_BUILD='501',
                        RELEASE_TAG='v1.0.0', RELEASE_PREVIEW='false',
                        GITHUB_REF_TYPE='tag', GITHUB_REF='refs/tags/v1.0.0',
                        GITHUB_SHA='original')
        self.api = self.mock('api')
        self.api.return_value = {'id': 10, 'html_url': 'https://example.org'}
        self.lookup = self.mock('find_release')
        self.lookup.return_value = None
        self.sha = self.mock('current_sha')
        self.sha.return_value = 'original'
        self.upload = self.mock('subprocess.run')

    def mock(self, name):
        patcher = patch('publish_release.' + name)
        self.addCleanup(patcher.stop)
        return patcher.start()

    def preview(self):
        self.env.update(GITHUB_REF_TYPE='branch', GITHUB_REF='refs/heads/main',
                        RELEASE_TAG='build-1.0.0-501', RELEASE_PREVIEW='true')

    def test_upload_manifest_last_and_leave_tag_unchanged(self):
        publish(self.root, self.env)
        self.assertTrue(self.api.call_args_list[0].args[1]['draft'])
        self.assertNotIn(self.manifest, self.upload.call_args_list[0].args[0])
        self.assertEqual(self.upload.call_args_list[1].args[0][-1], self.manifest)
        endpoint, data = self.api.call_args.args
        self.assertEqual(endpoint, 'releases/10')
        self.assertNotIn('target_commitish', data)
        self.assertFalse(data['draft'])
        self.assertEqual(data['make_latest'], 'true')

    def test_missing_manifest_allowed_only_for_preview(self):
        self.manifest.unlink()
        with self.assertRaises(ValueError):
            publish(self.root, self.env)
        self.api.assert_not_called()
        self.preview()
        publish(self.root, self.env)
        self.upload.assert_called_once()
        self.assertEqual(self.api.call_args.args[1]['make_latest'], 'false')

    def test_branch_advanced_before_or_during_draft_creation(self):
        self.preview()
        self.sha.return_value = 'advanced'
        publish(self.root, self.env)
        self.api.assert_not_called()
        self.sha.side_effect = ['original', 'advanced']
        self.api.side_effect = subprocess.CalledProcessError(1, 'gh')
        publish(self.root, self.env)
        self.upload.assert_not_called()

    def test_current_branch_permission_failure_is_reported(self):
        self.preview()
        self.api.side_effect = subprocess.CalledProcessError(1, 'gh')
        with self.assertRaises(subprocess.CalledProcessError):
            publish(self.root, self.env)

    def test_upload_failure_never_publishes_or_replaces_manifest(self):
        self.lookup.return_value = {'id': 42, 'draft': True}
        self.upload.side_effect = subprocess.CalledProcessError(1, 'gh')
        with self.assertRaises(subprocess.CalledProcessError):
            publish(self.root, self.env)
        self.upload.assert_called_once()
        self.api.assert_not_called()

    def test_do_not_overwrite_release_or_publish_moved_tag(self):
        self.sha.return_value = 'moved'
        with self.assertRaises(ValueError):
            publish(self.root, self.env)
        self.sha.return_value = 'original'
        self.lookup.return_value = {'id': 42, 'draft': False}
        with self.assertRaises(ValueError):
            publish(self.root, self.env)
        self.upload.assert_not_called()

    def test_recovery_without_a_draft_uses_original_source(self):
        self.env.update(SOURCE_SHA='original', GITHUB_SHA='tooling', BUILD_UPDATE='false')
        publish(self.root, self.env, recover=True)
        self.assertEqual(self.api.call_args_list[0].args[1]['target_commitish'], 'original')

    def test_update_requires_higher_build_and_checks_build_tag(self):
        self.env.update(SOURCE_SHA='original', BUILD_UPDATE='true')
        release = {'id': 42, 'name': 'THMR 1.0.0+501', 'draft': False, 'prerelease': False}
        self.lookup.return_value = release
        with self.assertRaises(ValueError):
            publish(self.root, self.env, recover=True)
        self.upload.assert_not_called()
        release['name'] = 'THMR 1.0.0+401'
        publish(self.root, self.env, recover=True)
        self.sha.assert_called_once_with('refs/tags/v1.0.0+501')
        self.assertEqual(self.api.call_args.args[0], 'releases/42')
