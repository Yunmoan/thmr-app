#!/usr/bin/env python3
"""根据 PR 变更文件路径判断需要构建的各端平台。

非 PR 事件（推送 main、打发布标签、手动触发）默认构建全部平台。
PR 阶段基于合并提交与第一父提交计算差异；若无法获取准确基线，出于安全兜底同样构建全部平台。
"""

from __future__ import annotations

import os
import subprocess
import sys
from collections.abc import Iterable

PLATFORMS = ('linux', 'macos', 'windows', 'android', 'ios')

_IGNORED_EXACT = {
    'LICENSE',
    '.gitignore',
    '.gitattributes',
    '.metadata',
    'devtools_options.yaml',
    'tool/ci_changed_platforms.py',
    'tool/test_ci_changed_platforms.py',
    'tool/ci_retry_macos_runner.py',
    'tool/test_ci_retry_macos_runner.py',
    'tool/publish_release.py',
    'tool/test_publish_release.py',
    'tool/test_verify_release_assets.py',
    '.github/workflows/ios-testflight.yml',
    '.github/workflows/finalize-release.yml',
    '.github/workflows/retry-macos-runner.yml',
}

_IOS_EXACT = {
    'tool/build_ios.sh',
    'tool/prepare_ios_signing.py',
    '.github/workflows/ios.yml',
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

        # 纯文档、仓库元数据、发布流程及本分类脚本本身不触发客户端打包。
        if (
            path in _IGNORED_EXACT
            or path.endswith('.md')
            or path.startswith('docs/')
            or path.startswith('.vscode/')
        ):
            continue

        # 普通 Dart 测试由 validate 执行，迷你窗口过渡测试只能在 Windows 执行。
        if path == 'test/mini_mode_transition_test.dart':
            result['windows'] = True
            continue
        if path.startswith('test/') and not path.startswith('test/native/'):
            continue

        # 单平台原生目录与对应脚本仅触发所属平台。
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
        if path.startswith('ios/') or path in _IOS_EXACT:
            result['ios'] = True
            continue
        if path in ('.github/workflows/build.yml', 'tool/verify_release_assets.py'):
            result['linux'] = True
            result['macos'] = True
            result['windows'] = True
            result['android'] = True
            continue

        # 公共代码（lib/、pubspec.*、assets/、shaders/、native/、共享工具等）触发全平台兜底。
        return all_platforms(True)

    return result


def detect_pr_changed_paths(cwd: str | os.PathLike[str] | None = None) -> list[str]:
    """比较 PR 合并提交与其第一父提交，使用 --no-renames -z 保留跨目录重命名的旧路径。"""
    parents_proc = subprocess.run(
        ['git', 'rev-list', '--parents', '-n', '1', 'HEAD'],
        cwd=cwd,
        check=True,
        capture_output=True,
        text=True,
    )
    parts = parents_proc.stdout.strip().split()
    if len(parts) < 3:
        raise RuntimeError('HEAD is not a pull request merge commit')
    first_parent = parts[1]

    # 若浅克隆尚未包含第一父提交对象，仅按精确提交哈希补拉，避免追随移动中的远端分支。
    has_parent = subprocess.run(
        ['git', 'cat-file', '-e', f'{first_parent}^{{commit}}'],
        cwd=cwd,
        capture_output=True,
    )
    if has_parent.returncode != 0:
        subprocess.run(
            ['git', 'fetch', '--no-tags', '--depth=1', 'origin', first_parent],
            cwd=cwd,
            check=True,
            capture_output=True,
            text=True,
        )

    diff_proc = subprocess.run(
        ['git', 'diff', '--no-renames', '--name-only', '-z', first_parent, 'HEAD'],
        cwd=cwd,
        check=True,
        capture_output=True,
    )
    return [
        entry.decode('utf-8', errors='surrogateescape')
        for entry in diff_proc.stdout.split(b'\0')
        if entry
    ]


def resolve_pr_platforms(cwd: str | os.PathLike[str] | None = None) -> dict[str, bool]:
    """根据当前 PR 合并提交计算构建矩阵；基线不明确时兜底全平台。"""
    try:
        changed = detect_pr_changed_paths(cwd=cwd)
    except Exception as error:
        print(f'::notice::Failed to classify PR diff ({error}); building all platforms.')
        return all_platforms(True)
    flags = classify_changed_paths(changed)
    print(f'Classified {len(changed)} changed file(s): {flags}')
    return flags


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

    write_outputs(resolve_pr_platforms(), output_path)
    return 0


if __name__ == '__main__':
    sys.exit(main())
