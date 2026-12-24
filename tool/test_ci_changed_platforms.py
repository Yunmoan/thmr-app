import os
import subprocess
import tempfile
import unittest
from pathlib import Path

from ci_changed_platforms import (
    all_platforms,
    classify_changed_paths,
    detect_pr_changed_paths,
    resolve_pr_platforms,
)


def _git(repo: Path, *args: str) -> str:
    env = {
        **os.environ,
        'GIT_AUTHOR_NAME': 'THMR Test',
        'GIT_AUTHOR_EMAIL': 'test@example.com',
        'GIT_COMMITTER_NAME': 'THMR Test',
        'GIT_COMMITTER_EMAIL': 'test@example.com',
        'GIT_CONFIG_GLOBAL': os.devnull,
        'GIT_CONFIG_SYSTEM': os.devnull,
    }
    proc = subprocess.run(
        ['git', *args],
        cwd=repo,
        env=env,
        check=True,
        capture_output=True,
        text=True,
    )
    return proc.stdout.strip()


class CiChangedPlatformsTest(unittest.TestCase):
    def test_docs_and_metadata_skip_all_platform_builds(self) -> None:
        self.assertEqual(
            classify_changed_paths([
                'README.md',
                'AGENTS.md',
                'CHANGELOG.md',
                'docs/development/ios.md',
                '.gitignore',
            ]),
            all_platforms(False),
        )

    def test_ios_only_changes_only_trigger_ios(self) -> None:
        self.assertEqual(
            classify_changed_paths([
                'ios/Runner/AppDelegate.swift',
                'ios/Runner/LiquidGlassDockView.swift',
                'tool/build_ios.sh',
                '.github/workflows/ios.yml',
            ]),
            {
                'linux': False,
                'macos': False,
                'windows': False,
                'android': False,
                'ios': True,
            },
        )

    def test_dart_unit_tests_only_do_not_trigger_packaging(self) -> None:
        self.assertEqual(
            classify_changed_paths(['test/ios_liquid_glass_test.dart']),
            all_platforms(False),
        )

    def test_single_platform_native_changes_only_trigger_that_platform(self) -> None:
        self.assertEqual(
            classify_changed_paths(['macos/Runner/MainFlutterWindow.swift']),
            {
                'linux': False,
                'macos': True,
                'windows': False,
                'android': False,
                'ios': False,
            },
        )
        self.assertEqual(
            classify_changed_paths([
                'windows/runner/main.cpp',
                'linux/runner/my_application.cc',
            ]),
            {
                'linux': True,
                'macos': False,
                'windows': True,
                'android': False,
                'ios': False,
            },
        )
        self.assertEqual(
            classify_changed_paths(['android/app/build.gradle.kts']),
            {
                'linux': False,
                'macos': False,
                'windows': False,
                'android': True,
                'ios': False,
            },
        )

    def test_build_workflow_triggers_desktop_and_android_without_ios(self) -> None:
        self.assertEqual(
            classify_changed_paths(['.github/workflows/build.yml']),
            {
                'linux': True,
                'macos': True,
                'windows': True,
                'android': True,
                'ios': False,
            },
        )

    def test_host_tests_and_package_checks(self) -> None:
        expected = all_platforms(False)
        expected['windows'] = True
        self.assertEqual(classify_changed_paths(['test/mini_mode_transition_test.dart']), expected)
        self.assertEqual(classify_changed_paths(['tool/verify_release_assets.py']),
                         classify_changed_paths(['.github/workflows/build.yml']))

    def test_shared_code_triggers_all_platforms(self) -> None:
        for shared_path in (
            'lib/features/shell/home_shell.dart',
            'pubspec.yaml',
            'assets/brand/logo.png',
            'shaders/large_screen_music.frag',
            'native/thmr_mp3.c',
            'test/native/test.c',
        ):
            with self.subTest(path=shared_path):
                self.assertEqual(
                    classify_changed_paths([shared_path]),
                    all_platforms(True),
                )

    def test_cross_directory_rename_preserves_old_platform_path(self) -> None:
        """回归用例：将 windows/Runner.rc 移入 docs/ 时仍必须触发 Windows 构建。"""
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            _git(repo, 'init', '-b', 'main')
            (repo / 'windows').mkdir()
            (repo / 'docs').mkdir()
            (repo / 'windows' / 'Runner.rc').write_text('ICON 1\n', encoding='utf-8')
            _git(repo, 'add', '.')
            _git(repo, 'commit', '-m', 'base')

            # PR 分支将 windows/Runner.rc 跨目录重命名到 docs/Runner.rc。
            _git(repo, 'checkout', '-b', 'pr-branch')
            _git(repo, 'mv', 'windows/Runner.rc', 'docs/Runner.rc')
            _git(repo, 'commit', '-m', 'move windows file to docs')

            # 模拟 GitHub Actions 的 PR 合并快照（HEAD^1 为 base，HEAD^2 为 PR）。
            _git(repo, 'checkout', 'main')
            _git(repo, 'merge', '--no-ff', 'pr-branch', '-m', 'Merge PR')

            changed = detect_pr_changed_paths(cwd=repo)
            self.assertIn('windows/Runner.rc', changed)
            self.assertIn('docs/Runner.rc', changed)
            self.assertEqual(
                resolve_pr_platforms(cwd=repo),
                {
                    'linux': False,
                    'macos': False,
                    'windows': True,
                    'android': False,
                    'ios': False,
                },
            )

    def test_merge_snapshot_ignores_target_branch_advancing_with_same_change(self) -> None:
        """回归用例：目标分支在排队期间合入相同改动时，仍按合并提交第一父提交准确判定。"""
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            _git(repo, 'init', '-b', 'main')
            (repo / 'windows').mkdir()
            (repo / 'windows' / 'Runner.rc').write_text('v1\n', encoding='utf-8')
            _git(repo, 'add', '.')
            _git(repo, 'commit', '-m', 'base')
            base_sha = _git(repo, 'rev-parse', 'HEAD')

            # PR 分支修改 windows/Runner.rc。
            _git(repo, 'checkout', '-b', 'pr-branch')
            (repo / 'windows' / 'Runner.rc').write_text('v2\n', encoding='utf-8')
            _git(repo, 'add', '.')
            _git(repo, 'commit', '-m', 'pr windows change')

            # 生成 PR 合并快照提交（位于 detached HEAD，模拟 refs/pull/<n>/merge）。
            _git(repo, 'checkout', '--detach', base_sha)
            _git(repo, 'merge', '--no-ff', 'pr-branch', '-m', 'Merge PR snapshot')
            merge_sha = _git(repo, 'rev-parse', 'HEAD')

            # 模拟目标分支 main 在排队期间也合入了相同的 Windows 改动。
            _git(repo, 'checkout', 'main')
            (repo / 'windows' / 'Runner.rc').write_text('v2\n', encoding='utf-8')
            _git(repo, 'add', '.')
            _git(repo, 'commit', '-m', 'main got same windows change')

            # 回到被构建的 PR 合并快照：即使 main 已经和快照内容一致，仍应识别出 Windows 变更。
            _git(repo, 'checkout', '--detach', merge_sha)
            self.assertEqual(
                resolve_pr_platforms(cwd=repo),
                {
                    'linux': False,
                    'macos': False,
                    'windows': True,
                    'android': False,
                    'ios': False,
                },
            )

    def test_non_merge_head_falls_back_to_all_platforms(self) -> None:
        """无法确认准确合并基线时，保守兜底触发全平台构建。"""
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            _git(repo, 'init', '-b', 'main')
            (repo / 'README.md').write_text('hello\n', encoding='utf-8')
            _git(repo, 'add', '.')
            _git(repo, 'commit', '-m', 'single commit')

            self.assertEqual(resolve_pr_platforms(cwd=repo), all_platforms(True))


if __name__ == '__main__':
    unittest.main()
