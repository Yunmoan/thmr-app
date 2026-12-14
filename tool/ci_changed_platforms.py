#!/usr/bin/env python3
"""根据 PR 变更文件路径判断需要构建的桌面/Android 平台。

非 PR 事件（推送 main、打发布标签、手动触发）默认构建全部平台。
PR 阶段若无法获取差异，出于安全兜底同样构建全部平台。
"""

from __future__ import annotations

import os
import subprocess
import sys
from collections.abc import Iterable

PLATFORMS = ('linux', 'macos', 'windows', 'android')

_IGNORED_EXACT = {
    'LICENSE',
    '.gitignore',
    '.gitattributes',
    '.metadata',
    'devtools_options.yaml',
    'tool/ci_changed_platforms.py',
    'tool/test_ci_changed_platforms.py',
    'tool/build_ios.sh',
    'tool/prepare_ios_signing.py',
    '.github/workflows/ios.yml',
    '.github/workflows/ios-testflight.yml',
    '.github/workflows/finalize-release.yml',
}


def all_platforms(enabled: bool = True) -> dict[str, bool]:
    return {platform: enabled for platform in PLATFORMS}


def classify_changed_paths(paths: Iterable[str]) -> dict[str, bool]:
    """根据变更文件路径返回各平台是否需要触发构建。"""
    result = all_platforms(False)

    for raw in paths:
        path = raw.strip().replace('\\', '/')
        if not path:
            continue

        # 纯文档、仓库元数据、独立 iOS 路径及本分类脚本本身不触发桌面/Android 打包。
        if (
            path in _IGNORED_EXACT
            or path.endswith('.md')
            or path.startswith('docs/')
            or path.startswith('.vscode/')
            or path.startswith('ios/')
        ):
            continue

        # Dart 单元测试已由 validate 任务执行，仅 test/native/** 涉及原生构件时触发全平台。
        if path.startswith('test/') and not path.startswith('test/native/'):
            continue

        # 单平台原生目录与对应辅助测试脚本仅触发所属平台。
        if (
            path.startswith('linux/')
            or path.startswith('tool/test_linux_')
            or path.startswith('tool/verify_linux_')
        ):
            result['linux'] = True
            continue
        if (
            path.startswith('macos/')
            or path.startswith('tool/macos_')
            or path.startswith('tool/test_macos_')
        ):
            result['macos'] = True
            continue
        if (
            path.startswith('windows/')
            or path.startswith('tool/patch_windows_')
            or path.startswith('tool/test_windows_')
        ):
            result['windows'] = True
            continue
        if (
            path.startswith('android/')
            or path.startswith('tool/patch_android_')
            or path.startswith('tool/test_android_')
        ):
            result['android'] = True
            continue

        # 公共代码（lib/、pubspec.*、assets/、shaders/、native/、build.yml 等）触发全平台兜底。
        return all_platforms(True)

    return result


def detect_pr_changed_paths(base_ref: str) -> list[str]:
    """拉取目标分支引用并计算当前 PR 的变更文件列表。"""
    subprocess.run(
        ['git', 'fetch', '--no-tags', '--depth=1', 'origin', base_ref],
        check=True,
        capture_output=True,
        text=True,
    )
    for diff_spec in ('FETCH_HEAD...HEAD', 'FETCH_HEAD', 'HEAD~1'):
        proc = subprocess.run(
            ['git', 'diff', '--name-only', diff_spec],
            capture_output=True,
            text=True,
        )
        if proc.returncode == 0:
            return [line for line in proc.stdout.splitlines() if line.strip()]
    raise RuntimeError('Unable to compute git diff for pull request')


def write_outputs(flags: dict[str, bool], output_path: str | None) -> None:
    lines = [
        f"build_{platform}={'true' if flags[platform] else 'false'}"
        for platform in PLATFORMS
    ]
    for line in lines:
        print(line)
    if output_path:
        with open(output_path, 'a', encoding='utf-8') as handle:
            for line in lines:
                handle.write(f'{line}\n')


def main() -> int:
    event = os.environ.get('GITHUB_EVENT_NAME', '')
    output_path = os.environ.get('GITHUB_OUTPUT')

    if event != 'pull_request':
        write_outputs(all_platforms(True), output_path)
        return 0

    base_ref = os.environ.get('GITHUB_BASE_REF', '').strip()
    if not base_ref:
        print('::notice::Missing GITHUB_BASE_REF; building all platforms.')
        write_outputs(all_platforms(True), output_path)
        return 0

    try:
        changed = detect_pr_changed_paths(base_ref)
    except Exception as error:
        print(f'::notice::Failed to classify PR diff ({error}); building all platforms.')
        write_outputs(all_platforms(True), output_path)
        return 0

    flags = classify_changed_paths(changed)
    print(f'Classified {len(changed)} changed file(s): {flags}')
    write_outputs(flags, output_path)
    return 0


if __name__ == '__main__':
    sys.exit(main())
