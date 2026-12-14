import unittest

from ci_changed_platforms import all_platforms, classify_changed_paths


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

    def test_ios_only_changes_skip_desktop_and_android_builds(self) -> None:
        self.assertEqual(
            classify_changed_paths([
                'ios/Runner/AppDelegate.swift',
                'ios/Runner/LiquidGlassDockView.swift',
                'tool/build_ios.sh',
                '.github/workflows/ios.yml',
            ]),
            all_platforms(False),
        )

    def test_dart_unit_tests_only_do_not_trigger_packaging(self) -> None:
        self.assertEqual(
            classify_changed_paths(['test/ios_liquid_glass_test.dart']),
            all_platforms(False),
        )

    def test_single_platform_native_changes_only_trigger_that_platform(self) -> None:
        self.assertEqual(
            classify_changed_paths(['macos/Runner/MainFlutterWindow.swift']),
            {'linux': False, 'macos': True, 'windows': False, 'android': False},
        )
        self.assertEqual(
            classify_changed_paths([
                'windows/runner/main.cpp',
                'linux/runner/my_application.cc',
            ]),
            {'linux': True, 'macos': False, 'windows': True, 'android': False},
        )
        self.assertEqual(
            classify_changed_paths(['android/app/build.gradle.kts']),
            {'linux': False, 'macos': False, 'windows': False, 'android': True},
        )

    def test_shared_code_or_build_workflow_triggers_all_platforms(self) -> None:
        for shared_path in (
            'lib/features/shell/home_shell.dart',
            'pubspec.yaml',
            'assets/brand/logo.png',
            'shaders/large_screen_music.frag',
            'native/thmr_mp3.c',
            '.github/workflows/build.yml',
            'test/native/test.c',
        ):
            with self.subTest(path=shared_path):
                self.assertEqual(
                    classify_changed_paths([shared_path]),
                    all_platforms(True),
                )


if __name__ == '__main__':
    unittest.main()
